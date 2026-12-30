// Does Apple's CoreAnimation render server, the one in QuartzCore, run under Darling and draw what another process commits?
// Run by sugarplum-vm-render-server.sh (#252).
//
// Usage: render-server-probe [--name NAME] [--socket PATH]
//   --name NAME    the Mach service to register instead of com.apple.CARenderServer. Give one of your own on a real Mac. The case
//                  contents-memory needs Big Sur's QuartzCore: a newer one prints no tree.
//   --socket PATH  draw into the sealed memfd of sugarplum-vm-render-server.py too, which checks the same pixels from Linux
//
// This process hosts the server. It starts itself again with --child, and that second process makes a layer tree in a context of
// the server. The host draws the context with QuartzCore's CPU renderer, as SkyLight does (_CGLayerKitFetch), and checks pixels.
// Prints `STEP what` before anything that may hang or crash, `CASE name PASS|FAIL detail`, `INFO ...` and `RESULT PASS|FAIL`.
// QuartzCore's own messages and the whole tree the server got go to stderr.
//
// ABI of Big Sur 20G1443, x86_64, from the disassembly: see the function pointers below. Layer coordinates have y going up, and so
// has the picture: without flag 1 the renderer writes y = 0 to the last row of the memory.
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <mach-o/dyld.h>
#include <poll.h>
#include <servers/bootstrap.h>
#include <spawn.h>
#include <stdatomic.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>

extern char **environ;

@interface CAContext : NSObject
+ (CAContext *)remoteContextWithOptions:(NSDictionary *)options;
@property(readonly) uint32_t contextId;
@property(retain) CALayer *layer;
@end

enum { W = 2560, H = 1600, FRAMES = 7, WAIT_MS = 8000 };
enum { RED = 0xFFFF0000, GREEN = 0xFF00FF00, BLUE = 0xFF0000FF, YELLOW = 0xFFFFFF00, WHITE = 0xFFFFFFFF, MAGENTA = 0xFFFF00FF };
enum { SOLID_1 = 0xFF336699, SOLID_2 = 0xFF993366, DRAWN_1 = 0xFFFF8000, DRAWN_2 = 0xFF8000FF, SHADOWED = 0xFF40A040,
       PANEL = 0xFFCCCCCC, DARKER = 0xFF4C4C4C, WINDOW = 0xFFDDEEFF };

// ---------------------------------------------------------------- both processes

// One line at a time over the pipes between them. Returns 0 at the end of the pipe or if `wait` ms pass without a byte.
static int read_line(int fd, char *line, size_t size, int wait) {
    size_t n = 0;
    while (n + 1 < size) {
        struct pollfd p = { .fd = fd, .events = POLLIN };
        if (poll(&p, 1, wait) <= 0 || read(fd, line + n, 1) != 1) break;
        if (line[n] == '\n') { line[n] = 0; return 1; }
        n++;
    }
    line[n] = 0;
    return 0;
}

// The two kinds of memory entry that CA::Render::Shmem::port (0x7fff26e4b2ea) makes, with its flags: MAP_MEM_VM_SHARE and
// MAP_MEM_USE_DATA_ADDR, and write access for a backing store, which QuartzCore allocates as purgeable memory. The other one is for
// read-only memory of the app, which need not begin on a page.
enum { ENTRIES = 2, SHARE_READ = 0x500001, SHARE_WRITE = 0x500003, ALLOCATE = 0x33000003, MAP_FLAGS = 0x33100001 };
static const struct { const char *name; vm_prot_t flags, prot; size_t offset, size; } entries[ENTRIES] = {
    { "memory-entry-writable", SHARE_WRITE, VM_PROT_READ | VM_PROT_WRITE, 0, 5 * 4096 - 100 },
    { "memory-entry-readonly", SHARE_READ, VM_PROT_READ, 0x40, 4096 + 100 },
};
typedef struct {
    mach_msg_header_t head;
    mach_msg_body_t body;
    mach_msg_port_descriptor_t ports[ENTRIES];
    char trailer[128];
} entries_message;

// ---------------------------------------------------------------- the app

static CGColorSpaceRef srgb(void) {
    static CGColorSpaceRef space;
    if (!space) space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    return space;
}
static CGColorRef color(uint32_t argb) {
    CGFloat c[4] = { (argb >> 16 & 255) / 255., (argb >> 8 & 255) / 255., (argb & 255) / 255., (argb >> 24) / 255. };
    return (CGColorRef)[(id)CGColorCreate(srgb(), c) autorelease];
}

static uint32_t drawn_color = DRAWN_1;

// Its contents are drawn by an app's code, so they are in a CABackingStore, like those of most views.
@interface DrawnLayer : CALayer
@end
@implementation DrawnLayer
- (void)drawInContext:(CGContextRef)context {
    CGRect all = self.bounds;
    if ([self.name isEqual:@"label"]) {
        // The left half is half black, and the rest stays clear.
        CGContextSetFillColorWithColor(context, color(0x80000000));
        CGContextFillRect(context, CGRectMake(0, 0, all.size.width / 2, all.size.height));
        return;
    }
    CGContextSetFillColorWithColor(context, color([self.name isEqual:@"window"] ? WINDOW : drawn_color));
    CGContextFillRect(context, all);
    if ([self.name isEqual:@"drawn"]) {
        // The lower left quarter.
        CGContextSetFillColorWithColor(context, color(BLUE));
        CGContextFillRect(context, CGRectMake(0, 0, all.size.width / 2, all.size.height / 2));
    }
}
@end

static id add(CALayer *parent, Class class, NSString *name, CGRect frame) {
    CALayer *layer = [class layer];
    layer.name = name;
    layer.frame = frame;
    [parent addSublayer:layer];
    if (class == [DrawnLayer class]) [layer setNeedsDisplay];
    return layer;
}

// 64x64 pixels: red and green above, blue and yellow below.
static id quadrants(void) {
    CGContextRef bitmap = CGBitmapContextCreate(NULL, 64, 64, 8, 0, srgb(), kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    const uint32_t colors[4] = { BLUE, YELLOW, RED, GREEN };
    for (int i = 0; i < 4; i++) {
        CGContextSetFillColorWithColor(bitmap, color(colors[i]));
        CGContextFillRect(bitmap, CGRectMake(i % 2 * 32, i / 2 * 32, 32, 32));
    }
    CGImageRef image = CGBitmapContextCreateImage(bitmap);
    CGContextRelease(bitmap);
    return [(id)image autorelease];
}

static CALayer *make_tree(void) {
    CALayer *root = [CALayer layer];
    root.name = @"root";
    root.frame = CGRectMake(0, 0, W, H);
    root.backgroundColor = color(WHITE);
    [add(root, [CALayer class], @"marker", CGRectMake(0, 0, 10, 10)) setBackgroundColor:color(MAGENTA)];
    [add(root, [CALayer class], @"solid", CGRectMake(20, 20, 80, 60)) setBackgroundColor:color(SOLID_1)];
    [add(root, [CALayer class], @"bitmap", CGRectMake(120, 20, 64, 64)) setContents:quadrants()];
    add(root, [DrawnLayer class], @"drawn", CGRectMake(200, 20, 60, 60));
    CATextLayer *text = add(root, [CATextLayer class], @"text", CGRectMake(20, 100, 200, 40));
    text.string = @"Render 5";
    text.fontSize = 28;
    text.foregroundColor = color(0xFF000000);
    CALayer *shadow = add(root, [CALayer class], @"shadow", CGRectMake(240, 110, 50, 40));
    shadow.backgroundColor = color(SHADOWED);
    shadow.shadowOpacity = 1;
    shadow.shadowRadius = 2;
    shadow.shadowOffset = CGSizeMake(8, -8);
    CALayer *panel = add(root, [CALayer class], @"panel", CGRectMake(20, 160, 200, 60));
    panel.backgroundColor = color(PANEL);
    // What AppKit sets for the labels of a menu.
    [add(panel, [DrawnLayer class], @"label", CGRectMake(0, 0, 200, 60)) setCompositingFilter:@"plusD"];
    // As large as the contents of a real window, so that the time for a frame means something.
    add(root, [DrawnLayer class], @"window", CGRectMake(400, 0, W - 400, H));
    return root;
}

static int child_main(int commands, int replies, const char *entry_service, const char *server) {
    alarm(55);
    signal(SIGPIPE, SIG_IGN);
    char line[256];
    char *memory[ENTRIES] = { 0 };
    entries_message message = { .head = { .msgh_size = offsetof(entries_message, trailer), .msgh_id = 1,
        .msgh_bits = MACH_MSGH_BITS_COMPLEX | MACH_MSGH_BITS(MACH_MSG_TYPE_MOVE_SEND, 0) }, .body = { ENTRIES } };
    kern_return_t made[ENTRIES], looked_up, sent;
    for (int i = 0; i < ENTRIES; i++) {
        vm_address_t address = 0;
        made[i] = vm_allocate(mach_task_self(), &address, 5 * 4096, ALLOCATE);
        memory_object_size_t size = entries[i].size;
        mach_port_t port = MACH_PORT_NULL;
        if (made[i] == KERN_SUCCESS) {
            memory[i] = (char *)address + entries[i].offset;
            memset(memory[i], 'A', size);
            made[i] = mach_make_memory_entry_64(mach_task_self(), &size, (vm_address_t)memory[i], entries[i].flags, &port, MACH_PORT_NULL);
        }
        message.ports[i] = (mach_msg_port_descriptor_t){ .name = port, .disposition = MACH_MSG_TYPE_MOVE_SEND,
                                                         .type = MACH_MSG_PORT_DESCRIPTOR };
    }
    looked_up = bootstrap_look_up(bootstrap_port, (char *)entry_service, &message.head.msgh_remote_port);
    sent = mach_msg(&message.head, MACH_SEND_MSG | MACH_SEND_TIMEOUT, message.head.msgh_size, 0, 0, 3000, 0);
    dprintf(replies, "entries made=0x%x,0x%x look_up=0x%x sent=0x%x\n", made[0], made[1], looked_up, sent);

    CAContext *context = nil;
    CALayer *root = nil;
    while (read_line(commands, line, sizeof line, -1)) @autoreleasepool {
        @try {
            if (!strcmp(line, "memory")) {
                for (int i = 0; i < ENTRIES; i++) if (memory[i]) memset(memory[i], 'B', entries[i].size);
                dprintf(replies, "memory\n");
            } else if (!strcmp(line, "context")) {
                mach_port_t port = MACH_PORT_NULL;
                kern_return_t found = bootstrap_look_up(bootstrap_port, (char *)(server ?: "com.apple.CARenderServer"), &port);
                NSMutableDictionary *options = [NSMutableDictionary dictionary];
                if (server) [options setObject:[NSString stringWithUTF8String:server] forKey:@"port_name"];
                // This connects to the server at once. Only contextWithCGSConnection:options:, which AppKit uses, first asks
                // CGSCreateLayerContext whether to (0x7fff2703d68a), so this needs no WindowServer.
                context = [[NSClassFromString(@"CAContext") remoteContextWithOptions:options] retain];
                dprintf(replies, "context %u look_up=0x%x object=%s\n", context.contextId, found, context ? "yes" : "nil");
            } else {
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                if (!strcmp(line, "first")) {
                    root = [make_tree() retain];
                    context.layer = root;
                } else {
                    drawn_color = DRAWN_2;
                    for (CALayer *layer in root.sublayers) {
                        if ([layer.name isEqual:@"solid"]) layer.backgroundColor = color(SOLID_2);
                        if ([layer.name isEqual:@"drawn"]) [layer setNeedsDisplay];
                    }
                }
                [CATransaction commit];
                [CATransaction flush];
                dprintf(replies, "committed\n");
            }
        } @catch (NSException *e) {
            dprintf(replies, "exception in %s: %s: %s\n", line, e.name.UTF8String, e.reason.UTF8String);
        }
    }
    return 0;
}

// ---------------------------------------------------------------- the host

static int passed, failed, to_child, from_child, linux_end = -1;
static pid_t child;
static char current_step[128] = "start";

static void step(const char *what) {
    snprintf(current_step, sizeof current_step, "%s", what);
    printf("STEP %s\n", what);
}
static void __attribute__((format(printf, 3, 4))) report(const char *name, int ok, const char *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    printf("CASE %s %s ", name, ok ? "PASS" : "FAIL");
    vprintf(format, arguments);
    puts("");
    va_end(arguments);
    ok ? passed++ : failed++;
}
static int finish(const char *why) {
    if (child > 0) { kill(child, SIGKILL); waitpid(child, NULL, 0); }
    printf("RESULT %s pass=%d fail=%d%s%s\n", failed || why ? "FAIL" : "PASS", passed, failed, why ? " stopped: " : "", why ?: "");
    return failed || why;
}
static void on_alarm(int number) {
    (void)number;
    if (child > 0) kill(child, SIGKILL);
    dprintf(STDOUT_FILENO, "RESULT FAIL timeout in step: %s\n", current_step);
    _exit(3);
}

// Sends a command to the app and waits for its answer. 0 if it did not come, and then says what became of the app.
static int ask(const char *command, char *answer, size_t size) {
    if (command) dprintf(to_child, "%s\n", command);
    if (read_line(from_child, answer, size, WAIT_MS)) return 1;
    int status = 0;
    usleep(200 * 1000);
    pid_t gone = child > 0 ? waitpid(child, &status, WNOHANG) : 0;
    if (gone > 0) child = 0;
    snprintf(answer, size, gone > 0 ? "the app ended, wait status 0x%x" : "no answer from the app, which still runs", status);
    return 0;
}

// QuartzCore's functions, none of which the SDK declares: the result, the name and the arguments.
#define FUNCTIONS(X) \
    X(uint8_t, CARenderServerRegister, (const char *name))   /* bool: bootstrap_check_in, and into the server's port set */ \
    X(uint8_t, CARenderServerStart, (void))                  /* bool: starts the server's thread */ \
    X(void *, CARenderContextById, (uint32_t id))            /* NULL, or a reference that the caller releases */ \
    X(void, CARenderRelease, (void *object)) \
    X(void, CARenderContextLock, (void *context)) \
    X(void, CARenderContextUnlock, (void *context)) \
    X(uint32_t, CARenderContextGetCommitSeed, (void *context)) /* counts the commits */ \
    X(int, CARenderContextGetProcessId, (void *context)) \
    X(void, CARenderNotificationAddObserver, (int name, void *object, void (*call)(void *, void *argument, void *info), void *argument)) \
    X(void *, CARenderOGLNew, (const void *callbacks, void *argument, uint32_t flags)) \
    X(void, CARenderOGLSetUpdateRect, (void *renderer, const CGRect *)) \
    X(void, CARenderOGLSetFeatureFlags, (void *renderer, uint32_t flags)) \
    X(uint8_t, CARenderSoftwareSetDestination, (void *renderer, void *data, long rowbytes, unsigned long bits_per_pixel, void *mask, \
                                                long mask_rowbytes, int x, int y, int w, int h)) \
    X(void, CARenderOGLRender, (void *renderer, void *update)) \
    X(uint32_t, CARenderUpdateAllocateSeed, (void)) \
    X(void *, CARenderUpdateBegin, (void *buffer, size_t size, double time, const void *stamp, uint32_t seed, const CGRect *bounds)) \
    X(void, CARenderUpdateAddContext, (void *update, void *context)) \
    X(void, CARenderUpdateAddRect, (void *update, const CGRect *)) \
    X(void, CARenderUpdatePrintTrees, (void *update)) \
    X(void, CARenderUpdateFinish, (void *update))
#define DECLARE(result, name, arguments) static result (*name) arguments;
FUNCTIONS(DECLARE)
static const void **kCARenderSoftwareCallbacksRef;  // a variable that points to the callbacks

static int load_symbols(void) {
#define ENTRY(result, name, arguments) { #name, &name },
    const struct { const char *name; void *pointer; } symbols[] = { FUNCTIONS(ENTRY) ENTRY(, kCARenderSoftwareCallbacksRef, ) };
    void *image = dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_NOW);
    NSMutableString *missing = [NSMutableString string];
    if (!image) [missing appendFormat:@"dlopen: %s", dlerror()];
    for (size_t i = 0; image && i < sizeof symbols / sizeof *symbols; i++) {
        void *found = *(void **)symbols[i].pointer = dlsym(image, symbols[i].name);
        if (!found) [missing appendFormat:@" %s", symbols[i].name];
    }
    report("symbols", !missing.length, "missing: %s", missing.length ? missing.UTF8String : "none");
    return !missing.length;
}

static void check_entries(mach_port_t service) {
    char answer[256];
    entries_message message = { 0 };
    kern_return_t received = mach_msg(&message.head, MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0, sizeof message, service, WAIT_MS, 0);
    ask(NULL, answer, sizeof answer);
    const char *mapped[ENTRIES] = { 0 };
    kern_return_t map[ENTRIES] = { 0 };
    char seen[ENTRIES][3] = { 0 };
    for (int i = 0; i < ENTRIES && !received; i++) {
        // As CA::Render::Shmem::new_shmem (0x7fff26edea14) maps it: the address it gets back has to include the offset in the page.
        mach_vm_address_t address = 0;
        map[i] = mach_vm_map(mach_task_self(), &address, entries[i].size, 0, MAP_FLAGS, message.ports[i].name, 0, FALSE,
                             entries[i].prot, entries[i].prot, VM_INHERIT_NONE);
        if (map[i] == KERN_SUCCESS) { mapped[i] = (char *)address; seen[i][0] = mapped[i][0] ?: '0'; }
    }
    char later[256];
    ask("memory", later, sizeof later);
    for (int i = 0; i < ENTRIES; i++) {
        if (mapped[i]) seen[i][1] = mapped[i][entries[i].size - 1] ?: '0';
        report(entries[i].name, !strcmp(seen[i], "AB"), "received=0x%x map=0x%x address=%p read='%s' expected='AB' (the bytes "
               "before and after a write by the app) app: %s", received, map[i], mapped[i], seen[i], answer);
    }
}

static _Atomic int notified;
static void on_commit(void *object, void *argument, void *info) { (void)object; (void)argument; (void)info; notified++; }

// Has the app commit and waits until the server has it.
static int commit(void *context, const char *command, const char *name) {
    char answer[256];
    uint32_t before = CARenderContextGetCommitSeed(context), after = before;
    int notified_before = notified;
    double start = CACurrentMediaTime();
    int answered = ask(command, answer, sizeof answer);
    double done = CACurrentMediaTime();
    while (after == before && CACurrentMediaTime() - done < 5) { usleep(1000); after = CARenderContextGetCommitSeed(context); }
    double seen = CACurrentMediaTime();
    usleep(50 * 1000);
    printf("INFO %s app-ms=%.1f server-ms=%.1f commit-seed=%u->%u commit-notifications=%d\n", name, (done - start) * 1000,
           (seen - start) * 1000, before, after, notified - notified_before);
    report(name, answered && !strcmp(answer, "committed") && after != before, "app: %s, commit seed %u->%u", answer, before, after);
    return after != before;
}

// What the update holds, as QuartzCore prints it: to stderr, and an INFO line for each layer's contents with the kind of memory.
static void print_contents(void *update) {
    FILE *file = tmpfile();
    int saved = dup(STDERR_FILENO);
    if (!file || saved < 0) {
        report("contents-memory", 0, "no temporary file: %s", strerror(errno));
        if (file) fclose(file);
        if (saved >= 0) close(saved);
        return;
    }
    fflush(stderr);
    dup2(fileno(file), STDERR_FILENO);
    CARenderUpdatePrintTrees(update);
    fflush(stderr);
    dup2(saved, STDERR_FILENO);
    close(saved);
    static char text[256 * 1024];
    rewind(file);
    text[fread(text, 1, sizeof text - 1, file)] = 0;
    fclose(file);
    fprintf(stderr, "%s\n", text);
    // Surface::show (0x7fff27010dd4) prints an IOSurface, and Image::show (0x7fff26ed0666) all other memory without saying which:
    // that of a backing store is a memory entry (CA::Render::Shmem), and that of a small CGImage came inside the message.
    char layer[64] = "?";
    int images = 0, surfaces = 0;
    for (char *at = text; (at = strchr(at, '(')); at++) {
        sscanf(at, "(name %63[^)\n]", layer);
        int surface = !strncmp(at, "(surface ", 9), image = !strncmp(at, "(image ", 7);
        if (!surface && !image) continue;
        surfaces += surface;
        images += image;
        const char *store = "backingStore ";
        int backing = at - text >= (long)strlen(store) && !strncmp(at - strlen(store), store, strlen(store));
        printf("INFO contents layer=%s from=%s memory=%s %.*s\n", layer, backing ? "CABackingStore" : "CGImage",
               surface ? "IOSurface" : "not-IOSurface", (int)strcspn(at, "\n"), at);
    }
    // bitmap, drawn, text, label and window
    report("contents-memory", images + surfaces == 5, "layers with contents found=%d expected=5, in an IOSurface=%d", images + surfaces, surfaces);
}

// Draws the whole context into W x H pixels. Returns the milliseconds, or a negative number if it could not.
static double draw(void *renderer, void *context, uint32_t *pixels, uint32_t flags, int print) {
    static char buffer[0x2000];  // SkyLight gives it 0x1fe4 bytes
    CGRect all = CGRectMake(0, 0, W, H);
    double start = CACurrentMediaTime();
    void *update = CARenderUpdateBegin(buffer, sizeof buffer, start, NULL, CARenderUpdateAllocateSeed(), &all);
    if (!update) return -1;
    CARenderContextLock(context);
    CARenderUpdateAddContext(update, context);
    CARenderContextUnlock(context);
    CARenderUpdateAddRect(update, &all);
    CARenderOGLSetUpdateRect(renderer, &all);
    CARenderOGLSetFeatureFlags(renderer, flags);
    if (!CARenderSoftwareSetDestination(renderer, pixels, W * 4, 32, NULL, 0, 0, 0, W, H)) start = INFINITY;
    else CARenderOGLRender(renderer, update);
    double end = CACurrentMediaTime();
    if (print) print_contents(update);
    CARenderUpdateFinish(update);
    return (end - start) * 1000;
}

struct point { int x, y; uint32_t want; };

static size_t word(int x, int y) { return (size_t)(H - 1 - y) * W + x; }
static int near(uint32_t a, uint32_t b) {
    for (int shift = 0; shift < 32; shift += 8) if (abs((int)(a >> shift & 255) - (int)(b >> shift & 255)) > 4) return 0;
    return 1;
}

// Compares pixels, given in layer coordinates, and has the Linux end look at the same ones.
static void check(const char *where, const char *name, const uint32_t *pixels, int linux, const struct point *points, int count) {
    char full[64], detail[512] = "", one[128];
    int ok = 1;
    snprintf(full, sizeof full, "%s-%s", where, name);
    for (int i = 0; i < count; i++) {
        uint32_t found = pixels[word(points[i].x, points[i].y)];
        ok &= near(found, points[i].want);
        char seen = '-';
        if (linux) {
            dprintf(linux_end, "PIXEL %s %zu %08x\n", full, word(points[i].x, points[i].y), points[i].want);
            if (read(linux_end, &seen, 1) != 1) seen = '?';
            ok &= seen == '1';
        }
        snprintf(one, sizeof one, " (%d,%d) found=%08x expected=%08x linux=%c", points[i].x, points[i].y, found, points[i].want, seen);
        strlcat(detail, one, sizeof detail);
    }
    report(full, ok, "%s", detail + 1);
}
#define CHECK(name, ...) \
    check(where, name, pixels, linux, (struct point[]){ __VA_ARGS__ }, sizeof((struct point[]){ __VA_ARGS__ }) / sizeof(struct point))

static void check_scene(const char *where, const uint32_t *pixels, int linux, int second) {
    char name[64];
    uint32_t drawn = second ? DRAWN_2 : DRAWN_1;
    CHECK(second ? "second-solid" : "solid", { 60, 50, second ? SOLID_2 : SOLID_1 }, { 110, 50, WHITE });
    CHECK(second ? "second-drawn" : "drawn", { 215, 35, BLUE }, { 245, 35, drawn }, { 215, 65, drawn }, { 245, 65, drawn });
    CHECK(second ? "second-bitmap" : "bitmap", { 136, 68, RED }, { 168, 68, GREEN }, { 136, 36, BLUE }, { 168, 36, YELLOW });
    if (second) return;
    // The first row of the memory is the top of the picture.
    CHECK("orientation", { 5, 5, MAGENTA }, { 5, H - 6, WHITE });
    CHECK("window", { 1000, 1500, WINDOW }, { W - 5, 5, WINDOW });

    int dark = 0, light = 0, holes = 0;
    for (int y = 100; y < 140; y++) for (int x = 20; x < 220; x++) {
        uint32_t pixel = pixels[word(x, y)];
        if (pixel >> 24 < 251) holes++;
        else if ((pixel >> 8 & 255) < 0x60) dark++;
        else if (near(pixel, WHITE)) light++;
    }
    snprintf(name, sizeof name, "%s-text", where);
    report(name, dark >= 100 && light >= 4000 && !holes, "of 8000 pixels dark=%d (at least 100) white=%d (at least 4000) not-opaque=%d (0)", dark,
           light, holes);

    // Right of the layer, where only the shadow is, and left of it, where none is.
    uint32_t inside = pixels[word(260, 130)], shaded = pixels[word(294, 122)], clear = pixels[word(234, 130)];
    snprintf(name, sizeof name, "%s-shadow", where);
    report(name, near(inside, SHADOWED) && shaded >> 24 > 250 && (shaded & 255) < 0x60 && near(clear, WHITE),
           "layer found=%08x expected=%08x, shadow found=%08x expected=FF and dark, other side found=%08x expected=%08x", inside, SHADOWED,
           shaded, clear, WHITE);

    // Under the label the panel stays opaque and gets darker by the label's alpha. Without the filter it would be 666666.
    holes = 0;
    for (int y = 160; y < 220; y++) for (int x = 20; x < 220; x++) holes += pixels[word(x, y)] >> 24 < 251;
    snprintf(name, sizeof name, "%s-plusd-opaque", where);
    report(name, !holes, "of 12000 pixels not-opaque=%d expected=0", holes);
    CHECK("plusd-color", { 70, 190, DARKER }, { 170, 190, PANEL });
}

static int by_value(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}
static void time_frames(void *renderer, void *context, const char *where, uint32_t *pixels) {
    double ms[FRAMES];
    int drawn = 0;
    char name[64];
    size_t first = word(5, 5), last = word(W - 5, H - 5);  // the marker and the window layer
    for (int i = 0; i < FRAMES; i++) {
        pixels[first] = pixels[last] = 0x5A5A5A5A;
        ms[i] = draw(renderer, context, pixels, 0x80, 0);
        drawn += ms[i] >= 0 && near(pixels[first], MAGENTA) && near(pixels[last], WINDOW);
    }
    qsort(ms, FRAMES, sizeof *ms, by_value);
    printf("INFO %s-frame-time size=%dx%d frames=%d median-ms=%.1f fastest-ms=%.1f slowest-ms=%.1f\n", where, W, H, FRAMES,
           ms[FRAMES / 2], ms[0], ms[FRAMES - 1]);
    snprintf(name, sizeof name, "%s-frames", where);
    report(name, drawn == FRAMES, "timed frames that were drawn=%d expected=%d", drawn, FRAMES);
}

static uint32_t *sealed_buffer(const char *path) {
    struct sockaddr_un address = { .sun_family = AF_UNIX };
    strlcpy(address.sun_path, path, sizeof address.sun_path);
    linux_end = socket(AF_UNIX, SOCK_STREAM, 0);
    struct timeval limit = { .tv_sec = 10 };
    setsockopt(linux_end, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof limit);
    char byte;
    struct iovec data = { .iov_base = &byte, .iov_len = 1 };
    union { struct cmsghdr align; char bytes[CMSG_SPACE(sizeof(int))]; } control = { 0 };
    struct msghdr message = { .msg_iov = &data, .msg_iovlen = 1, .msg_control = &control, .msg_controllen = sizeof control };
    uint32_t *pixels = MAP_FAILED;
    const char *failed_at = "connect";
    if (connect(linux_end, (struct sockaddr *)&address, sizeof address) == 0) {
        failed_at = "receiving the descriptor";
        struct cmsghdr *header = recvmsg(linux_end, &message, 0) == 1 ? CMSG_FIRSTHDR(&message) : NULL;
        if (header && header->cmsg_type == SCM_RIGHTS && header->cmsg_len == CMSG_LEN(sizeof(int))) {
            int fd;
            memcpy(&fd, CMSG_DATA(header), sizeof fd);
            failed_at = "mmap";
            pixels = mmap(NULL, W * H * 4, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
        }
    }
    report("sealed-buffer", pixels != MAP_FAILED, "%s %s", pixels == MAP_FAILED ? "failed at:" : "mapped with", failed_at);
    return pixels;
}

static int host_main(const char *server, const char *socket_path) {
    char answer[256], service[128], self[PATH_MAX], commands[16], replies[16];
    uint32_t size = sizeof self;
    int down[2], up[2];
    signal(SIGALRM, on_alarm);
    signal(SIGPIPE, SIG_IGN);
    alarm(50);

    step("start the app's process");
    mach_port_t inbox = MACH_PORT_NULL;
    snprintf(service, sizeof service, "org.sugarplum.render-server-probe.%d", getpid());
    kern_return_t kr = bootstrap_check_in(bootstrap_port, service, &inbox);
    report("bootstrap", kr == KERN_SUCCESS, "bootstrap_check_in(%s)=0x%x %s", service, kr, bootstrap_strerror(kr));
    if (_NSGetExecutablePath(self, &size) || pipe(down) || pipe(up)) return finish("no path or pipes");
    fcntl(down[1], F_SETFD, FD_CLOEXEC);
    fcntl(up[0], F_SETFD, FD_CLOEXEC);
    snprintf(commands, sizeof commands, "%d", down[0]);
    snprintf(replies, sizeof replies, "%d", up[1]);
    char *arguments[] = { self, "--child", commands, replies, service, (char *)server, NULL };
    int error = posix_spawn(&child, self, NULL, NULL, arguments, environ);
    if (error) { child = 0; return finish(strerror(error)); }
    close(down[0]);
    close(up[1]);
    to_child = down[1];
    from_child = up[0];

    step("share memory entries with QuartzCore's flags");
    check_entries(inbox);

    step("load QuartzCore");
    if (!load_symbols()) return finish("QuartzCore lacks symbols");

    step("register the server");
    int registered = CARenderServerRegister(server);
    mach_port_t port = MACH_PORT_NULL;
    kr = registered ? bootstrap_look_up(bootstrap_port, (char *)(server ?: "com.apple.CARenderServer"), &port)
                    : bootstrap_check_in(bootstrap_port, (char *)(server ?: "com.apple.CARenderServer"), &port);
    report("server-register", registered && !kr, "CARenderServerRegister=%d, then %s=0x%x %s", registered,
           registered ? "bootstrap_look_up" : "our own bootstrap_check_in", kr, bootstrap_strerror(kr));
    step("start the server");
    int started = CARenderServerStart();
    report("server-start", started, "CARenderServerStart=%d", started);

    step("connect the app to the server");
    uint32_t id = 0;
    int answered = ask("context", answer, sizeof answer);
    sscanf(answer, "context %u", &id);
    report("app-connects", answered && id, "app: %s", answer);
    if (!id) return finish("the app has no context in the server");
    void *context = CARenderContextById(id);
    report("context-by-id", context != NULL, "id=%u context=%p", id, context);
    if (!context) return finish("the server does not know the app's context");
    printf("INFO context-pid found=%d expected=%d\n", CARenderContextGetProcessId(context), child);
    CARenderNotificationAddObserver(5, context, on_commit, NULL);  // CA::Render::Context::did_commit (0x7fff26f1869c) posts number 5

    step("first commit");
    if (!commit(context, "first", "first-commit")) return finish("the server did not get the commit");

    step("make the renderer and its memory");
    void *renderer = CARenderOGLNew(*kCARenderSoftwareCallbacksRef, NULL, 0);
    struct { const char *where; uint32_t *pixels; } targets[2] = {
        { "plain", mmap(NULL, W * H * 4, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0) },
        { "sealed", socket_path ? sealed_buffer(socket_path) : MAP_FAILED },
    };
    report("renderer", renderer != NULL, "CARenderOGLNew=%p", renderer);
    if (!renderer) return finish("no renderer");
    for (int second = 0; second < 2; second++) {
        if (second) {
            step("second commit");
            if (!commit(context, "second", "second-commit")) break;
        }
        for (int i = 0; i < 2; i++) {
            uint32_t *pixels = targets[i].pixels;
            if (pixels == MAP_FAILED) continue;
            step([NSString stringWithFormat:@"draw commit %d into %s memory", second + 1, targets[i].where].UTF8String);
            memset(pixels, 0x5A, W * H * 4);
            double ms = draw(renderer, context, pixels, 0x80, 0);
            size_t untouched = 0;
            for (size_t at = 0; at < W * H; at++) untouched += pixels[at] == 0x5A5A5A5A;
            printf("INFO %s-draw commit=%d ms=%.1f pixels-not-written=%zu\n", targets[i].where, second + 1, ms, untouched);
            check_scene(targets[i].where, pixels, i, second);
        }
    }
    step("time full redraws");
    for (int i = 0; i < 2; i++) if (targets[i].pixels != MAP_FAILED) time_frames(renderer, context, targets[i].where, targets[i].pixels);
    step("draw with the rows top down");
    uint32_t *plain = targets[0].pixels;
    memset(plain, 0x5A, W * H * 4);
    draw(renderer, context, plain, 0x81, 0);
    uint32_t first_row = plain[5 * W + 5], last_row = plain[(H - 6) * W + 5];
    report("plain-flag-1", near(first_row, MAGENTA) && near(last_row, WHITE), "y=0 in the first row: found=%08x expected=%08x, last row "
           "found=%08x expected=%08x", first_row, MAGENTA, last_row, WHITE);

    step("print what the server holds");
    draw(renderer, context, plain, 0x80, 1);

    step("end the app");
    CARenderRelease(context);
    close(to_child);
    double start = CACurrentMediaTime();
    int status = -1;
    while (waitpid(child, &status, WNOHANG) == 0 && CACurrentMediaTime() - start < 5) usleep(1000);
    if (status != -1) child = 0;
    report("app-exit", status == 0, "wait status 0x%x expected=0x0", status);
    start = CACurrentMediaTime();
    while ((context = CARenderContextById(id)) && CACurrentMediaTime() - start < 3) { CARenderRelease(context); usleep(10 * 1000); }
    printf("INFO context-after-exit %s after-ms=%.0f\n", context ? "still there" : "gone", (CACurrentMediaTime() - start) * 1000);
    if (linux_end >= 0) dprintf(linux_end, "DONE\n");
    return finish(NULL);
}

int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    setenv("QUARTZCORE_LOG_FILE", "stderr", 1);  // otherwise QuartzCore logs to os_log only
    @autoreleasepool {
        if (argc >= 5 && !strcmp(argv[1], "--child")) return child_main(atoi(argv[2]), atoi(argv[3]), argv[4], argc > 5 ? argv[5] : NULL);
        const char *server = NULL, *socket_path = NULL;
        for (int i = 1; i < argc; i += 2) {
            if (i + 1 < argc && !strcmp(argv[i], "--name")) server = argv[i + 1];
            else if (i + 1 < argc && !strcmp(argv[i], "--socket")) socket_path = argv[i + 1];
            else { fprintf(stderr, "usage: %s [--name NAME] [--socket PATH]\n", argv[0]); return 2; }
        }
        return host_main(server, socket_path);
    }
}
