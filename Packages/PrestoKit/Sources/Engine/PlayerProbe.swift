// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import Foundation
import MusicKit

/// Lo que dice el reproductor del sistema, leído aparte del motor: sirve para comprobar con la app real que lo que
/// enseña el motor es lo que de verdad suena. Solo lee.
public struct PlayerProbe: Sendable {
    public var isPlaying: Bool
    /// Título de la entrada actual: con él se sabe qué canción de la prueba es. No se guarda.
    public var title: String?
    public var index: Int?
    public var count: Int
    /// `nil` si el sistema todavía no la sabe: preguntársela pararía el hilo principal y falsearía la medida.
    public var position: TimeInterval?

    /// Pasa a la siguiente sin que el motor lo sepa, como el Centro de Control o una tecla multimedia.
    @MainActor
    public static func skipFromOutside() async throws {
        try await ApplicationMusicPlayer.shared.onMainThread { try await $0.skipToNextEntry() }
    }

    /// Pausa sin que el motor lo sepa, también si ya lo está.
    @MainActor
    public static func pauseFromOutside() { ApplicationMusicPlayer.shared.pause() }

    /// Crearlo arranca el servicio de audio: hay que llamarlo con el motor ya en marcha.
    @MainActor
    public static func read() -> PlayerProbe {
        let player = ApplicationMusicPlayer.shared
        let entry = player.queue.currentEntry, entries = player.queue.entries
        let isPlaying = player.state.playbackStatus == .playing
        // Como el motor: desde el hilo principal y sin preguntar.
        let time = SavedPosition().isKnown ? player.playbackTime : nil
        return PlayerProbe(
            isPlaying: isPlaying, title: entry?.title, index: entry.flatMap { current in entries.firstIndex { $0.id == current.id } },
            count: entries.count, position: time.map { $0.isFinite ? $0 : 0 }
        )
    }
}
#endif
