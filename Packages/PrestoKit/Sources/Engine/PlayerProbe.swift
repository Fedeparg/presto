// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import Foundation
@preconcurrency import MusicKit

/// Lo que dice el reproductor del sistema, leído aparte del motor: sirve para comprobar con la app real que lo que
/// enseña el motor es lo que de verdad suena. Solo lee.
public struct PlayerProbe: Sendable {
    public var isPlaying: Bool
    /// Título de la entrada actual: con él se sabe qué canción de la prueba es. No se guarda.
    public var title: String?
    public var index: Int?
    public var count: Int
    public var position: TimeInterval

    /// Pasa a la siguiente sin que el motor lo sepa, como el Centro de Control o una tecla multimedia.
    @MainActor
    public static func skipFromOutside() async throws {
        nonisolated(unsafe) let player = ApplicationMusicPlayer.shared
        try await player.skipToNextEntry()
    }

    /// Crearlo arranca el servicio de audio: hay que llamarlo con el motor ya en marcha.
    @MainActor
    public static func read() async -> PlayerProbe {
        // El mismo objeto y del mismo modo que `MusicKitBackend`: la posición, fuera del hilo principal.
        nonisolated(unsafe) let player = ApplicationMusicPlayer.shared
        let entry = player.queue.currentEntry, entries = player.queue.entries
        let isPlaying = player.state.playbackStatus == .playing
        let time = await Task.detached(priority: .userInitiated) { player.playbackTime }.value
        return PlayerProbe(
            isPlaying: isPlaying, title: entry?.title, index: entry.flatMap { current in entries.firstIndex { $0.id == current.id } },
            count: entries.count, position: time.isFinite ? time : 0
        )
    }
}
#endif
