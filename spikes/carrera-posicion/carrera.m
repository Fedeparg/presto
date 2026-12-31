// ¿Se puede leer la posición del reproductor fuera del hilo principal? No: cierra la app.
//
// Prueba de esfuerzo sin servicio de audio, sin cuenta y sin sonido. El código que lee y el que escribe la posición
// guardada son los de MediaPlayer; lo único de mentira es el servicio, que contesta al momento. Cada caso va en su
// propio proceso, porque lo normal es que se cierre. Resultados, en docs/fases/fase-9-prueba-real.md.
//
//   clang -O1 -fobjc-arc -Wno-objc-method-access -framework Foundation carrera.m -o /tmp/carrera
//   for c in principal lecturas lecturas-tras-orden fuera-y-avisos en-fila-y-avisos fuera-y-ordenes; do /tmp/carrera $c 15; done
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <execinfo.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <signal.h>
#import <stdatomic.h>

@interface NSObject (MediaPlayer)
- (instancetype)initWithClientIdentifier:(NSString *)name queue:(dispatch_queue_t)queue;
- (dispatch_queue_t)queue;
- (double)currentPlaybackTime;
- (void)play;
- (void)applyServerStateUpdateRecord:(id)record;
- (void)setHasTimeSnapshot:(BOOL)has;
- (void)setTimeSnapshot:(id)snapshot;
+ (id)snapshotWithElapsedTime:(double)elapsed duration:(double)duration rate:(float)rate atTimestamp:(double)time state:(long)state;
@end

static atomic_ulong reads, updates, orders;
static CFAbsoluteTime start;

static id newSnapshot(void) {
    return [NSClassFromString(@"MPMusicPlayerControllerNowPlayingTimeSnapshot") snapshotWithElapsedTime:drand48() * 200 duration:200 rate:1 atTimestamp:CFAbsoluteTimeGetCurrent() state:1];
}

/// El servicio de mentira: da una posición cuando se le pregunta y no hace nada con lo demás.
@interface Server : NSObject
@end
@implementation Server
- (void)getTimeSnapshotWithReply:(void (^)(id))reply { reply(newSnapshot()); }
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
    return [super methodSignatureForSelector:selector] ?: [NSMethodSignature signatureWithObjCTypes:"v@:@@"];
}
- (void)forwardInvocation:(NSInvocation *)invocation {}
@end

static Server *server;
static void onServer(id self, SEL selector, void (^block)(id)) { block(server); }
static void onServerAsync(id self, SEL selector, void (^block)(id), id onError) {}
static void onServerAsyncTimeout(id self, SEL selector, void (^block)(id), id onError, double timeout, BOOL retry) {}
static void doNothing(id self, SEL selector) {}
static BOOL isStarted(id self, SEL selector) { return YES; }

static void replace(Class type, const char *name, IMP implementation) {
    Method method = class_getInstanceMethod(type, sel_registerName(name));
    if (!method) { printf("Este macOS ya no tiene %s: la prueba no vale.\n", name); exit(3); }
    class_replaceMethod(type, sel_registerName(name), implementation, method_getTypeEncoding(method));
}

static void didCrash(int number) {
    char text[256];
    int length = snprintf(text, sizeof text, "SE CIERRA (señal %d, %s) a los %.3f s: %lu lecturas, %lu avisos, %lu órdenes\n", number,
                          pthread_main_np() ? "hilo principal" : "otro hilo", CFAbsoluteTimeGetCurrent() - start, atomic_load(&reads), atomic_load(&updates), atomic_load(&orders));
    write(1, text, length);
    void *frames[8];
    backtrace_symbols_fd(frames, backtrace(frames, 8), 1);
    _exit(42);
}

static void readOnce(id player) { [player currentPlaybackTime]; atomic_fetch_add(&reads, 1); }
static void orderOnce(id player) { [player play]; atomic_fetch_add(&orders, 1); }

static void readForever(id player, dispatch_queue_t queue) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        for (;;) @autoreleasepool {
            if (queue) dispatch_sync(queue, ^{ readOnce(player); }); else readOnce(player);
        }
    });
}

/// Los avisos llegan por un hilo del sistema, y MediaPlayer los aplica en su cola, que es la principal.
static void updateForever(id player) {
    [NSThread detachNewThreadWithBlock:^{
        for (;;) @autoreleasepool {
            id record = [NSClassFromString(@"MPMusicPlayerServerStateUpdateRecord") new];
            [record setHasTimeSnapshot:YES];
            [record setTimeSnapshot:newSnapshot()];
            [player applyServerStateUpdateRecord:record];
            atomic_fetch_add(&updates, 1);
            usleep(20);
        }
    }];
}

int main(int count, char **arguments) {
    NSString *mode = count > 1 ? @(arguments[1]) : @"";
    double seconds = count > 2 ? atof(arguments[2]) : 15;
    setbuf(stdout, NULL);
    for (NSNumber *number in @[@SIGSEGV, @SIGBUS, @SIGILL, @SIGTRAP, @SIGABRT]) signal(number.intValue, didCrash);

    dlopen("/System/Library/Frameworks/MediaPlayer.framework/MediaPlayer", RTLD_NOW);
    server = [Server new];
    Class application = NSClassFromString(@"MPMusicPlayerApplicationController");
    for (Class type in @[application, NSClassFromString(@"MPMusicPlayerController")]) {
        replace(type, "_establishConnectionIfNeeded", (IMP)doNothing);
        replace(type, "onServer:", (IMP)onServer);
        replace(type, "onServerAsync:errorHandler:", (IMP)onServerAsync);
        replace(type, "onServerAsync:errorHandler:timeout:retryEnabled:", (IMP)onServerAsyncTimeout);
    }
    replace(application, "_isServiceStarted", (IMP)isStarted);

    // Sin cola, que es como lo crea MusicKit.
    id player = [[application alloc] initWithClientIdentifier:@"presto.prueba.sin.servicio" queue:nil];
    [player currentPlaybackTime];
    printf("%s (los avisos se aplican en %s): ", mode.UTF8String, dispatch_queue_get_label([player queue]));
    start = CFAbsoluteTimeGetCurrent();

    if ([mode isEqual:@"principal"]) {
        updateForever(player);
        [NSTimer scheduledTimerWithTimeInterval:0.00005 repeats:YES block:^(NSTimer *timer) {
            for (int i = 0; i < 200; i++) { readOnce(player); if (i % 50 == 0) orderOnce(player); }
        }];
    } else if ([mode isEqual:@"lecturas"]) {
        for (int i = 0; i < 6; i++) readForever(player, nil);
    } else if ([mode isEqual:@"lecturas-tras-orden"]) {
        // Una orden borra la posición y, ya acabada, seis lecturas a la vez se encuentran con que no está.
        [NSThread detachNewThreadWithBlock:^{
            for (;;) @autoreleasepool {
                orderOnce(player);
                dispatch_apply(6, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) { @autoreleasepool { for (int k = 0; k < 20; k++) readOnce(player); } });
            }
        }];
    } else if ([mode isEqual:@"fuera-y-avisos"]) {
        readForever(player, nil);
        updateForever(player);
    } else if ([mode isEqual:@"en-fila-y-avisos"]) {
        dispatch_queue_t queue = dispatch_queue_create("en-fila", DISPATCH_QUEUE_SERIAL);
        for (int i = 0; i < 4; i++) readForever(player, queue);
        updateForever(player);
    } else if ([mode isEqual:@"fuera-y-ordenes"]) {
        readForever(player, nil);
        [NSTimer scheduledTimerWithTimeInterval:0.00005 repeats:YES block:^(NSTimer *timer) { orderOnce(player); }];
    } else {
        printf("no conozco ese caso\n");
        return 2;
    }
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
    printf("aguanta %.0f s: %lu lecturas, %lu avisos, %lu órdenes\n", seconds, atomic_load(&reads), atomic_load(&updates), atomic_load(&orders));
    _exit(0);
}
