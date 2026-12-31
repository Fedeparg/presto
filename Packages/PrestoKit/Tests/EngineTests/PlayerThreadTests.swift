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
    private nonisolated static func order() async -> [Bool] {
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

/// Hace de reproductor de MusicKit y del de MediaPlayer que hay debajo.
@objc(PrestoTestsSavedPositionPlayer)
private final class FakePlayer: NSObject {
    @objc var serverTimeSnapshot: NSObject?
}

@objc(PrestoTestsSavedPositionWrapper)
private final class FakeWrapper: NSObject {
    nonisolated(unsafe) static let shared = FakeWrapper()
    @objc static func applicationMusicPlayer() -> FakeWrapper { shared }
    @objc let underlying = FakePlayer()
}

@MainActor
@Suite("Saber si el sistema tiene la posición")
struct SavedPositionTests {
    @Test("Se sabe cuando está guardada, y no cuando una orden la ha borrado")
    func followsThePlayer() {
        _ = FakeWrapper.shared
        let position = SavedPosition(className: "PrestoTestsSavedPositionWrapper", variable: "underlying")
        #expect(position.isAvailable && !position.isKnown)
        FakeWrapper.shared.underlying.serverTimeSnapshot = NSObject()
        #expect(position.isKnown)
        FakeWrapper.shared.underlying.serverTimeSnapshot = nil
        #expect(!position.isKnown)
    }

    @Test("Si Apple quita lo que hace falta, se lee siempre", arguments: [("NoExiste", "underlying"), ("PrestoTestsSavedPositionWrapper", "noExiste"), ("NSObject", "isa")])
    func survivesWithoutTheProperty(className: String, variable: String) {
        _ = FakeWrapper.shared
        let position = SavedPosition(className: className, variable: variable)
        #expect(!position.isAvailable && position.isKnown)
    }
}
