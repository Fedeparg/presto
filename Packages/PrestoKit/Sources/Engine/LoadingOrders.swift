import Foundation
import ObjectiveC
import os

/// Prepara la cola y deja dada la orden de sonar, sin esperar a que cargue.
///
/// El servicio de audio cumple las órdenes de una en una: la que llega mientras carga una cola espera y sale en cuanto
/// está lista (visto en su registro: de 0 a 1 ms). `ApplicationMusicPlayer.play()` no lo aprovecha: prepara, espera a que
/// la noticia vuelva a la app y entonces manda sonar, y con el hilo principal ocupado son de 32 a 414 ms de silencio.
///
/// Son las dos mismas llamadas que hace MusicKit por dentro, `prepareToPlayWithCompletionHandler:` y el `play` del servicio,
/// pero seguidas. Las dos van por la misma conexión, así que la cola siempre llega antes. No están en las cabeceras
/// públicas: si Apple quita alguna o le cambia los parámetros, `isAvailable` es `false` y se vuelve a esperar.
///
/// Solo desde el hilo principal, como todo lo del reproductor (ver `MusicKitBackend.player`).
@MainActor
package final class LoadingOrders {
    private static let shared = Selector(("applicationMusicPlayer"))
    private static let prepare = Selector(("prepareToPlayWithCompletionHandler:"))
    private static let server = Selector(("onServer:"))
    private static let play = Selector(("play"))
    /// No devuelven nada y reciben un bloque.
    private static let signature = "v@:@?"

    private typealias BlockFunction = @convention(c) (NSObject, Selector, AnyObject) -> Void
    private typealias Function = @convention(c) (AnyObject, Selector) -> Void

    /// El que usa MusicKit, y el de MediaPlayer que hay debajo.
    private let players: (wrapper: NSObject, player: NSObject)?

    /// Hay que crearlo después que `ApplicationMusicPlayer.shared`, que es quien arranca el servicio.
    package convenience init() { self.init(className: CrossfadeControl.playerClassName) }

    init(className: String, variable: String = "_underlyingPlayerController", protocolName: String = "MPMusicPlayerControllerServer") {
        guard let type = NSClassFromString(className) as? NSObject.Type, let wrapper = SystemFunction.object(from: type, Self.shared),
              let player = SystemFunction.object(in: wrapper, variable: variable),
              SystemFunction.has(wrapper, Self.prepare, Self.signature), SystemFunction.has(player, Self.server, Self.signature),
              Self.canPlay(protocolName)
        else {
            players = nil
            return
        }
        players = (wrapper, player)
    }

    package var isAvailable: Bool { players != nil }

    /// El servicio admite `play` sin nada más. Si llevara respuesta, pedirlo pararía el hilo principal hasta que cargue.
    static func canPlay(_ protocolName: String) -> Bool {
        guard let type = NSProtocolFromString(protocolName), let types = protocol_getMethodDescription(type, play, true, true).types else { return false }
        return String(cString: types).filter { !$0.isNumber } == "v@:"
    }

    /// Manda preparar la cola y sonar. Vuelve cuando ha cargado, con el mismo error que daría MusicKit.
    package func prepareAndPlay() async throws { try await prepare { self.sendPlay() } }

    /// - Parameter orders: lo que se manda detrás, en la misma vuelta del hilo principal.
    private func prepare(then orders: () -> Void) async throws {
        guard let players else { return }
        // Nadie garantiza que avise una sola vez, y a la segunda se cerraría la app.
        let isDone = OSAllocatedUnfairLock(initialState: false)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let done: @convention(block) @Sendable (NSError?) -> Void = { error in
                guard isDone.withLock({ wasDone in defer { wasDone = true }; return !wasDone }) else { return }
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
            unsafeBitCast(players.wrapper.method(for: Self.prepare), to: BlockFunction.self)(players.wrapper, Self.prepare, done as AnyObject)
            orders()
        }
    }

    /// Solo la orden de sonar, con la cola cargando o ya cargada. No borra la posición que tenga guardada MediaPlayer.
    func sendPlay() {
        guard let player = players?.player else { return }
        let block: @convention(block) (AnyObject) -> Void = { server in
            guard let type: AnyClass = object_getClass(server), let play = class_getMethodImplementation(type, Self.play) else { return }
            unsafeBitCast(play, to: Function.self)(server, Self.play)
        }
        unsafeBitCast(player.method(for: Self.server), to: BlockFunction.self)(player, Self.server, block as AnyObject)
    }
}

// No existe en la compilación de publicación: solo lo usa `EngineProbe`, para saber si compensa.
#if !PRESTO_PUBLICA
extension LoadingOrders {
    /// Lo mismo, llevándola antes a `seconds`. `currentPlaybackTime` para el hilo principal hasta que el servicio contesta,
    /// y cargando no contesta: la orden es la misma, pero sin esperar la respuesta.
    package func prepareAndPlay(movingTo seconds: TimeInterval) async throws {
        try await prepare {
            self.sendPosition(seconds)
            self.sendPlay()
        }
    }

    /// Cambia la posición sin esperar a que el servicio conteste.
    package func sendPosition(_ seconds: TimeInterval) {
        let send = Selector(("onServerAsync:errorHandler:")), move = Selector(("setElapsedTime:completion:"))
        guard let player = players?.player, SystemFunction.has(player, send, "v@:@?@?") else { return }
        let block: @convention(block) (AnyObject) -> Void = { server in
            guard let type: AnyClass = object_getClass(server), let function = class_getMethodImplementation(type, move) else { return }
            let done: @convention(block) @Sendable () -> Void = {}
            unsafeBitCast(function, to: (@convention(c) (AnyObject, Selector, Double, AnyObject) -> Void).self)(server, move, seconds, done as AnyObject)
        }
        let failed: @convention(block) @Sendable (NSError?) -> Void = { _ in }
        unsafeBitCast(player.method(for: send), to: (@convention(c) (NSObject, Selector, AnyObject, AnyObject) -> Void).self)(player, send, block as AnyObject, failed as AnyObject)
    }
}
#endif
