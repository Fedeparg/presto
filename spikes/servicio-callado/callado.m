// ¿Qué órdenes al reproductor paran el hilo que las da hasta que el servicio de audio contesta? Las que esperan respuesta;
// y si no contesta, desde el hilo principal no se sale nunca.
//
// Sin servicio de audio, sin cuenta y sin sonido. El que da la orden es el código de MediaPlayer; lo de mentira es el servicio,
// que la recibe y se calla. Resultados, en docs/fases/fase-9-prueba-real.md.
//
//   clang -O1 -fobjc-arc -Wno-objc-method-access -framework Foundation callado.m -o /tmp/callado
//   for o in posicion estado actual saltar elegir leer-repetir sonar pausar parar siguiente principio volumen repetir; do /tmp/callado $o; done
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <objc/runtime.h>

@interface NSObject (MediaPlayer)
- (instancetype)initWithClientIdentifier:(NSString *)name queue:(dispatch_queue_t)queue;
- (double)currentPlaybackTime;
- (void)setCurrentPlaybackTime:(double)seconds;
- (long)playbackState;
- (id)nowPlayingItem;
- (void)_setNowPlayingItemWithIdentifier:(NSString *)identifier;
- (long)_serverRepeatMode;
- (void)setRepeatMode:(long)mode;
- (void)setRelativeVolume:(float)volume;
- (void)play;
- (void)pause;
- (void)stop;
- (void)skipToNextItem;
- (void)skipToBeginning;
@end

/// Lo que MediaPlayer espera antes de rendirse son 4 s: aquí se espera algo más.
static const unsigned patience = 7;

static NSXPCInterface *serverInterface(void) {
    return [NSXPCInterface interfaceWithProtocol:NSProtocolFromString(@"MPMusicPlayerControllerApplicationServer")];
}

/// El servicio de mentira: lo recibe todo y no contesta a nada.
@interface Server : NSObject <NSXPCListenerDelegate>
@property NSXPCConnection *connection;
@property NSMutableArray *replies;
@end
@implementation Server
- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)connection {
    connection.exportedInterface = serverInterface();
    connection.exportedObject = self;
    [connection resume];
    self.connection = connection;
    return YES;
}
/// Si la respuesta se soltara, el que pregunta recibiría un error: hay que guardarla.
- (void)getTimeSnapshotWithReply:(void (^)(id))reply { self.replies = [@[ [reply copy] ] mutableCopy]; }
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
    return [super methodSignatureForSelector:selector] ?: [NSMethodSignature signatureWithObjCTypes:"v@:@@"];
}
- (void)forwardInvocation:(NSInvocation *)invocation {}
@end

static void doNothing(id self, SEL selector) {}
static BOOL isStarted(id self, SEL selector) { return YES; }

int main(int count, char **arguments) {
    setbuf(stdout, NULL);
    NSDictionary<NSString *, void (^)(id)> *orders = @{
        @"posicion" : ^(id p) { [p currentPlaybackTime]; }, @"estado" : ^(id p) { [p playbackState]; },
        @"actual" : ^(id p) { [p nowPlayingItem]; }, @"saltar" : ^(id p) { [p setCurrentPlaybackTime:30]; },
        @"elegir" : ^(id p) { [p _setNowPlayingItemWithIdentifier:@"x"]; }, @"leer-repetir" : ^(id p) { [p _serverRepeatMode]; },
        @"sonar" : ^(id p) { [p play]; }, @"pausar" : ^(id p) { [p pause]; }, @"parar" : ^(id p) { [p stop]; },
        @"siguiente" : ^(id p) { [p skipToNextItem]; }, @"principio" : ^(id p) { [p skipToBeginning]; },
        @"volumen" : ^(id p) { [p setRelativeVolume:0.5]; }, @"repetir" : ^(id p) { [p setRepeatMode:2]; },
    };
    NSString *name = count > 1 ? @(arguments[1]) : @"";
    void (^order)(id) = orders[name];
    if (!order) { printf("Órdenes: %s\n", [orders.allKeys componentsJoinedByString:@" "].UTF8String); return 2; }

    dlopen("/System/Library/Frameworks/MediaPlayer.framework/MediaPlayer", RTLD_NOW);
    Class application = NSClassFromString(@"MPMusicPlayerApplicationController"), base = NSClassFromString(@"MPMusicPlayerController");
    Ivar place = class_getInstanceVariable(base, "_connection");
    if (!application || !place) { printf("Este macOS ha cambiado por dentro: la prueba no vale.\n"); return 3; }
    // Que no arranque el servicio de verdad.
    for (Class type in @[ application, base ]) class_replaceMethod(type, sel_registerName("_establishConnectionIfNeeded"), (IMP)doNothing, "v@:");
    class_replaceMethod(application, sel_registerName("_isServiceStarted"), (IMP)isStarted, "B@:");

    Server *server = [Server new];
    NSXPCListener *listener = [NSXPCListener anonymousListener];
    listener.delegate = server;
    [listener resume];
    NSXPCConnection *connection = [[NSXPCConnection alloc] initWithListenerEndpoint:listener.endpoint];
    connection.remoteObjectInterface = serverInterface();
    [connection resume];
    id player = [[application alloc] initWithClientIdentifier:@"presto.prueba.sin.servicio" queue:nil];
    object_setIvarWithStrongDefault(player, place, connection);

    [NSThread detachNewThreadWithBlock:^{
        sleep(patience);
        printf("%-13s A LOS %u s SIGUE ESPERANDO\n", name.UTF8String, patience);
        _exit(42);
    }];
    dispatch_async(dispatch_get_main_queue(), ^{
        CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
        order(player);
        printf("%-13s vuelve a los %.0f ms\n", name.UTF8String, (CFAbsoluteTimeGetCurrent() - start) * 1000);
        _exit(0);
    });
    [NSRunLoop.mainRunLoop run];
}
