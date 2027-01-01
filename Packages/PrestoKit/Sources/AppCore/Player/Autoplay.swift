import Engine
import Foundation
import Metrics
import PrestoUI
import Store

extension StateKey where Value == Bool {
    /// Seguir con música parecida al acabarse la cola. Se recuerda entre arranques.
    static let playerAutoplay = StateKey("player.autoplay", default: false)
}

/// Las canciones parecidas que se van añadiendo al final de la cola para que no se acabe. Siempre canciones sueltas: en una
/// emisora no se puede ir adelante ni atrás.
///
/// Están puestas desde que se enciende, así que al acabar lo del usuario no se espera por ellas. De una vez llegan para un
/// buen rato: lo que sobra se guarda, y se va añadiendo según suenan.
@MainActor
final class Autoplay {
    struct Request: Sendable {
        /// A cuáles se tienen que parecer, la más cercana al final de la cola primero.
        var seeds: [PlayableTrack]
        /// La cola entera, con lo que ha sonado.
        var queue: PlaybackQueue
    }

    /// Da canciones parecidas, en el orden en que tienen que sonar. Vacío si no las hay o no se han podido conseguir.
    typealias Source = @Sendable (Request) async -> [TrackRow]

    /// Cuántas hay siempre por delante, como en Música. Son más que las que se le dan al sistema (`QueueWindow`), así que
    /// añadir otra no le cambia nada a lo que está sonando.
    static let count = 10
    /// De cuántos artistas distintos, los últimos de la cola, se parte.
    nonisolated static let seedLimit = 3

    /// De dónde salen: si con una no hay bastantes, se pasa a la siguiente.
    private let sources: [Source]
    private var task: Task<Void, Never>?
    /// Lo que ha llegado y aún no se ha puesto en la cola.
    private var spare: [TrackRow] = []
    /// La última canción del usuario cuando se pidió: si es otra, lo que sobra ya no se parece a lo que suena.
    private var basis: QueueItem.ID?
    /// Las que ya se han puesto, por su identificador: no vuelven, aunque el usuario las quite.
    private var offered: [String: TrackRow] = [:]
    /// Con qué canción sonando no ha habido ninguna: no se insiste hasta la siguiente.
    private var failed: QueueItem.ID?

    init(sources: [Source]) { self.sources = sources }

    /// Busca más canciones para esta cola y se las da a `deliver`, que dice si las ha puesto.
    /// - Parameter insisting: aunque con esta misma canción ya no hubiera ninguna.
    func more(for queue: PlaybackQueue, insisting: Bool = false, deliver: @escaping @MainActor ([TrackRow]) -> Bool) {
        let missing = Self.count - queue.autoplayCount
        guard missing > 0, task == nil, insisting || failed == nil || failed != queue.current?.id else { return }
        let own = Self.lastOwn(in: queue), isNew = own != basis
        if isNew { (spare, basis) = ([], own) }
        // Gastado lo primero que llegó, lo siguiente se parece ya a lo último que se ha añadido.
        let request = Request(seeds: Self.seeds(in: queue, ownOnly: isNew), queue: queue)
        task = Task { [weak self, sources, spare, offered] in
            var rows = await Self.fresh(spare, for: queue, offered: offered)
            for source in sources where rows.count < missing && !Task.isCancelled {
                rows = await Self.fresh(rows + source(request), for: queue, offered: offered)
            }
            guard !Task.isCancelled, let self else { return }
            task = nil
            let batch = Array(rows.prefix(missing))
            failed = batch.isEmpty ? queue.current?.id : nil
            guard !batch.isEmpty else { return Metrics.event("player.autoplay", "sin canciones") }
            // Antes de darlas: al ponerlas puede que ya toque pedir más.
            self.spare = Array(rows.dropFirst(batch.count))
            for row in batch { self.offered[Self.id(of: row)] = row }
            if !deliver(batch) { giveBack(batch.map(Self.id)) }
            Metrics.event("player.autoplay", "\(batch.count) canciones")
        }
    }

    /// Se han quitado de la cola sin que el usuario las haya rechazado: son las primeras que vuelven.
    func giveBack(_ ids: [String]) { spare.insert(contentsOf: ids.compactMap { offered.removeValue(forKey: $0) }, at: 0) }

    /// Lo que se está pidiendo ya no hace falta.
    func cancel() {
        task?.cancel()
        task = nil
    }

    /// La cola es otra.
    func forget() {
        cancel()
        (spare, basis, offered, failed) = ([], nil, [:], nil)
    }

    // MARK: Elegir

    private static func id(of row: TrackRow) -> String { MusicID.catalogNumber(row.id) ?? row.id }

    private static func lastOwn(in queue: PlaybackQueue) -> QueueItem.ID? {
        func own(_ items: some BidirectionalCollection<QueueItem>) -> QueueItem.ID? { items.last { !queue.isAutoplay($0.id) }?.id }
        return own(queue.upcoming) ?? own([queue.current].compactMap(\.self)) ?? own(queue.previous)
    }

    /// Las últimas de la cola, de artistas distintos.
    nonisolated static func seeds(in queue: PlaybackQueue, ownOnly: Bool) -> [PlayableTrack] {
        var seeds: [PlayableTrack] = [], artists: Set<String> = []
        let items = [queue.upcoming.reversed()[...], [queue.current].compactMap(\.self).reversed()[...], queue.previous.reversed()[...]].lazy.joined()
        for item in items.lazy.filter({ !ownOnly || !queue.isAutoplay($0.id) }).prefix(30) where item.track.kind == .song || item.track.kind == .librarySong {
            if artists.insert(item.track.artist).inserted { seeds.append(item.track) }
            if seeds.count == seedLimit { break }
        }
        return seeds
    }

    /// Las que se pueden poner: ni están en la cola, ni acaban de sonar, ni se han puesto ya. Fuera del hilo principal, que
    /// una cola puede tener miles.
    @concurrent
    private nonisolated static func fresh(_ rows: [TrackRow], for queue: PlaybackQueue, offered: [String: TrackRow]) async -> [TrackRow] {
        guard !rows.isEmpty else { return [] }
        let tracks = (queue.history + queue.previous + [queue.current].compactMap(\.self) + queue.upcoming).map(\.track)
        var ids = Set(offered.keys).union(tracks.lazy.flatMap(PlayableMapper.rowIDs))
        var songs = Set(offered.values.map { recording($0.title, $0.artist) }).union(tracks.map { recording($0.title, $0.artist) })
        return rows.filter { row in
            guard row.isPlayable, !row.isVideo, ids.insert(MusicID.catalogNumber(row.id) ?? row.id).inserted else { return false }
            return songs.insert(recording(row.title, row.artist)).inserted
        }
    }

    /// La canción, sea de la edición que sea: la del disco y la remasterizada son la misma.
    nonisolated static func recording(_ title: String, _ artist: String) -> String {
        let song = LibraryMixSong(id: "", title: title, artist: LibraryMapper.names(in: artist).first ?? artist)
        return "\(song.recordingKey) \(song.artistKey)"
    }
}
