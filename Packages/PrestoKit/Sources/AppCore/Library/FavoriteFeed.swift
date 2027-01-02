import Foundation
import Metrics
import MusicAPI
import PrestoUI
import Store

/// Qué canciones, álbumes, playlists y artistas de los que se ven son favoritos.
///
/// La sincronización no lo trae, así que se pregunta a Apple por lo que aparece en pantalla: una
/// petición por cada 300 de la página y de cada tipo, no una por fila ni por tarjeta. La respuesta se guarda en
/// `LibraryStore`, que es donde lo miran también el menú y el editor; así lo conocido se pinta
/// enseguida, también sin red, y se puede desmarcar algo que se marcó en otro dispositivo.
@MainActor
final class FavoriteFeed {
    /// Un favorito posible, con el identificador con el que se guarda: el de catálogo si se sabe.
    private struct Item: Hashable, Sendable {
        var kind: LibraryFavoriteKind
        var id: String
    }

    /// Lo que se ve, con el identificador que lleva en pantalla. Varias pueden ser el mismo favorito: un
    /// álbum es uno en la biblioteca y otro en el catálogo.
    private struct Row: Hashable, Sendable {
        var kind: LibraryFavoriteKind
        var id: String
    }

    let marks = FavoriteMarks()

    private let access: APIAccess
    private let store: LibraryStore
    /// Cuánto vale una respuesta antes de volver a preguntar.
    private let lifetime: Duration
    /// Cuánto se espera para volver a preguntar si ha fallado.
    private let retryDelay: Duration

    /// Lo que ya se sabe qué es, y al revés.
    private var items: [Row: Item] = [:]
    private var rows: [Item: Set<Row>] = [:]
    /// Hasta cuándo no hay que preguntar por cada uno.
    private var fresh: [Item: ContinuousClock.Instant] = [:]
    /// Cuándo cambió por última vez desde Presto: lo que Apple contestara antes ya no vale.
    private var edited: [Item: ContinuousClock.Instant] = [:]

    /// Lo que se acaba de pulsar y aún se está guardando: se enseña esto, diga lo que diga el almacén.
    private var expected: [Item: (isFavorite: Bool, press: Int)] = [:]
    private var presses = 0

    typealias Saved = (favorites: [LibraryFavoriteKind: Set<String>], less: [LibraryFavoriteKind: Set<String>])
    /// Lee lo guardado. Se cambia en las pruebas.
    var read: @Sendable (LibraryStore) async -> Saved = { await FavoriteFeed.saved(in: $0) }

    private typealias Queue = FavoriteQueue<Item, LibraryFavoriteKind>

    /// Everything being asked, until there is nothing left.
    private var pending: Set<Row> = []
    /// Of those, the ones not looked up yet.
    private var arrived: Set<Row> = []
    /// And of these, the ones on screen. The rest are their neighbours, or a list being sorted.
    private var visible: Set<Row> = []
    private var queue = Queue(size: APIRequest<Page<Rating>>.maximumRatings)
    private var worker: Task<Void, Never>?
    /// Cambia al cambiar de cuenta o de tienda: lo que estuviera en marcha se descarta.
    private var generation = 0

    init(access: APIAccess, store: LibraryStore, lifetime: Duration = .seconds(600), retryDelay: Duration = .seconds(30)) {
        self.access = access
        self.store = store
        self.lifetime = lifetime
        self.retryDelay = retryDelay
    }

    // MARK: Avisos de la interfaz

    /// Se ve esta fila. Se pregunta de paso por las que tiene cerca.
    ///
    /// - Parameter page: las filas de su página. Solo se piden si hace falta.
    func show(_ row: TrackRow, at index: Int, page: () -> [TrackRow]) {
        show(row, at: index, page: page) { $0.isVideo ? nil : Row(kind: .song, id: $0.id) }
    }

    /// Lo mismo con una tarjeta y las que van con ella en su fila o en su rejilla.
    func show(_ card: MediaCard, at index: Int, among cards: [MediaCard]) {
        show(card, at: index, page: { cards }, row: Self.row)
    }

    func show(artist id: String) {
        let row = Row(kind: .artist, id: id)
        show(row, at: 0, page: { [row] }) { $0 }
    }

    private func show<Element>(_ element: Element, at index: Int, page: () -> [Element], row: (Element) -> Row?) {
        guard let shown = row(element), isStale(shown) else { return }
        if pending.contains(shown) {
            if arrived.contains(shown) { visible.insert(shown) } else if let item = items[shown] { queue.hurry(item, in: Self.lane(item)) }
            return
        }
        let all = page()
        // Ordenada por el usuario, la fila no está donde se ve: se busca. Solo pasa con las que faltan por preguntar.
        let index = all.indices.contains(index) && row(all[index]) == shown ? index : all.firstIndex { row($0) == shown }
        if let index {
            let size = APIRequest<Page<Rating>>.maximumRatings, start = index / size * size
            for neighbour in all[start..<min(start + size, all.count)].lazy.compactMap(row) where isStale(neighbour) && pending.insert(neighbour).inserted { arrived.insert(neighbour) }
        } else {
            // Una lista que no es la de la página, como los resultados de una búsqueda.
            pending.insert(shown)
            arrived.insert(shown)
        }
        visible.insert(shown)
        work()
    }

    /// `nil` si no puede ser favorita: una emisora, un vídeo, una lista entera.
    private static func row(_ card: MediaCard) -> Row? {
        switch card.route {
        case .album(let id, _): return Row(kind: .album, id: id)
        case .playlist(let id, _): return Row(kind: .playlist, id: id)
        case .artist(let id, _): return Row(kind: .artist, id: id)
        case nil: if case .track(let track) = card.playable { return Row(kind: .song, id: track.id) } else { return nil }
        default: return nil
        }
    }

    /// Se acaba de pulsar: la marca cambia ya, sin esperar a que se guarde.
    /// - Returns: lo que hay que hacer cuando la orden esté atendida, haya cambiado algo o no. `nil` si no se sabe qué es.
    func expect(_ target: LibraryTarget, _ isFavorite: Bool) -> (@MainActor () async -> Void)? {
        let row = switch target {
        case .track(let track, _): track.isVideo ? nil : Row(kind: .song, id: track.id)
        case .card(let card): Self.row(card)
        }
        guard let row, let item = items[row], rows[item]?.contains(row) == true else { return nil }
        presses += 1
        let press = presses
        expected[item] = (isFavorite, press)
        edited[item] = .now
        paint(item, isFavorite, isLess: false, keepsLess: !isFavorite)
        return { [weak self] in
            guard let self else { return }
            var saved: Saved, start: ContinuousClock.Instant
            repeat {
                // Si se ha vuelto a pulsar, manda lo último.
                guard expected[item]?.press == press else { return }
                start = .now
                saved = await read(store)
                // Apple puede haber contestado mientras se leía: lo leído ya no vale, y dejaría la estrella mal puesta.
            } while hasChanged(item, since: start)
            guard expected[item]?.press == press else { return }
            expected[item] = nil
            paint(item, saved.favorites[item.kind]?.contains(item.id) == true, isLess: saved.less[item.kind]?.contains(item.id) == true)
        }
    }

    /// El editor ha cambiado esto en el almacén, o Apple lo ha aceptado o rechazado.
    func edited(_ kind: LibraryFavoriteKind, _ key: LibraryItemKey) {
        let item = Item(kind: kind, id: key.catalogID ?? key.id)
        edited[item] = .now
        // Sus lecturas pueden tardar en enterarse: un rato no se pregunta.
        fresh[item] = .now + retryDelay
        register(Row(kind: kind, id: key.id), item)
        register(Row(kind: kind, id: item.id), item)
        // Una playlist recién creada sigue abierta con el nombre que tenía antes de que Apple le diera el suyo.
        if kind == .playlist {
            for row in items.keys.filter({ $0.kind == .playlist && store.canonicalPlaylistID($0.id) == key.id }) { register(row, item) }
        }
        paint(item, (try? store.isFavorite(kind, key)) ?? false, isLess: (try? store.isSuggestedLess(kind, key)) == true)
    }

    /// Otra cuenta u otra tienda.
    func reset() {
        generation += 1
        worker?.cancel()
        worker = nil
        items = [:]
        rows = [:]
        fresh = [:]
        edited = [:]
        expected = [:]
        pending = []
        arrived = []
        visible = []
        queue.removeAll()
        marks.removeAll()
    }

    /// Cuáles de estas canciones son favoritas: primero las que ya se saben y, cuando Apple haya contestado por las demás,
    /// otra vez.
    func favorites(among tracks: [TrackRow]) -> AsyncStream<Set<String>> {
        AsyncStream { continuation in
            let task = Task { [weak self, store] in
                continuation.yield(await Self.favoriteSongs(in: store))
                let asked = tracks.compactMap { $0.isVideo ? nil : Row(kind: .song, id: $0.id) }
                if let self {
                    let new = Set(asked.lazy.filter { self.isStale($0) && !self.pending.contains($0) })
                    pending.formUnion(new)
                    arrived.formUnion(new)
                    if !pending.isEmpty { work() }
                    await idle()
                }
                if !Task.isCancelled { continuation.yield(await Self.favoriteSongs(in: store)) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    @concurrent
    private static func favoriteSongs(in store: LibraryStore) async -> Set<String> { (try? store.favoriteSongIDs()) ?? [] }

    /// Espera a que no quede nada por preguntar.
    func idle() async {
        while let worker { await worker.value }
    }

    // MARK: Trabajo

    /// Si ha cambiado desde Presto a partir de entonces.
    private func hasChanged(_ item: Item, since start: ContinuousClock.Instant) -> Bool { edited[item].map { $0 >= start } ?? false }
    private func isStale(_ row: Row) -> Bool { items[row].map(isStale) ?? true }
    private func isStale(_ item: Item) -> Bool { fresh[item].map { $0 < .now } ?? true }

    private func work() {
        guard worker == nil else { return }
        let current = generation
        // Las filas que aparecen en el mismo fotograma llegan juntas a esta tarea.
        worker = Task { [weak self] in
            while let self, self.generation == current, !Task.isCancelled, !self.pending.isEmpty {
                await self.answerPending(current)
            }
            if let self, self.generation == current { self.worker = nil }
        }
    }

    /// A few requests of each kind at a time: sorting a long list asks about all of it, and hundreds at once could make Apple
    /// turn away everything else. The kinds do not wait for each other: the star of an album does not need its songs.
    private func answerPending(_ current: Int) async {
        await withTaskGroup(of: [Item].self) { group in
            repeat {
                // What has come on screen in the meantime does not wait for the whole list.
                await lookUpArrived(current)
                while generation == current, let batch = queue.next(where: isStale) {
                    group.addTask {
                        await self.ask(batch, current)
                        return batch
                    }
                }
                guard let answered = await group.next(), generation == current else { break }
                queue.finish(answered, in: Self.lane(answered[0]))
            } while true
        }
        // Nothing left in the queue: only what has arrived since.
        if generation == current { pending = arrived }
    }

    /// Finds out what each one is, shows what was saved and leaves in the queue what has to be asked.
    private func lookUpArrived(_ current: Int) async {
        guard generation == current, !arrived.isEmpty else { return }
        let asked = arrived
        let (resolved, lanes) = await Self.lookUp(asked, in: store)
        guard generation == current else { return }
        for (row, item) in resolved { register(row, item) }
        // Lo guardado se enseña ya; lo que diga Apple viene después.
        let start = ContinuousClock.now, saved = await read(store)
        guard generation == current else { return }
        let all = Set(resolved.values)
        // Lo que ha cambiado mientras se leía ya está pintado como ha quedado.
        for item in all where !hasChanged(item, since: start) { paint(item, saved.favorites[item.kind]?.contains(item.id) == true, isLess: saved.less[item.kind]?.contains(item.id) == true) }

        queue.add(lanes)
        for row in visible where asked.contains(row) { if let item = items[row] { queue.hurry(item, in: Self.lane(item)) } }
        visible.subtract(asked)
        arrived.subtract(asked)
        // Lo que no es nada que Apple conozca no se vuelve a mirar en cada aparición.
        for row in asked where items[row] == nil {
            let item = Item(kind: row.kind, id: row.id)
            items[row] = item
            fresh[item] = .now + lifetime
        }
    }

    private func ask(_ batch: [Item], _ current: Int) async {
        // Se mira otra vez justo antes de pedir: mientras se esperaba a la petición anterior se ha podido
        // marcar algo, y las lecturas de Apple tardan en enterarse aunque ya lo haya aceptado.
        // El orden no importa a Apple; ordenado, la petición es siempre la misma.
        let batch = batch.filter(isStale).sorted { $0.id < $1.id }
        guard let first = batch.first else { return }
        let kind = first.kind, type = kind.itemType, isLibraryIDs = Self.isLibraryID(first)
        let start = ContinuousClock.now
        let interval = Metrics.begin("favorites.fetch", "\(isLibraryIDs ? "library-" : "")\(type.rawValue) \(batch.count)")
        do {
            let epoch = try await Self.epoch(of: store)
            let ratings = try await access.ready().client.fetch(.ratings(type, ids: batch.map(\.id), isLibraryIDs: isLibraryIDs)).data
            guard generation == current else {
                interval.end("descartada")
                return
            }
            // Lo que se ha cambiado desde Presto mientras tanto manda sobre esta respuesta.
            let answered = batch.filter { !hasChanged($0, since: start) }
            let favorites = Set(ratings.filter(\.isFavorite).map(\.id)), less = Set(ratings.filter(\.isSuggestedLess).map(\.id))
            let ids = answered.map(\.id)
            let result = try await store.write(ifEpoch: epoch) { try $0.saveFavorites(kind, checked: ids, favorites: favorites, suggestedLess: less) }
            guard generation == current else {
                interval.end("descartada")
                return
            }
            interval.end("\(result.count) favoritos")
            for item in batch { fresh[item] = .now + lifetime }
            // Se lee otra vez lo guardado: encima de la respuesta van los cambios aún sin confirmar.
            let readAt = ContinuousClock.now, saved = await Self.saved(kind, in: store)
            guard generation == current else { return }
            // What has changed while reading is already painted as it ended up.
            for item in batch where !hasChanged(item, since: readAt) {
                paint(item, (saved.favorites ?? favorites).contains(item.id), isLess: (saved.less ?? less).contains(item.id))
            }
        } catch {
            interval.end("error")
            guard generation == current else { return }
            // Se queda lo que se sabía. No es para avisar a nadie: solo son las estrellas.
            for item in batch { fresh[item] = .now + retryDelay }
        }
    }

    private func register(_ row: Row, _ item: Item) {
        items[row] = item
        rows[item, default: []].insert(row)
    }

    private func paint(_ item: Item, _ isFavorite: Bool, isLess: Bool, keepsLess: Bool = false) {
        let isFavorite = expected[item]?.isFavorite ?? isFavorite, isLess = isLess && expected[item]?.isFavorite != true
        for row in rows[item] ?? [] {
            switch row.kind {
            case .song:
                marks.set(track: row.id, isFavorite)
                if !keepsLess { marks.setSuggestedLess(track: row.id, isLess) }
            case .album:
                marks.set(album: row.id, isFavorite)
                if !keepsLess { marks.setSuggestedLess(album: row.id, isLess) }
            case .playlist:
                marks.set(playlist: row.id, isFavorite)
                if !keepsLess { marks.setSuggestedLess(playlist: row.id, isLess) }
            case .artist: marks.set(artist: row.id, isFavorite)
            }
        }
    }

    private nonisolated static func lane(_ item: Item) -> Queue.Lane { .init(kind: item.kind, isLibrary: isLibraryID(item)) }

    // MARK: Lecturas fuera del hilo principal

    /// What each one is, and split by request, backwards, as the queue wants it.
    @concurrent private nonisolated static func lookUp(_ rows: Set<Row>, in store: LibraryStore) async -> ([Row: Item], [Queue.Lane: [Item]]) {
        let resolved = await resolve(rows, in: store)
        return (resolved, Dictionary(grouping: Set(resolved.values), by: lane).mapValues { $0.sorted { $0.id > $1.id } })
    }

    /// Si Apple lo conoce solo por su identificador de la biblioteca.
    private nonisolated static func isLibraryID(_ item: Item) -> Bool {
        switch item.kind {
        case .song: item.id.hasPrefix(MusicID.song)
        case .album: item.id.hasPrefix(MusicID.album)
        case .playlist: item.id.hasPrefix(MusicID.playlist)
        case .artist: false
        }
    }

    /// Con qué se pregunta por cada cosa: el identificador del catálogo o, si no lo tiene (música subida
    /// por el usuario, una playlist propia), el de la biblioteca. Un artista solo puede ser del catálogo.
    /// Lo que no sale en la respuesta no se puede preguntar.
    @concurrent private nonisolated static func resolve(_ rows: Set<Row>, in store: LibraryStore) async -> [Row: Item] {
        let songs = Set(rows.lazy.filter { $0.kind == .song && $0.id.hasPrefix(MusicID.song) }.map(\.id))
        let saved = songs.isEmpty ? [:] : (try? store.catalogIDs(ofSongs: songs)) ?? [:]
        return rows.reduce(into: [:]) { result, row in
            let isNumber = MusicID.isCatalogNumber(row.id)
            let id: String?
            switch row.kind {
            case .song:
                id = row.id.hasPrefix(MusicID.song) ? saved[row.id] ?? row.id : MusicID.catalogNumber(row.id)
            case .album:
                id = isNumber ? row.id : (try? store.membership(ofAlbum: .init(id: row.id)))?.catalogID ?? (row.id.hasPrefix(MusicID.album) ? row.id : nil)
            case .playlist:
                let own = store.canonicalPlaylistID(row.id)
                id = own.hasPrefix(MusicID.catalogPlaylist) ? own : (try? store.membership(ofPlaylist: .init(id: own)))?.catalogID ?? (own.hasPrefix(MusicID.playlist) ? own : nil)
            case .artist:
                id = isNumber ? row.id : (try? store.artist(id: row.id))?.catalogID
            }
            if let id { result[row] = Item(kind: row.kind, id: id) }
        }
    }

    @concurrent private nonisolated static func epoch(of store: LibraryStore) async throws -> Int { try store.epoch() }

    @concurrent private nonisolated static func saved(_ kind: LibraryFavoriteKind, in store: LibraryStore) async -> (favorites: Set<String>?, less: Set<String>?) {
        (try? store.favorites(kind), try? store.suggestedLess(kind))
    }

    @concurrent nonisolated static func saved(in store: LibraryStore) async -> Saved {
        let kinds: [LibraryFavoriteKind] = [.song, .album, .playlist, .artist]
        return (kinds.reduce(into: [:]) { $0[$1] = (try? store.favorites($1)) ?? [] }, kinds.reduce(into: [:]) { $0[$1] = (try? store.suggestedLess($1)) ?? [] })
    }
}

extension LibraryFavoriteKind {
    /// Cómo lo llama la API.
    var itemType: LibraryItemType {
        switch self {
        case .song: .songs
        case .album: .albums
        case .playlist: .playlists
        case .artist: .artists
        }
    }
}
