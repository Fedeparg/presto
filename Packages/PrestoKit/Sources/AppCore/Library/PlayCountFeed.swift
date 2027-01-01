import Engine
import Foundation
import Metrics
import PrestoUI
import Store

/// Cuántas veces ha sonado cada canción de la biblioteca.
///
/// La API web no lo da; la biblioteca del Mac, sí. Leerla entera cuesta alrededor de un segundo de trabajo de fondo, así que
/// lo leído se guarda: al abrir la página las cuentas de la última vez ya están, y las nuevas llegan después.
@MainActor
final class PlayCountFeed {
    /// Entre lo de la cuenta: se borra al cerrar la sesión o cambiar de usuario.
    nonisolated static let cacheKey = RawRequest.personalCatalogPrefix + "plays"

    let marks = PlayCounts()
    /// La biblioteca del Mac. Lo pone la app: ninguna prueba lee la del usuario. `nil` si no se puede leer.
    var read: @Sendable () async -> [PlayedSong]? = { nil }

    private let cache: ResponseCache
    private let store: LibraryStore
    private let lifetime: Duration
    private var fresh: ContinuousClock.Instant?
    private var loading: Task<Void, Never>?
    /// Lo guardado se lee una vez.
    private var saved: Task<Void, Never>?

    init(cache: ResponseCache, store: LibraryStore, lifetime: Duration = .seconds(900)) {
        (self.cache, self.store, self.lifetime) = (cache, store, lifetime)
    }

    /// Se ve la tabla.
    func show() {
        if saved == nil {
            saved = Task { [marks, cache] in
                let counts = await Self.saved(in: cache)
                // Lo recién leído del Mac manda.
                if !Task.isCancelled, !marks.isKnown { marks.set(counts) }
            }
        }
        guard loading == nil, fresh.map({ $0 < .now }) ?? true else { return }
        loading = Task { [saved, cache, store, read, lifetime] in
            await saved?.value
            let ticket = cache.ticket()
            let counts = await Self.counts(read, in: store)
            guard !Task.isCancelled else { return }
            loading = nil
            fresh = .now + lifetime
            // Sin respuesta se queda lo que había.
            guard let counts else { return }
            marks.set(counts)
            if let body = try? JSONEncoder().encode(counts) { try? await cache.store(body, forKey: Self.cacheKey, ticket: ticket) }
        }
    }

    /// Lo que se sabe ya y, si cambia al preguntarlo, otra vez.
    func counts() -> AsyncStream<[String: Int]> {
        show()
        return AsyncStream { continuation in
            let task = Task { [weak self] in
                await self?.saved?.value
                if let marks = self?.marks, marks.isKnown { continuation.yield(marks.counts) }
                await self?.loading?.value
                if let marks = self?.marks { continuation.yield(marks.counts) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Otra cuenta.
    func reset() {
        loading?.cancel()
        saved?.cancel()
        (loading, saved, fresh) = (nil, nil, nil)
        marks.set([:])
    }

    // MARK: Trabajo

    @concurrent
    private static func saved(in cache: ResponseCache) async -> [String: Int] {
        (try? await cache.loadResponse(forKey: cacheKey)).flatMap { $0 }.flatMap { try? JSONDecoder().decode([String: Int].self, from: $0.body) } ?? [:]
    }

    @concurrent
    private static func counts(_ read: @Sendable () async -> [PlayedSong]?, in store: LibraryStore) async -> [String: Int]? {
        let interval = Metrics.begin("library.plays")
        guard let played = await read(), let songs = try? store.songs() else {
            interval.end("sin datos")
            return nil
        }
        let counts = match(played, with: songs)
        interval.end("\(counts.count) de \(songs.count) canciones; \(played.count) sonadas en el Mac")
        return counts
    }

    /// Por su identificador, el de la biblioteca o el de catálogo, y si no por su nombre, su artista y su álbum: la biblioteca
    /// del Mac no siempre da los mismos.
    nonisolated static func match(_ played: [PlayedSong], with songs: [LibrarySong]) -> [String: Int] {
        var byID: [String: Int] = [:], byName: [String: Int] = [:]
        for song in played {
            for id in song.ids { byID[id] = max(byID[id] ?? 0, song.plays) }
            let name = name(song.title, song.artist, song.album)
            byName[name] = max(byName[name] ?? 0, song.plays)
        }
        var counts: [String: Int] = [:]
        for song in songs {
            let known = byID[song.id] ?? song.catalogID.flatMap { byID[$0] } ?? byName[name(song.title, song.artist, song.album)]
            if let known, known > 0 { counts[song.id] = known }
        }
        return counts
    }

    private nonisolated static func name(_ title: String, _ artist: String, _ album: String?) -> String { "\(title)\n\(artist)\n\(album ?? "")" }
}
