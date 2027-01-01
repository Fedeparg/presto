import Foundation
import Synchronization
import Testing
@testable import Engine
@testable import EngineTestSupport

/// Leer la posición o dar una orden al reproductor fuera del hilo principal cerró la app: ver `MusicKitBackend.player`.
/// El fallo solo ocurre con el reproductor de verdad; aquí se protege lo que lo evita.
@MainActor
@Suite("El reproductor, solo en el hilo principal")
struct PlayerThreadTests {
    /// Como las de MusicKit: asíncrona y sin actor. Dice en qué hilo está antes y después de esperar.
    @concurrent
    fileprivate nonisolated static func order() async -> [Bool] {
        let before = isMain()
        try? await Task.sleep(for: .milliseconds(1))
        return [before, isMain()]
    }

    private nonisolated static func isMain() -> Bool { pthread_main_np() == 1 }

    @Test("Una función asíncrona sin actor se queda en el hilo principal con el ejecutor, y sin él no")
    func asyncOrdersStayOnTheMainThread() async {
        #expect(await Self.order() == [false, false])
        #expect(await withTaskExecutorPreference(MainThreadExecutor()) { await Self.order() } == [true, true])
    }

    /// Hace de `ApplicationMusicPlayer`: no se puede mandar a otro hilo, y sus funciones asíncronas no son de ningún actor.
    private final class FakePlayer {
        nonisolated(unsafe) var threads: [Bool] = []
        @concurrent nonisolated func play() async { threads += await PlayerThreadTests.order() }
    }

    @Test("Las órdenes al reproductor pasan por el ejecutor")
    func playerOrdersStayOnTheMainThread() async throws {
        let player = FakePlayer()
        try await MainThreadExecutor.run(player) { await $0.play() }
        #expect(player.threads == [true, true])
    }

    /// Lo que tarda cada vuelta del hilo principal con el Mac ocupado.
    private static func stall(turns: Int) {
        guard turns > 0 else { return }
        DispatchQueue.main.async {
            usleep(150_000)
            stall(turns: turns - 1)
        }
    }

    /// Da las órdenes como `MusicKitBackend`, con un reproductor cuyas funciones son como las de MusicKit.
    private final class Target {
        nonisolated(unsafe) var sent: [String] = []
        @concurrent nonisolated func order(_ name: String) async {
            sent.append(name + (pthread_main_np() == 1 ? "" : " en otro hilo"))
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("La orden sale antes de que el hilo principal haga otra cosa, aunque cada vuelta suya tarde 150 ms")
    func ordersLeaveAtOnce() async throws {
        let target = Target(), backend = FakeBackend()
        backend.onOrder = { name in try? await MainThreadExecutor.run(target) { await $0.order(name) } }
        let engine = PlayerEngine(backend: backend)
        func track(_ id: Character) -> PlayableTrack {
            PlayableTrack(id: String(id), kind: .song, playParams: .init(id: String(id), kind: "song"), title: String(id), artist: "x", duration: 200)
        }
        let list = "ABCDE".map(track)
        func leaves(_ name: String, _ action: () -> Void) {
            target.sent = []
            let start = ContinuousClock.now
            Self.stall(turns: 2)
            action()
            #expect(target.sent == [name], "\(name): \(target.sent)")
            // Ni una vuelta: cada una son 150 ms.
            #expect(ContinuousClock.now - start < .milliseconds(100), "\(name)")
        }
        func settle() async { for _ in 0..<400 where engine.hasPendingOrder { try? await Task.sleep(for: .milliseconds(10)) } ; try? await Task.sleep(for: .milliseconds(450)) }
        leaves("preparar") { engine.play(list, startingAt: 1) }
        await settle()
        leaves("siguiente") { engine.skipToNext() }
        await settle()
        leaves("anterior") { engine.skipToPrevious() }
        await settle()
    }

    /// El permiso de Apple Music lo sabe otro proceso, que puede no contestar nunca.
    @Test("Por qué no suena se pregunta sin parar el hilo principal, aunque el sistema no conteste")
    func thePermissionIsAskedElsewhere() async {
        let reply = DispatchSemaphore(value: 0), onMain = Mutex<[Bool]>([])
        let problem = Task {
            await MusicKitBackend.accountProblem {
                onMain.withLock { $0.append(Self.isMain()) }
                // En el hilo principal no espera: la prueba tiene que fallar, no quedarse colgada.
                if !Self.isMain() { reply.wait() }
                return .denied
            }
        }
        while onMain.withLock(\.isEmpty) { await Task.yield() }
        #expect(onMain.withLock { $0 } == [false])
        reply.signal()
        #expect(await problem.value == .notAuthorized)
    }

    /// El compilador ya impide sacar el reproductor del hilo principal, pero solo mientras se importe MusicKit sin
    /// `@preconcurrency`, y no ve a quien vaya a por `ApplicationMusicPlayer.shared` desde otro sitio.
    @Test("Nadie se salta la comprobación del compilador")
    func theCompilerCheckStaysOn() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources").standardizedFileURL
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        // `EngineProbe` es una herramienta de desarrollo que no va en la app.
        let users = try files.filter { try !$0.path.contains("/EngineProbe/") && String(contentsOf: $0, encoding: .utf8).contains("ApplicationMusicPlayer.shared") }
        #expect(Set(users.map(\.lastPathComponent)) == ["PlayerBackend.swift", "PlayerProbe.swift", "SavedPosition.swift", "LoadingOrders.swift"])
        for file in users {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("@preconcurrency import MusicKit") && !text.contains("nonisolated(unsafe)") && !text.contains("Task.detached"), "\(file.lastPathComponent)")
        }
    }

    /// Sin esto la carga MusicKit en el hilo principal, y lo para medio segundo. Con la biblioteca de verdad está medido en
    /// `docs/fases/fase-10-paron.md`; aquí se mira que se siga pidiendo al poner una cola, y que no toque el reproductor.
    @Test("La biblioteca del sistema se carga al poner la primera cola, sin tocar el reproductor")
    func theSystemLibraryIsLoadedAhead() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/Engine").standardizedFileURL
        let backend = try String(contentsOf: sources.appending(path: "PlayerBackend.swift"), encoding: .utf8)
        let queue = try #require(backend.components(separatedBy: "func sendQueue(_ tracks: [PlayableTrack], startingAt index: Int) throws {").last)
        #expect(queue.components(separatedBy: "\n    }\n")[0].contains("SystemLibrary.load()"))
        let library = try String(contentsOf: sources.appending(path: "SystemLibrary.swift"), encoding: .utf8)
        #expect(library.contains("Task.detached") && !library.contains("MusicPlayer"))
    }

    /// Un cierre escrito en código del actor principal es suyo, y Swift 6 comprueba el hilo al entrar: si el aviso llega por
    /// otro, la app se cierra. Con `@Sendable` no es de nadie. El compilador no avisa, porque Combine no declara nada.
    @Test("Las suscripciones a avisos del sistema aguantan que lleguen por otro hilo")
    func noticesMayComeFromAnyThread() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources").standardizedFileURL
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        let sinks = try files.flatMap { try String(contentsOf: $0, encoding: .utf8).split(separator: "\n") }.filter { $0.contains(".sink") }
        #expect(sinks.count { $0.contains("objectWillChange") } == 2)
        for sink in sinks { #expect(sink.contains(".sink { @Sendable") || sink.contains(".receive(on: DispatchQueue.main).sink"), "\(sink)") }
    }

    /// `MusicKitBackend` no se puede crear en una prueba, porque arranca el servicio de audio: se mira que use lo probado.
    /// Lo que rodea a cada orden está en `PositionedPlayer`, que sí se prueba (`FakeService`).
    @Test("La posición del sistema solo se lee por PositionReader, y las órdenes solo se dan por PositionedPlayer")
    func theBackendNeverAsks() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/Engine").standardizedFileURL
        func lines(_ file: String) throws -> [String] {
            try String(contentsOf: sources.appending(path: file), encoding: .utf8).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.hasPrefix("//") }
        }
        let backend = try lines("PlayerBackend.swift"), engine = try lines("PlayerEngine.swift")
        let position = backend.filter { $0.contains("player.playbackTime") }
        #expect(position.count == 2 && position[1] == "func sendPosition(_ seconds: TimeInterval) { player.playbackTime = seconds }")
        #expect(position[0].contains("PositionReader(isSaved: { saved.isKnown }, isPlaying: { [player] in player.state.playbackStatus == .playing }, read: { [player] in player.playbackTime }, mark: { saved.value })"))
        #expect(!engine.contains { $0.contains("backend.send") || $0.contains("position.") && $0.contains("backend") })
        // Una propia taparía la de `PositionedPlayer`.
        let own = try #require(backend.firstIndex { $0.hasPrefix("final class MusicKitBackend") })
        for order in ["setQueue", "prepare", "prepareAndPlay", "playLoaded", "play", "pause", "stop", "skipToNext", "skipToPrevious", "select", "seek", "sampleTime", "waitForService"] {
            #expect(!backend[own...].contains { $0.hasPrefix("func \(order)(") }, "\(order)")
        }
    }
}
