import Foundation
import Testing
@testable import Engine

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
        #expect(await withTaskExecutorPreference(MainThreadExecutor.shared) { await Self.order() } == [true, true])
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

    /// El compilador ya impide sacar el reproductor del hilo principal, pero solo mientras se importe MusicKit sin
    /// `@preconcurrency`, y no ve a quien vaya a por `ApplicationMusicPlayer.shared` desde otro sitio.
    @Test("Nadie se salta la comprobación del compilador")
    func theCompilerCheckStaysOn() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources").standardizedFileURL
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        // `EngineProbe` es una herramienta de desarrollo que no va en la app.
        let users = try files.filter { try !$0.path.contains("/EngineProbe/") && String(contentsOf: $0, encoding: .utf8).contains("ApplicationMusicPlayer.shared") }
        #expect(Set(users.map(\.lastPathComponent)) == ["PlayerBackend.swift", "PlayerProbe.swift", "SavedPosition.swift"])
        for file in users {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("@preconcurrency import MusicKit") && !text.contains("nonisolated(unsafe)") && !text.contains("Task.detached"), "\(file.lastPathComponent)")
        }
    }
}
