// SugarplumProbe: input synthesis (`post`) and a listen-only event tap (`tap_start`/`tap_stop`).
// Needs Accessibility/PostEvent (post) and ListenEvent (tap) grants: see tcc.sh.
#import "SPCommon.h"

#import <ApplicationServices/ApplicationServices.h>
#import <AppKit/AppKit.h>
#import <fcntl.h>
#import <mach/mach_time.h>
#import <unistd.h>

static CGPoint pointFrom(NSDictionary *req, NSString *xk, NSString *yk) {
    return CGPointMake(SPNum(req, xk, 0), SPNum(req, yk, 0));
}

static CGEventFlags parseFlags(id v) {
    if ([v isKindOfClass:[NSNumber class]]) return (CGEventFlags)[v unsignedLongLongValue];
    if (![v isKindOfClass:[NSString class]]) return 0;
    CGEventFlags f = 0;
    for (NSString *t in [(NSString *)v componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@", +"]]) {
        NSString *s = t.lowercaseString;
        if ([s isEqual:@"cmd"] || [s isEqual:@"command"]) f |= kCGEventFlagMaskCommand;
        else if ([s isEqual:@"shift"]) f |= kCGEventFlagMaskShift;
        else if ([s isEqual:@"alt"] || [s isEqual:@"option"]) f |= kCGEventFlagMaskAlternate;
        else if ([s isEqual:@"ctrl"] || [s isEqual:@"control"]) f |= kCGEventFlagMaskControl;
        else if ([s isEqual:@"fn"]) f |= kCGEventFlagMaskSecondaryFn;
        else if ([s isEqual:@"caps"]) f |= kCGEventFlagMaskAlphaShift;
    }
    return f;
}

static CGMouseButton parseButton(NSDictionary *req) {
    id b = req[@"button"];
    if ([b isKindOfClass:[NSNumber class]]) return (CGMouseButton)[b intValue];
    NSString *s = [b isKindOfClass:[NSString class]] ? [b lowercaseString] : @"left";
    if ([s isEqual:@"right"]) return kCGMouseButtonRight;
    if ([s isEqual:@"other"] || [s isEqual:@"middle"]) return kCGMouseButtonCenter;
    return kCGMouseButtonLeft;
}

static CGEventType downType(CGMouseButton b) {
    return b == kCGMouseButtonLeft ? kCGEventLeftMouseDown : b == kCGMouseButtonRight ? kCGEventRightMouseDown : kCGEventOtherMouseDown;
}
static CGEventType upType(CGMouseButton b) {
    return b == kCGMouseButtonLeft ? kCGEventLeftMouseUp : b == kCGMouseButtonRight ? kCGEventRightMouseUp : kCGEventOtherMouseUp;
}
static CGEventType dragType(CGMouseButton b) {
    return b == kCGMouseButtonLeft ? kCGEventLeftMouseDragged : b == kCGMouseButtonRight ? kCGEventRightMouseDragged : kCGEventOtherMouseDragged;
}

static void postMouse(CGEventType type, CGPoint p, CGMouseButton b, int clickState, CGEventFlags flags) {
    CGEventRef e = CGEventCreateMouseEvent(NULL, type, p, b);
    if (!e) return;
    if (clickState) CGEventSetIntegerValueField(e, kCGMouseEventClickState, clickState);
    CGEventSetFlags(e, flags);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
}

static void sleepSeconds(double s) {
    if (s > 0) usleep((useconds_t)(s * 1e6));
}

// ---- a gesture of two fingers ----
// What WindowServer's scroll events hold besides the fields that CGEventTypes.h names. Phases are those of kCGScrollPhase.
enum { SPScrollInverted = 137 };
enum { SPPhaseBegan = 1, SPPhaseChanged = 2, SPPhaseEnded = 4 };

static void waitUntil(uint64_t uptime_ns) {
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    mach_wait_until(uptime_ns * timebase.denom / timebase.numer);
}

// A scroll event of `points` along one axis, with the values that our server's Scroller gives it (scroll/scroller.rs in
// windowserver-base): `lines` are whole ones, and the fixed-point number is that of the points alone. `readBack` gets the
// fields as the finished event has them, since creating an event and setting a field can change others, and `different`
// counts those that are not what was asked for.
static CGEventRef gestureEvent(int phase, int32_t points, int32_t lines, BOOL horizontal, CGPoint at, CGEventFlags flags,
                               NSMutableDictionary *readBack, int *different) {
    CGEventRef e = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, horizontal ? 0 : points, horizontal ? points : 0);
    if (!e) return NULL;
    CGEventSetLocation(e, at);
    CGEventSetFlags(e, flags);
    int64_t fixed = (int64_t)points * 65536 / 10;
    int64_t x = horizontal ? 1 : 0, y = horizontal ? 0 : 1;
    // Whole lines first: setting them also sets the other two amounts.
    const struct { CGEventField field; int64_t value; } wanted[] = {
        {kCGScrollWheelEventDeltaAxis1, y * lines}, {kCGScrollWheelEventDeltaAxis2, x * lines},
        {kCGScrollWheelEventFixedPtDeltaAxis1, y * fixed}, {kCGScrollWheelEventFixedPtDeltaAxis2, x * fixed},
        {kCGScrollWheelEventPointDeltaAxis1, y * points}, {kCGScrollWheelEventPointDeltaAxis2, x * points},
        {kCGScrollWheelEventIsContinuous, 1}, {kCGScrollWheelEventScrollPhase, phase},
        {kCGScrollWheelEventMomentumPhase, 0}, {(CGEventField)SPScrollInverted, 1},
    };
    size_t count = sizeof(wanted) / sizeof(wanted[0]);
    for (size_t i = 0; i < count; ++i) CGEventSetIntegerValueField(e, wanted[i].field, wanted[i].value);
    for (size_t i = 0; i < count; ++i) {
        int64_t value = CGEventGetIntegerValueField(e, wanted[i].field);
        readBack[[NSString stringWithFormat:@"%d", wanted[i].field]] = @(value);
        if (value != wanted[i].value) ++*different;
    }
    return e;
}

// One continuous scroll event for each of `deltas` (points), `interval` ms apart, then the end of the gesture, `rest` ms after
// the last. All events are made first and posted at absolute times, so that no delay adds up.
static NSDictionary *postGesture(NSDictionary *req, CGEventFlags flags) {
    NSArray *deltas = [req[@"deltas"] isKindOfClass:[NSArray class]] ? req[@"deltas"] : nil;
    double interval = SPNum(req, @"interval", 10), rest = SPNum(req, @"rest", 0);
    if (!req[@"x"] || !req[@"y"] || !deltas.count || deltas.count > 1000 || !(interval >= 0 && interval <= 1000) || !(rest >= 0 && rest <= 10000))
        return SPError(@"post gesture needs x, y and 1 to 1000 deltas, interval up to 1000 ms and rest up to 10000 ms");
    for (id delta in deltas) {
        if (![delta isKindOfClass:[NSNumber class]] || [delta doubleValue] != [delta intValue] || abs([delta intValue]) > 10000)
            return SPError(@"post gesture: %@ is no whole number of points up to 10000", delta);
    }
    CGPoint at = pointFrom(req, @"x", @"y");
    BOOL horizontal = SPBool(req, @"horizontal", NO);
    NSMutableArray *events = [NSMutableArray array], *made = [NSMutableArray array];
    int different = 0;
    int32_t line = 0;
    int64_t sent = 0;
    for (NSUInteger i = 0; i <= deltas.count; ++i) {
        BOOL end = i == deltas.count;
        int32_t points = end ? 0 : [deltas[i] intValue];
        int phase = end ? SPPhaseEnded : i == 0 ? SPPhaseBegan : SPPhaseChanged;
        if (!end) line += points;
        NSMutableDictionary *fields = [NSMutableDictionary dictionary];
        CGEventRef e = gestureEvent(phase, points, end ? 0 : line / 10, horizontal, at, flags, fields, &different);
        if (!e) return SPError(@"CGEventCreateScrollWheelEvent failed");
        line %= 10;
        sent += points;
        [made addObject:CFBridgingRelease(e)];
        [events addObject:[@{@"phase": @(phase), @"fields": fields} mutableCopy]];
    }

    postMouse(kCGEventMouseMoved, at, kCGMouseButtonLeft, 0, flags);
    uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 100 * NSEC_PER_MSEC;
    double latest = 0;
    for (NSUInteger i = 0; i < made.count; ++i) {
        BOOL end = i == deltas.count;
        double due = end ? (i - 1) * interval + rest : i * interval;
        uint64_t deadline = start + (uint64_t)(due * NSEC_PER_MSEC);
        waitUntil(deadline);
        CGEventRef e = (__bridge CGEventRef)made[i];
        uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        CGEventSetTimestamp(e, now);
        CGEventPost(kCGHIDEventTap, e);
        double late = (double)(now - deadline) / NSEC_PER_MSEC;
        latest = MAX(latest, late);
        [events[i] addEntriesFromDictionary:@{@"timestamp": @(now), @"at_ms": @((double)(now - start) / NSEC_PER_MSEC), @"late_ms": @(late)}];
    }
    return @{@"posted": @"gesture", @"points": @(sent), @"horizontal": @(horizontal), @"interval_ms": @(interval), @"rest_ms": @(rest),
             @"different_fields": @(different), @"latest_ms": @(latest), @"events": events};
}

static NSDictionary *doPost(NSDictionary *req) {
    NSString *action = SPStr(req, @"action");
    CGEventFlags flags = parseFlags(req[@"flags"]);
    CGMouseButton button = parseButton(req);
    if ([action isEqual:@"move"]) {
        postMouse(kCGEventMouseMoved, pointFrom(req, @"x", @"y"), button, 0, flags);
    } else if ([action isEqual:@"down"]) {
        postMouse(downType(button), pointFrom(req, @"x", @"y"), button, 1, flags);
    } else if ([action isEqual:@"up"]) {
        postMouse(upType(button), pointFrom(req, @"x", @"y"), button, 1, flags);
    } else if ([action isEqual:@"click"]) {
        CGPoint p = pointFrom(req, @"x", @"y");
        int count = (int)SPNum(req, @"count", 1);
        postMouse(kCGEventMouseMoved, p, button, 0, flags);
        sleepSeconds(SPNum(req, @"settle", 0.05));
        for (int i = 1; i <= count; ++i) {
            postMouse(downType(button), p, button, i, flags);
            sleepSeconds(SPNum(req, @"hold", 0.03));
            postMouse(upType(button), p, button, i, flags);
            sleepSeconds(0.03);
        }
    } else if ([action isEqual:@"drag"]) {
        CGPoint a = pointFrom(req, @"x1", @"y1"), b = pointFrom(req, @"x2", @"y2");
        int steps = MAX(1, (int)SPNum(req, @"steps", 10));
        double duration = SPNum(req, @"duration", 0.3);
        postMouse(kCGEventMouseMoved, a, button, 0, flags);
        sleepSeconds(0.05);
        postMouse(downType(button), a, button, 1, flags);
        for (int i = 1; i <= steps; ++i) {
            CGPoint p = CGPointMake(a.x + (b.x - a.x) * i / steps, a.y + (b.y - a.y) * i / steps);
            sleepSeconds(duration / steps);
            postMouse(dragType(button), p, button, 1, flags);
        }
        sleepSeconds(0.03);
        postMouse(upType(button), b, button, 1, flags);
    } else if ([action isEqual:@"key"]) {
        CGKeyCode code = (CGKeyCode)SPNum(req, @"keycode", 0);
        BOOL downOnly = SPBool(req, @"down_only", NO), upOnly = SPBool(req, @"up_only", NO);
        if (!upOnly) {
            CGEventRef e = CGEventCreateKeyboardEvent(NULL, code, true);
            CGEventSetFlags(e, flags);
            CGEventPost(kCGHIDEventTap, e);
            CFRelease(e);
            sleepSeconds(SPNum(req, @"hold", 0.03));
        }
        if (!downOnly) {
            CGEventRef e = CGEventCreateKeyboardEvent(NULL, code, false);
            CGEventSetFlags(e, flags);
            CGEventPost(kCGHIDEventTap, e);
            CFRelease(e);
        }
    } else if ([action isEqual:@"scroll"]) {
        CGScrollEventUnit unit = [SPStr(req, @"units") isEqual:@"line"] ? kCGScrollEventUnitLine : kCGScrollEventUnitPixel;
        if (req[@"x"]) postMouse(kCGEventMouseMoved, pointFrom(req, @"x", @"y"), kCGMouseButtonLeft, 0, flags);
        CGEventRef e = CGEventCreateScrollWheelEvent(NULL, unit, 2, (int32_t)SPNum(req, @"dy", 0), (int32_t)SPNum(req, @"dx", 0));
        CGEventSetFlags(e, flags);
        CGEventPost(kCGHIDEventTap, e);
        CFRelease(e);
    } else if ([action isEqual:@"gesture"]) {
        return postGesture(req, flags);
    } else {
        return SPError(@"post: unknown action %@ (move down up click drag key scroll gesture)", action ?: @"(none)");
    }
    return @{@"posted": action};
}

// ---- event tap ----
static CFMachPortRef gTap;
static CFRunLoopRef gTapLoop;
static int gTapFD = -1;
static unsigned long long gTapCount;
static dispatch_semaphore_t gTapDone;

static CGEventRef tapCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *refcon) {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (gTap) CGEventTapEnable(gTap, true);
        return event;
    }
    CGPoint loc = CGEventGetLocation(event);
    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
    for (int i = 0; i <= SPScrollInverted; ++i) {
        if (!(i <= 12 || (i >= 36 && i <= 60) || (i >= 88 && i <= 99) || i == kCGScrollWheelEventMomentumPhase || i == SPScrollInverted)) continue;
        int64_t v = CGEventGetIntegerValueField(event, (CGEventField)i);
        if (v) fields[[NSString stringWithFormat:@"%d", i]] = @(v);
    }
    NSDictionary *line = @{@"ns": @(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)), @"type": @(type),
                           @"loc": @{@"x": @(loc.x), @"y": @(loc.y)},
                           @"flags": [NSString stringWithFormat:@"0x%llx", (unsigned long long)CGEventGetFlags(event)],
                           @"timestamp": @(CGEventGetTimestamp(event)),
                           @"target_pid": @(CGEventGetIntegerValueField(event, kCGEventTargetUnixProcessID)),
                           @"source_pid": @(CGEventGetIntegerValueField(event, kCGEventSourceUnixProcessID)),
                           @"window_51": @(CGEventGetIntegerValueField(event, 51)),
                           @"window_under_pointer": @(CGEventGetIntegerValueField(event, kCGMouseEventWindowUnderMousePointer)),
                           @"fields": fields};
    NSString *s = [SPJSONLine(line) stringByAppendingString:@"\n"];
    const char *c = s.UTF8String;
    if (gTapFD >= 0) {
        (void)!write(gTapFD, c, strlen(c));
        gTapCount++;
    }
    return event;
}

static NSDictionary *tapStart(NSDictionary *req) {
    if (gTap) return SPError(@"tap already running");
    NSString *path = SPStr(req, @"path");
    if (!path) return SPError(@"tap_start needs path");
    gTapFD = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (gTapFD < 0) return SPError(@"cannot open %@", path);
    CGEventTapLocation where = [SPStr(req, @"where") isEqual:@"hid"] ? kCGHIDEventTap : kCGSessionEventTap;
    gTap = CGEventTapCreate(where, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly, kCGEventMaskForAllEvents, tapCallback, NULL);
    if (!gTap) {
        close(gTapFD);
        gTapFD = -1;
        return SPError(@"CGEventTapCreate failed (grant ListenEvent/Accessibility: run tcc.sh)");
    }
    gTapCount = 0;
    gTapDone = dispatch_semaphore_create(0);
    CFMachPortRef tap = gTap;
    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        gTapLoop = CFRunLoopGetCurrent();
        CFRunLoopSourceRef src = CFMachPortCreateRunLoopSource(NULL, tap, 0);
        CFRunLoopAddSource(gTapLoop, src, kCFRunLoopCommonModes);
        CGEventTapEnable(tap, true);
        dispatch_semaphore_signal(ready);
        CFRunLoopRun();
        CFRunLoopRemoveSource(gTapLoop, src, kCFRunLoopCommonModes);
        CFRelease(src);
        dispatch_semaphore_signal(gTapDone);
    });
    dispatch_semaphore_wait(ready, DISPATCH_TIME_FOREVER);
    return @{@"tap": @"started", @"path": path};
}

static NSDictionary *tapStop(void) {
    if (!gTap) return SPError(@"no tap running");
    CGEventTapEnable(gTap, false);
    CFRunLoopStop(gTapLoop);
    dispatch_semaphore_wait(gTapDone, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC));
    CFMachPortInvalidate(gTap);
    CFRelease(gTap);
    gTap = NULL;
    gTapLoop = NULL;
    close(gTapFD);
    gTapFD = -1;
    return @{@"tap": @"stopped", @"events": @(gTapCount)};
}

void SPRegisterInputCommands(SPServer *server) {
    [server registerCommand:@"post" queue:SPQueueBackground handler:^(NSDictionary *req, SPReply reply) {
        reply(doPost(req));
    }];
    [server registerCommand:@"tap_start" queue:SPQueueBackground handler:^(NSDictionary *req, SPReply reply) {
        reply(tapStart(req));
    }];
    [server registerCommand:@"tap_stop" queue:SPQueueBackground handler:^(NSDictionary *req, SPReply reply) {
        reply(tapStop());
    }];
}
