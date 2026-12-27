// SugarplumProbe: the probe's own activation state (`state`), the detailed `apps` fields' helpers and
// `dock_items` (AX tree of the Dock). The `state` command keeps two bounded logs recorded on the main thread:
// local mouse-down events (with NSApp.active at that moment) and activation/key notifications.
#import "SPCommon.h"

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <sys/time.h>

static const NSUInteger kLogMax = 50;
static NSMutableArray<NSDictionary *> *gMouseDowns;
static NSMutableArray<NSDictionary *> *gActivationLog;
static NSInteger gStatusItemActions;

static int64_t wallMs(void) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (int64_t)tv.tv_sec * 1000 + tv.tv_usec / 1000;
}

static void appendLog(NSMutableArray *log, NSDictionary *entry) {
    [log addObject:entry];
    if (log.count > kLogMax) [log removeObjectsInRange:NSMakeRange(0, log.count - kLogMax)];
}

void SPStatusItemActionBump(void) {
    gStatusItemActions++;
}

static id windowNumberOrNull(NSWindow *w) {
    return w ? @(w.windowNumber) : (id)[NSNull null];
}

static void installLogging(void) {
    gMouseDowns = [NSMutableArray array];
    gActivationLog = [NSMutableArray array];
    NSEventMask mask = NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown;
    [NSEvent addLocalMonitorForEventsMatchingMask:mask handler:^NSEvent *(NSEvent *e) {
        NSString *type = e.type == NSEventTypeLeftMouseDown ? @"left" : e.type == NSEventTypeRightMouseDown ? @"right" : @"other";
        appendLog(gMouseDowns, @{@"ms": @(wallMs()), @"type": type, @"window": @(e.windowNumber),
                                 @"app_active": @(NSApp.active), @"click_count": @(e.clickCount),
                                 @"flags": @((unsigned long long)e.modifierFlags)});
        return e;
    }];
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    NSArray *names = @[NSApplicationDidBecomeActiveNotification, NSApplicationDidResignActiveNotification,
                       NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification];
    for (NSString *name in names) {
        [nc addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) {
            NSString *what = [name stringByReplacingOccurrencesOfString:@"Notification" withString:@""];
            NSDictionary *entry = @{@"ms": @(wallMs()), @"what": what};
            if ([n.object isKindOfClass:[NSWindow class]]) {
                entry = @{@"ms": entry[@"ms"], @"what": what, @"window": @([(NSWindow *)n.object windowNumber])};
            }
            appendLog(gActivationLog, entry);
        }];
    }
}

static NSDictionary *probeState(NSDictionary *req) {
    NSMutableArray *windows = [NSMutableArray array];
    for (NSWindow *w in NSApp.windows) {
        if (w.windowNumber <= 0) continue;
        [windows addObject:@{@"number": @(w.windowNumber), @"class": NSStringFromClass([w class]),
                             @"title": w.title ?: @"", @"level": @(w.level), @"visible": @(w.visible),
                             @"is_key": @(w.keyWindow), @"is_main": @(w.mainWindow),
                             @"can_become_key": @(w.canBecomeKeyWindow), @"can_become_main": @(w.canBecomeMainWindow)}];
    }
    NSDictionary *r = @{@"active": @(NSApp.active), @"key_window": windowNumberOrNull(NSApp.keyWindow),
                        @"main_window": windowNumberOrNull(NSApp.mainWindow), @"windows": windows,
                        @"mouse_downs": [gMouseDowns copy], @"status_item_actions": @(gStatusItemActions),
                        @"activation_log": [gActivationLog copy]};
    if (SPBool(req, @"clear", NO)) {
        [gMouseDowns removeAllObjects];
        [gActivationLog removeAllObjects];
    }
    return r;
}

// ---- Dock AX tree ----
static id axAttr(AXUIElementRef el, CFStringRef attr) {
    CFTypeRef v = NULL;
    if (AXUIElementCopyAttributeValue(el, attr, &v) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(v);
}

// {x,y,w,h} of an element in global top-left points, or null.
static id axFrame(AXUIElementRef el) {
    CGPoint pos = CGPointZero;
    CGSize size = CGSizeZero;
    id p = axAttr(el, kAXPositionAttribute), s = axAttr(el, kAXSizeAttribute);
    BOOL ok = p && s && AXValueGetValue((__bridge AXValueRef)p, kAXValueTypeCGPoint, &pos) &&
              AXValueGetValue((__bridge AXValueRef)s, kAXValueTypeCGSize, &size);
    return ok ? @{@"x": @(pos.x), @"y": @(pos.y), @"w": @(size.width), @"h": @(size.height)} : (id)[NSNull null];
}

static NSDictionary *dockItem(AXUIElementRef el) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"title"] = axAttr(el, kAXTitleAttribute) ?: [NSNull null];
    d[@"subrole"] = axAttr(el, kAXSubroleAttribute) ?: [NSNull null];
    d[@"frame"] = axFrame(el);
    id running = axAttr(el, CFSTR("AXIsApplicationRunning"));
    d[@"running"] = [running isKindOfClass:[NSNumber class]] ? running : [NSNull null];
    id url = axAttr(el, kAXURLAttribute);
    d[@"url"] = [url isKindOfClass:[NSURL class]] ? [(NSURL *)url absoluteString] : [url isKindOfClass:[NSString class]] ? url : [NSNull null];
    return d;
}

static NSDictionary *dockItems(void) {
    NSRunningApplication *dock = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.dock"].firstObject;
    if (!dock) return SPError(@"dock_items: com.apple.dock is not running");
    AXUIElementRef app = AXUIElementCreateApplication(dock.processIdentifier);
    AXUIElementSetMessagingTimeout(app, 2.0);
    CFTypeRef kids = NULL;
    AXError err = AXUIElementCopyAttributeValue(app, kAXChildrenAttribute, &kids);
    if (err != kAXErrorSuccess) {
        CFRelease(app);
        return SPError(@"dock_items: AXChildren of the Dock failed with AXError %d (accessibility permission?)", (int)err);
    }
    NSArray *children = CFBridgingRelease(kids);
    NSMutableArray *items = [NSMutableArray array];
    BOOL foundList = NO;
    for (id child in children) {
        AXUIElementRef list = (__bridge AXUIElementRef)child;
        id role = axAttr(list, kAXRoleAttribute);
        if (![role isEqual:(__bridge NSString *)kAXListRole]) continue;
        foundList = YES;
        for (id item in axAttr(list, kAXChildrenAttribute) ?: @[]) [items addObject:dockItem((__bridge AXUIElementRef)item)];
    }
    CFRelease(app);
    if (!foundList) return SPError(@"dock_items: the Dock has no AXList child");
    return @{@"dock_pid": @(dock.processIdentifier), @"items": items};
}

// ---- where a text is scrolled to ----
static id axFirstChild(AXUIElementRef el, CFStringRef role) {
    for (id child in axAttr(el, kAXChildrenAttribute) ?: @[]) {
        if ([axAttr((__bridge AXUIElementRef)child, kAXRoleAttribute) isEqual:(__bridge NSString *)role]) return child;
    }
    return nil;
}

// The first scroll area with a text of an app's main window. Each reading is null if the app does not answer it. How far the
// text moved is the difference of two `character`s or `text`s; `bar` says whether an end was reached.
static NSDictionary *scrollPosition(NSDictionary *req) {
    NSRunningApplication *app = SPStr(req, @"bundle_id") ? [NSRunningApplication runningApplicationsWithBundleIdentifier:SPStr(req, @"bundle_id")].firstObject
                                                         : [NSRunningApplication runningApplicationWithProcessIdentifier:(pid_t)SPNum(req, @"pid", 0)];
    if (!app) return SPError(@"scroll_position: no such running app (give pid or bundle_id)");
    AXUIElementRef element = AXUIElementCreateApplication(app.processIdentifier);
    AXUIElementSetMessagingTimeout(element, 2.0);
    id window = axAttr(element, kAXMainWindowAttribute);
    CFRelease(element);
    id area = window ? axFirstChild((__bridge AXUIElementRef)window, kAXScrollAreaRole) : nil;
    id text = area ? axFirstChild((__bridge AXUIElementRef)area, kAXTextAreaRole) : nil;
    if (!text) return SPError(@"scroll_position: no text in a scroll area of the main window (accessibility permission?)");
    AXUIElementRef textElement = (__bridge AXUIElementRef)text;

    id bar = axAttr((__bridge AXUIElementRef)area, kAXVerticalScrollBarAttribute);
    id value = bar ? axAttr((__bridge AXUIElementRef)bar, kAXValueAttribute) : nil;
    id visible = axAttr(textElement, kAXVisibleCharacterRangeAttribute);
    CFRange range = {0, 0};
    BOOL hasRange = visible && AXValueGetValue((__bridge AXValueRef)visible, kAXValueTypeCFRange, &range);

    // Where one character is, also while it is scrolled out of sight.
    CFRange character = {(CFIndex)SPNum(req, @"character", 0), 1};
    AXValueRef parameter = AXValueCreate(kAXValueTypeCFRange, &character);
    CFTypeRef bounds = NULL;
    CGRect rect = CGRectZero;
    AXError err = AXUIElementCopyParameterizedAttributeValue(textElement, kAXBoundsForRangeParameterizedAttribute, parameter, &bounds);
    CFRelease(parameter);
    BOOL hasRect = err == kAXErrorSuccess && bounds && AXValueGetValue((AXValueRef)bounds, kAXValueTypeCGRect, &rect) && rect.size.height > 0;
    if (bounds) CFRelease(bounds);
    return @{@"pid": @(app.processIdentifier), @"area": axFrame((__bridge AXUIElementRef)area), @"text": axFrame(textElement),
             @"bar": [value isKindOfClass:[NSNumber class]] ? value : [NSNull null],
             @"visible": hasRange ? @{@"location": @(range.location), @"length": @(range.length)} : (id)[NSNull null],
             @"character": hasRect ? @{@"x": @(rect.origin.x), @"y": @(rect.origin.y), @"w": @(rect.size.width), @"h": @(rect.size.height)}
                                   : (id)[NSNull null]};
}

void SPRegisterStateCommands(SPServer *server) {
    installLogging();
    [server registerCommand:@"state" queue:SPQueueMain handler:^(NSDictionary *req, SPReply reply) {
        reply(probeState(req));
    }];
    [server registerCommand:@"dock_items" queue:SPQueueBackground handler:^(NSDictionary *req, SPReply reply) {
        reply(dockItems());
    }];
    [server registerCommand:@"scroll_position" queue:SPQueueBackground handler:^(NSDictionary *req, SPReply reply) {
        reply(scrollPosition(req));
    }];
}
