import Foundation
import Metrics
import MusicAPI
import PrestoUI
import Store

/// Qué canciones y artistas de los que se ven son favoritos.
///
/// La sincronización no lo trae, así que se pregunta a Apple por lo que aparece en pantalla: una
/// petición por cada 300 canciones de la página, no una por fila. La respuesta se guarda en
/// `LibraryStore`, que es donde lo miran también el menú y el editor; así lo conocido se pinta
/// enseguida, también sin red, y se puede desmarcar algo que se marcó en otro dispositivo.
@MainActor
final class FavoriteFeed {
    /// Un favorito posible, con el identificador con el que se guarda: el de catálogo si se sabe.
    private struct Item: Hashable, Sendable {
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

    /// Filas de las que ya se sabe qué canción son, y al revés.
    private var items: [String: Item] = [:]
    private var rows: [Item: Set<String>] = [:]
    /// Hasta cuándo no hay que preguntar por cada uno.
    private var fresh: [Item: ContinuousClock.Instant] = [:]
    /// Cuándo cambió por última vez desde Presto: lo que Apple contestara antes ya no vale.
    private var edited: [Item: ContinuousClock.Instant] = [:]

    private var pendingRows: Set<String> = []
    private var pendingArtists: Set<String> = []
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
        guard !pendingRows.contains(row.id), isStale(row.id) else { return }
        let all = page()
        if all.indices.contains(index), all[index].id == row.id {
            let size = APIRequest<Page<Rating>>.maximumRatings, start = index / size * size
            for neighbour in all[start..<min(start + size, all.count)] where isStale(neighbour.id) { pendingRows.insert(neighbour.id) }
        } else {
            // Una lista que no es la de la página, como los resultados de una búsqueda.
            pendingRows.insert(row.id)
        }
        work()
    }

    func show(artist id: String) {
        guard !pendingArtists.contains(id), isStale(Item(kind: .artist, id: id)) else { return }
        pendingArtists.insert(id)
        work()
    }

    /// El editor ha cambiado esto en el almacén, o Apple lo ha aceptado o rechazado.
    func edited(_ kind: LibraryFavoriteKind, _ key: LibraryItemKey) {
        guard kind == .song || kind == .artist else { return }
        let item = Item(kind: kind, id: key.catalogID ?? key.id)
        edited[item] = .now
        // Sus lecturas pueden tardar en enterarse: un rato no se pregunta.
        fresh[item] = .now + retryDelay
        if kind == .song { register(key.id, item) }
        paint(item, (try? store.isFavorite(kind, key)) ?? false)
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
        pendingRows = []
        pendingArtists = []
        marks.removeAll()
    }

    /// Espera a que no quede nada por preguntar.
    func idle() async {
        while let worker { await worker.value }
    }

    // MARK: Trabajo

    private func isStale(_ row: String) -> Bool { items[row].map(isStale) ?? true }
    private func isStale(_ item: Item) -> Bool { fresh[item].map { $0 < .now } ?? true }

    private func work() {
        guard worker == nil else { return }
        let current = generation
        // Las filas que aparecen en el mismo fotograma llegan juntas a esta tarea.
        worker = Task { [weak self] in
            while let self, self.generation == current, !Task.isCancelled, !(self.pendingRows.isEmpty && self.pendingArtists.isEmpty) {
                await self.answerPending(current)
            }
            if let self, self.generation == current { self.worker = nil }
        }
    }

    private func answerPending(_ current: Int) async {
        let asked = pendingRows, artists = pendingArtists
        let resolved = await Self.resolve(asked, in: store)
        guard generation == current else { return }
        for (row, id) in resolved { register(row, Item(kind: .song, id: id)) }
        // Lo guardado se enseña ya; lo que diga Apple viene después.
        let saved = await Self.saved(in: store)
        guard generation == current else { return }
        let songs = Set(resolved.values).map { Item(kind: .song, id: $0) }
        let all = songs + artists.map { Item(kind: .artist, id: $0) }
        for item in all { paint(item, saved[item.kind]?.contains(item.id) == true) }

        let stale = all.filter(isStale)
        // El orden no importa a Apple; ordenado, la petición es siempre la misma.
        let groups = [
            (LibraryItemType.songs, false, stale.filter { $0.kind == .song && !$0.id.hasPrefix("i.") }),
            (.songs, true, stale.filter { $0.kind == .song && $0.id.hasPrefix("i.") }),
            (.artists, false, stale.filter { $0.kind == .artist }),
        ]
        for (type, isLibrary, items) in groups where !items.isEmpty {
            let sorted = items.sorted { $0.id < $1.id }
            for start in stride(from: 0, to: sorted.count, by: APIRequest<Page<Rating>>.maximumRatings) {
                let batch = Array(sorted[start..<min(start + APIRequest<Page<Rating>>.maximumRatings, sorted.count)])
                await ask(batch, type: type, isLibraryIDs: isLibrary, current)
                guard generation == current else { return }
            }
        }
        pendingRows.subtract(asked)
        pendingArtists.subtract(artists)
        // Lo que no es una canción que Apple conozca no se vuelve a mirar en cada aparición.
        for row in asked where items[row] == nil {
            let item = Item(kind: .song, id: row)
            items[row] = item
            fresh[item] = .now + lifetime
        }
    }

    private func ask(_ batch: [Item], type: LibraryItemType, isLibraryIDs: Bool, _ current: Int) async {
        // Se mira otra vez justo antes de pedir: mientras se esperaba a la petición anterior se ha podido
        // marcar algo, y las lecturas de Apple tardan en enterarse aunque ya lo haya aceptado.
        let batch = batch.filter(isStale)
        guard let kind = batch.first?.kind else { return }
        let start = ContinuousClock.now
        let interval = Metrics.begin("favorites.fetch", "\(isLibraryIDs ? "library-" : "")\(type.rawValue) \(batch.count)")
        do {
            let epoch = try store.epoch()
            let ratings = try await access.ready().client.fetch(.ratings(type, ids: batch.map(\.id), isLibraryIDs: isLibraryIDs)).data
            guard generation == current else {
                interval.end("descartada")
                return
            }
            // Lo que se ha cambiado desde Presto mientras tanto manda sobre esta respuesta.
            let answered = batch.filter { edited[$0].map { $0 < start } ?? true }
            let favorites = Set(ratings.filter(\.isFavorite).map(\.id))
            let ids = answered.map(\.id)
            let result = try await store.write(ifEpoch: epoch) { try $0.saveFavorites(kind, checked: ids, favorites: favorites) }
            guard generation == current else {
                interval.end("descartada")
                return
            }
            interval.end("\(result.count) favoritos")
            for item in batch { fresh[item] = .now + lifetime }
            // Se lee otra vez lo guardado: encima de la respuesta van los cambios aún sin confirmar.
            let saved = (try? store.favorites(kind)) ?? favorites
            for item in batch { paint(item, saved.contains(item.id)) }
        } catch {
            interval.end("error")
            guard generation == current else { return }
            // Se queda lo que se sabía. No es para avisar a nadie: solo son las estrellas.
            for item in batch { fresh[item] = .now + retryDelay }
        }
    }

    private func register(_ row: String, _ item: Item) {
        items[row] = item
        rows[item, default: []].insert(row)
    }

    private func paint(_ item: Item, _ isFavorite: Bool) {
        if item.kind == .artist { return marks.set(artist: item.id, isFavorite) }
        for row in rows[item] ?? [] { marks.set(track: row, isFavorite) }
    }

    // MARK: Lecturas fuera del hilo principal

    /// Identificador con el que se pregunta por cada fila: el del catálogo o, si no lo tiene (música
    /// subida por el usuario), el de la biblioteca.
    @concurrent private nonisolated static func resolve(_ rows: Set<String>, in store: LibraryStore) async -> [String: String] {
        let saved = (try? store.catalogIDs(ofSongs: rows.filter { $0.hasPrefix("i.") })) ?? [:]
        return rows.reduce(into: [:]) { result, row in
            if row.hasPrefix("i.") {
                result[row] = saved[row] ?? row
            } else if let id = PlayableMapper.catalogID(fromPlaylistID: row) {
                result[row] = id
            } else if !row.isEmpty, row.allSatisfy({ $0.isASCII && $0.isNumber }) {
                result[row] = row
            }
        }
    }

    @concurrent private nonisolated static func saved(in store: LibraryStore) async -> [LibraryFavoriteKind: Set<String>] {
        [.song: (try? store.favorites(.song)) ?? [], .artist: (try? store.favorites(.artist)) ?? []]
    }
}
