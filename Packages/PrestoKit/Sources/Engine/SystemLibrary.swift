import Foundation
import Metrics
import MusicKit

/// Carga la biblioteca del sistema antes de que haga falta, fuera del hilo principal.
///
/// Si no, la carga MusicKit al mirar qué canciones hay en la cola del sistema, en el hilo que se lo pida. En `MusicKitBackend` es
/// siempre el principal, que se quedaba parado medio segundo al poco de empezar a sonar (medido). Esta petición no encuentra
/// nada, pero la carga igual, en su propio hilo. Es la biblioteca: no toca el reproductor.
enum SystemLibrary {
    /// Solo la primera vez hace algo, y vuelve en el acto.
    static func load() { _ = loading }

    private static let loading = Task.detached(priority: .utility) {
        guard MusicSession().access == .authorized else { return }
        let start = ContinuousClock.now
        var request = MusicLibraryRequest<Song>()
        request.filter(matching: \.id, equalTo: "0")
        request.limit = 1
        _ = try? await request.response()
        Metrics.event("player.systemLibrary", "\(Int((ContinuousClock.now - start).seconds * 1000)) ms")
    }
}

/// Una canción de la biblioteca del Mac que ha sonado alguna vez.
public struct PlayedSong: Sendable, Equatable {
    /// Todos con los que se la conoce: el de la biblioteca y el de catálogo.
    public let ids: [String]
    public let title: String
    public let artist: String
    public let album: String?
    public let plays: Int

    public init(ids: [String], title: String, artist: String, album: String?, plays: Int) {
        (self.ids, self.title, self.artist, self.album, self.plays) = (ids, title, artist, album, plays)
    }

    /// Las de todo el Mac. Con el permiso de siempre; sin él, `nil`.
    @concurrent
    public static func inSystemLibrary() async -> [PlayedSong]? {
        guard MusicSession().access == .authorized, var songs = try? await MusicLibraryRequest<Song>().response().items else { return nil }
        var played: [PlayedSong] = []
        while true {
            played += songs.lazy.compactMap(PlayedSong.init)
            guard !Task.isCancelled else { return nil }
            guard songs.hasNextBatch, let next = try? await songs.nextBatch() else { return played }
            songs = next
        }
    }

    private init?(_ song: Song) {
        guard let plays = song.playCount, plays > 0 else { return nil }
        // Los de reproducir solo se pueden leer codificándolos.
        let parameters = song.playParameters.flatMap { try? JSONEncoder().encode($0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let others = ["id", "catalogId", "musicKit_libraryID"].compactMap { parameters?[$0] as? String }
        self.init(ids: [song.id.rawValue] + others.filter { $0 != song.id.rawValue }, title: song.title, artist: song.artistName, album: song.albumTitle, plays: plays)
    }
}
