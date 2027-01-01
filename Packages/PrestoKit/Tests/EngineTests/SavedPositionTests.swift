import Foundation
import ObjectiveC
import os
import Testing
@testable import Engine

/// Hace del reproductor de MediaPlayer que hay debajo del de MusicKit.
@objc(PrestoTestsPlayer)
private final class FakePlayer: NSObject {
    @objc var serverTimeSnapshot: NSObject?
}

/// Lo mismo, si un día la posición guardada fuera un número y no un objeto. Tomarlo por un objeto cierra la app.
@objc(PrestoTestsNumberPlayer)
private final class NumberPlayer: NSObject {
    @objc var serverTimeSnapshot: Int { 7 }
}

/// El de MusicKit, si estuviera escrito en Swift: la variable existe, pero Objective-C no sabe de qué tipo es.
@objc(PrestoTestsSwiftWrapper)
private final class SwiftWrapper: NSObject {
    nonisolated(unsafe) static let shared = SwiftWrapper()
    @objc static func applicationMusicPlayer() -> SwiftWrapper { shared }
    private let underlying = FakePlayer()
}

/// El de MusicKit, hecho sobre la marcha: es la única manera de darle a una variable el tipo que haga falta.
@MainActor
private enum Wrapper {
    private static var made: [String: NSObject] = [:]

    /// - Parameter shared: lo que dice devolver `applicationMusicPlayer`.
    static func make(_ name: String, variable: String = "@\"MPMusicPlayerController\"", shared: String = "@@:", player: NSObject? = nil) -> String {
        guard made[name] == nil else { return name }
        let type: AnyClass = objc_allocateClassPair(NSObject.self, name, 0)!
        class_addIvar(type, "underlying", MemoryLayout<Int>.size, 3, variable)
        objc_registerClassPair(type)
        let wrapper = (type as! NSObject.Type).init()
        if let player, let place = class_getInstanceVariable(type, "underlying") {
            // Nadie más lo guarda: `object_setIvar` no lo retiene.
            _ = Unmanaged.passRetained(player)
            object_setIvar(wrapper, place, player)
        }
        made[name] = wrapper
        let get: @convention(block) (AnyObject) -> AnyObject = { _ in wrapper }
        class_addMethod(object_getClass(type), NSSelectorFromString("applicationMusicPlayer"), imp_implementationWithBlock(get), shared)
        return name
    }
}

@MainActor
@Suite("Saber si el sistema tiene la posición")
struct SavedPositionTests {
    @Test("Se sabe cuando está guardada, y no cuando una orden la ha borrado")
    func followsThePlayer() {
        let player = FakePlayer()
        let position = SavedPosition(className: Wrapper.make("PrestoTestsWrapper", player: player), variable: "underlying")
        #expect(position.isAvailable && !position.isKnown)
        player.serverTimeSnapshot = NSObject()
        #expect(position.isKnown)
        player.serverTimeSnapshot = nil
        #expect(!position.isKnown)
    }

    @Test("Si Apple quita lo que hace falta, se lee siempre", arguments: [("NoExiste", "underlying"), ("PrestoTestsSwiftWrapper", "noExiste"), ("NSObject", "isa")])
    func survivesWithoutTheProperty(className: String, variable: String) {
        _ = SwiftWrapper.shared
        let position = SavedPosition(className: className, variable: variable)
        #expect(!position.isAvailable && position.isKnown)
    }

    /// Sin mirar el tipo, cada uno de estos cerraba la app al crear el motor o al leer la posición.
    @Test("Si Apple cambia de tipo lo que hace falta, se lee siempre")
    func survivesOtherTypes() {
        _ = SwiftWrapper.shared
        let names = [
            "PrestoTestsSwiftWrapper",
            Wrapper.make("PrestoTestsPointerWrapper", variable: "^v", player: FakePlayer()),
            Wrapper.make("PrestoTestsNumberWrapper", variable: "q"),
            Wrapper.make("PrestoTestsEmptyWrapper"),
            Wrapper.make("PrestoTestsOtherSharedWrapper", shared: "q@:", player: FakePlayer()),
            Wrapper.make("PrestoTestsNumberPlayerWrapper", player: NumberPlayer()),
        ]
        for name in names {
            let position = SavedPosition(className: name, variable: "underlying")
            #expect(!position.isAvailable && position.isKnown, "\(name)")
        }
    }
}

/// Hace del de MediaPlayer y de su servicio: apunta lo que le llega, por orden.
@objc(PrestoTestsLoadingPlayer)
private final class LoadingPlayer: NSObject {
    @objc(PrestoTestsServer) final class Server: NSObject {
        weak var owner: LoadingPlayer?
        @objc func play() { owner?.log.append("sonar") }
    }
    var log: [String] = []
    var done: ((NSError?) -> Void)?
    var proxy: AnyObject?
    @objc(onServerAsync:errorHandler:) func onServerAsync(_ block: @convention(block) (AnyObject) -> Void, failed: @convention(block) (NSError?) -> Void) { onServer(block) }
    @objc(onServer:) func onServer(_ block: @convention(block) (AnyObject) -> Void) {
        if let proxy { return block(proxy) }
        let server = Server()
        server.owner = self
        block(server)
    }
}

@objc private protocol PrestoTestsRemote {
    func play()
    @objc(setElapsedTime:completion:) func setElapsedTime(_ seconds: Double, completion: @escaping @Sendable () -> Void)
}

private final class RemoteService: NSObject, NSXPCListenerDelegate, PrestoTestsRemote, @unchecked Sendable {
    private let entries = OSAllocatedUnfairLock(initialState: [String]())
    var log: [String] { entries.withLock { $0 } }
    func play() { entries.withLock { $0.append("sonar") } }
    func setElapsedTime(_ seconds: Double, completion: @escaping @Sendable () -> Void) {
        entries.withLock { $0.append("mover \(Int(seconds))") }
        completion()
    }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: PrestoTestsRemote.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }
}

@objc private protocol PrestoTestsActions { func play() }
@objc(PrestoTestsServerProtocol) private protocol ServerProtocol: PrestoTestsActions { func other() }
@objc(PrestoTestsReplyProtocol) private protocol ReplyProtocol { @objc(play) func play() -> Int }

@MainActor
@Suite("Dejar dada la orden de sonar")
struct LoadingOrdersTests {
    private func make(_ name: String, _ player: LoadingPlayer, prepare types: String = "v@:@?", protocolName: String = "PrestoTestsServerProtocol") -> LoadingOrders {
        // Sin usarlos, el compilador no los registra.
        _ = (ServerProtocol.self, ReplyProtocol.self)
        let type: AnyClass = NSClassFromString(Wrapper.make(name, player: player))!
        let prepare: @convention(block) (AnyObject, @escaping @convention(block) (NSError?) -> Void) -> Void = { _, done in
            player.log.append("preparar")
            player.done = done
        }
        class_addMethod(type, NSSelectorFromString("prepareToPlayWithCompletionHandler:"), imp_implementationWithBlock(prepare), types)
        return LoadingOrders(className: name, variable: "underlying", protocolName: protocolName)
    }

    @Test("La cola va antes que la orden de sonar, las dos en el acto, y vuelve cuando ha cargado")
    func prepareThenPlay() async throws {
        let player = LoadingPlayer(), orders = make("PrestoTestsLoading", player)
        #expect(orders.isAvailable)
        var hasReturned = false
        let task = Task {
            try await orders.prepareAndPlay()
            hasReturned = true
        }
        while player.log.isEmpty { await Task.yield() }
        #expect(player.log == ["preparar", "sonar"] && !hasReturned)
        player.done?(nil)
        // Un segundo aviso no cierra la app.
        player.done?(nil)
        try await task.value
        orders.sendPlay()
        #expect(hasReturned && player.log == ["preparar", "sonar", "sonar"])
    }

    /// Lo que da MediaPlayer no es un objeto normal: las órdenes que recibe salen por la conexión.
    @Test("Las órdenes llegan también por una conexión con otro proceso")
    func ordersCrossAConnection() async {
        let listener = NSXPCListener.anonymous(), service = RemoteService()
        listener.delegate = service
        listener.resume()
        let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        connection.remoteObjectInterface = NSXPCInterface(with: PrestoTestsRemote.self)
        connection.resume()
        defer { connection.invalidate() }
        let player = LoadingPlayer(), orders = make("PrestoTestsRemotePlayer", player)
        player.proxy = connection.remoteObjectProxy as AnyObject
        orders.sendPlay()
        orders.sendPosition(60)
        orders.sendPlay()
        for _ in 0..<500 where service.log.count < 3 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(service.log == ["sonar", "mover 60", "sonar"])
    }

    @Test("El error de preparar llega como lo da el sistema")
    func errorsComeThrough() async {
        let player = LoadingPlayer(), orders = make("PrestoTestsFailing", player)
        let task = Task { try await orders.prepareAndPlay() }
        while player.log.isEmpty { await Task.yield() }
        player.done?(NSError(domain: PlayerError.playerDomain, code: 2))
        let result = await task.result
        #expect(throws: NSError(domain: PlayerError.playerDomain, code: 2)) { try result.get() }
    }

    @Test("Si Apple quita o cambia algo, no se usa")
    func survivesOtherTypes() {
        #expect(!make("PrestoTestsOtherPrepare", LoadingPlayer(), prepare: "v@:q").isAvailable)
        #expect(!make("PrestoTestsReplyPlay", LoadingPlayer(), protocolName: "PrestoTestsReplyProtocol").isAvailable)
        #expect(!make("PrestoTestsNoProtocol", LoadingPlayer(), protocolName: "NoExiste").isAvailable)
        #expect(!LoadingOrders(className: "NoExiste").isAvailable)
    }
}

/// Un reproductor con volumen, que apunta lo que se le pide.
@objc(PrestoTestsVolumePlayer)
private final class VolumePlayer: NSObject {
    nonisolated(unsafe) static let shared = VolumePlayer()
    @objc static func applicationQueuePlayer() -> VolumePlayer { shared }
    var volume: Float?
    @objc func setRelativeVolume(_ volume: Float) { self.volume = volume }
}

/// El volumen pasa a ser otra cosa.
@objc(PrestoTestsOtherVolumePlayer)
private final class OtherVolumePlayer: NSObject {
    nonisolated(unsafe) static let shared = OtherVolumePlayer()
    @objc static func applicationQueuePlayer() -> OtherVolumePlayer { shared }
    @objc func setRelativeVolume(_ volume: NSRange) {}
}

/// Dar el reproductor pasa a ser otra cosa.
@objc(PrestoTestsNumberVolumePlayer)
private final class NumberVolumePlayer: NSObject {
    @objc static func applicationQueuePlayer() -> Int { 7 }
    @objc static func applicationMusicPlayer() -> Int { 7 }
    @objc func setRelativeVolume(_ volume: Float) {}
    @objc(setApplicationMusicPlayerTransitionType:withDuration:)
    func setTransition(_ type: Int, duration: Double) {}
}

@MainActor
@Suite("Las otras funciones internas del reproductor")
struct InternalFunctionTests {
    @Test("El volumen llega al reproductor, entre 0 y 1")
    func volumeReachesThePlayer() {
        _ = VolumePlayer.shared
        let control = RelativeVolumeControl(className: "PrestoTestsVolumePlayer")
        control.set(0.25)
        #expect(control.isAvailable && VolumePlayer.shared.volume == 0.25)
        control.set(3)
        #expect(VolumePlayer.shared.volume == 1)
    }

    @Test("Si Apple cambia los tipos, no hay volumen ni fundido, y no se cierra")
    func survivesOtherTypes() {
        _ = (OtherVolumePlayer.shared, NumberVolumePlayer.self.description())
        for name in ["PrestoTestsOtherVolumePlayer", "PrestoTestsNumberVolumePlayer"] {
            let control = RelativeVolumeControl(className: name)
            #expect(!control.isAvailable, "\(name)")
            control.set(0.5)
        }
        let crossfade = CrossfadeControl(className: "PrestoTestsNumberVolumePlayer")
        #expect(!crossfade.isAvailable && !crossfade.set(6))
    }

    /// Solo mira las clases: no crea ningún reproductor, que arrancaría el servicio de audio.
    @Test("En este macOS todo sigue siendo como se espera")
    func theRealOnesMatch() throws {
        dlopen("/System/Library/Frameworks/MusicKit.framework/MusicKit", RTLD_NOW)
        dlopen("/System/Library/Frameworks/MediaPlayer.framework/MediaPlayer", RTLD_NOW)
        let wrapper: AnyClass = try #require(NSClassFromString(CrossfadeControl.playerClassName))
        let player: AnyClass = try #require(NSClassFromString("MPMusicPlayerApplicationController"))
        let base: AnyClass = try #require(NSClassFromString("MPMusicPlayerController"))
        #expect(SystemFunction.has(class_getClassMethod(wrapper, NSSelectorFromString("applicationMusicPlayer")), "@@:"))
        #expect(SystemFunction.has(class_getClassMethod(base, NSSelectorFromString("applicationQueuePlayer")), "@@:"))
        #expect(SystemFunction.has(class_getInstanceMethod(player, NSSelectorFromString("serverTimeSnapshot")), "@@:"))
        #expect(SystemFunction.has(class_getInstanceMethod(player, NSSelectorFromString("setRelativeVolume:")), "v@:f"))
        #expect(SystemFunction.has(class_getInstanceMethod(wrapper, NSSelectorFromString("prepareToPlayWithCompletionHandler:")), "v@:@?"))
        #expect(SystemFunction.has(class_getInstanceMethod(player, NSSelectorFromString("onServer:")), "v@:@?"))
        #expect(LoadingOrders.canPlay("MPMusicPlayerControllerServer"))
        let variable = try #require(class_getInstanceVariable(wrapper, "_underlyingPlayerController"))
        #expect(String(cString: try #require(ivar_getTypeEncoding(variable))) == "@\"MPMusicPlayerController\"")
        #expect(CrossfadeControl.isAvailable())
    }
}
