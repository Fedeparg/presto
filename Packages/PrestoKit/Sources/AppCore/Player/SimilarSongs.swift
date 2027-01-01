import Engine
import Foundation
import Metrics
import MusicAPI
import PrestoUI
import Store

/// De dónde salen las canciones de la reproducción automática.
///
/// Primero, del catálogo: las más escuchadas de los artistas que suenan y de los que Apple dice que se les parecen. Son tres
/// lecturas documentadas, que no cuentan como escuchar nada ni cambian la cuenta (`docs/API-SIN-DOCUMENTAR.md`). Si no se
/// puede, porque no hay red o las canciones no están en el catálogo, de la biblioteca, como la mezcla.
struct SimilarSongs: Sendable {
    let access: APIAccess
    let library: LibraryStore

    /// Cuántos artistas parecidos se mezclan.
    static let similarLimit = 9
    /// Lo que se espera a Apple antes de mirar en la biblioteca.
    static let patience = Duration.seconds(20)

    var sources: [Autoplay.Source] { [fromCatalog, fromLibrary] }

    // MARK: Catálogo

    func fromCatalog(_ request: Autoplay.Request) async -> [TrackRow] {
        do {
            return try await Self.within(Self.patience) { try await catalog(request) }
        } catch {
            Metrics.event("player.autoplay", "el catálogo no contesta")
            return []
        }
    }

    private func catalog(_ request: Autoplay.Request) async throws -> [TrackRow] {
        let ids = await catalogIDs(of: request.seeds)
        guard !ids.isEmpty else { return [] }
        let client = try await access.ready().client
        let songs = try await client.fetch(.catalogSongArtists(ids: ids)).data
        // Solo quien firma primero: los invitados pueden ser de otro palo.
        let signers = songs.compactMap { $0.artists?.data.first?.id }.uniqued()
        guard !signers.isEmpty else { return [] }
        let artists = try await client.fetch(.catalogArtistsSongs(ids: signers, similar: true)).data
        // De los parecidos a cada uno, por turnos.
        let similar = Self.interleaved(artists.map { ($0.views[ViewName.similarArtists]?.page.data ?? []).map(\.id).shuffled() }).uniqued().filter { !signers.contains($0) }.prefix(Self.similarLimit)
        let others = similar.isEmpty ? [] : try await client.fetch(.catalogArtistsSongs(ids: Array(similar))).data
        // Los parecidos delante: lo siguiente no es otra vez del mismo.
        return await arranged(others.shuffled() + artists)
    }

    @concurrent
    private func arranged(_ artists: [Artist]) async -> [TrackRow] {
        let less = (try? library.suggestedLessSongIDs()) ?? []
        return Self.interleaved(artists.map { artist in
            (artist.views[ViewName.topSongs]?.page.data ?? []).compactMap { DisplayMapper.track($0, showsArtwork: true, showsNumber: false) }
                .filter { $0.isPlayable && !$0.isVideo && !less.contains($0.id) }.shuffled()
        })
    }

    /// Las de la biblioteca se piden por su número de catálogo. Las que no lo tienen, como las subidas por el usuario, no
    /// sirven para preguntar.
    @concurrent
    private func catalogIDs(of tracks: [PlayableTrack]) async -> [String] {
        tracks.compactMap { track in
            switch LyricsSongID(trackIDs: PlayableMapper.rowIDs(of: track)) {
            case .catalog(let id): id
            case .library(let id): (try? library.song(id: id))?.catalogID
            case nil: nil
            }
        }
    }

    /// Una de cada lista, por turnos y siempre en el mismo orden: así las de un artista quedan lo más separadas posible.
    static func interleaved<Element>(_ lists: [[Element]]) -> [Element] {
        (0..<(lists.map(\.count).max() ?? 0)).flatMap { turn in lists.compactMap { $0.indices.contains(turn) ? $0[turn] : nil } }
    }

    private static func within<Value: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        try await withThrowingTaskGroup(of: Value.self) { group in
            group.addTask(operation: work)
            group.addTask {
                try await Task.sleep(for: limit)
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    // MARK: Biblioteca

    @concurrent
    func fromLibrary(_ request: Autoplay.Request) async -> [TrackRow] {
        do {
            return try Metrics.measureSync("library.autoplay") {
                let source = try library.mixSource(), queue = request.queue
                let heard = Set((queue.history + queue.previous + [queue.current].compactMap(\.self) + queue.upcoming).flatMap { PlayableMapper.rowIDs(of: $0.track) })
                func isIn(_ ids: Set<String>, _ song: LibraryMixSong) -> Bool { ids.contains(song.id) || song.catalogID.map(ids.contains) ?? false }
                let seed = request.seeds.lazy.compactMap { track in
                    let ids = Set(PlayableMapper.rowIDs(of: track))
                    return source.songs.first { isIn(ids, $0) }
                }.first
                var random = SystemRandomNumberGenerator()
                let mix = LibraryMix(source), past = LibraryMix.Past(used: Set(source.songs.lazy.filter { isIn(heard, $0) }.map(\.id)), tail: [seed?.id].compactMap(\.self))
                // Sin nada que se le parezca en la biblioteca, una mezcla cualquiera de ella.
                let batch = seed.map { mix.more(like: $0.id, after: past, using: &random) } ?? mix.start(after: past, length: LibraryMix.refill, using: &random)
                return try library.songs(ids: batch?.songs ?? []).map { LibraryMapper.track($0, showsArtwork: true, showsNumber: false) }
            }
        } catch {
            return []
        }
    }
}

private extension Array where Element: Hashable {
    /// Sin repetidas, en el orden en que salen.
    func uniqued() -> [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}
