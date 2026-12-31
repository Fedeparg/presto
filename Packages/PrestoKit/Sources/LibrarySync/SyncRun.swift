import Foundation
import Metrics
import MusicAPI
import Store

/// Una sincronización, de principio a fin. Cada paso deja la base de datos en un estado del que
/// se puede continuar: los datos y el punto por el que se va se guardan en la misma transacción.
struct SyncRun: Sendable {
    /// Peticiones a la vez con las que está medida la API (45 peticiones en 16,6 s, sin un solo 429).
    private static let concurrentRequests = 4
    private static let concurrentPlaylists = 2
    /// Con más altas que esto sale a cuenta volver a leer la lista entera.
    private static let maximumAdditionPages = 10

    private let library: LibraryStore
    private let transport: any LibraryTransport
    private let mode: LibrarySynchronizer.Mode
    private let send: @Sendable (LibrarySyncEvent) -> Void
    private let refreshPlaylist: @Sendable (LibraryPlaylistSyncState) async throws -> Bool
    /// Las playlists que Apple no ha sabido dar las otras veces.
    private let failures: PlaylistFailures
    private let now: @Sendable () -> Date
    private let epoch: Int

    init(
        library: LibraryStore, transport: any LibraryTransport, mode: LibrarySynchronizer.Mode, failures: PlaylistFailures, now: @escaping @Sendable () -> Date,
        send: @escaping @Sendable (LibrarySyncEvent) -> Void, refreshPlaylist: @escaping @Sendable (LibraryPlaylistSyncState) async throws -> Bool
    ) throws {
        self.library = library
        self.transport = transport
        self.mode = mode
        self.failures = failures
        self.now = now
        self.send = send
        self.refreshPlaylist = refreshPlaylist
        epoch = try library.epoch()
    }

    @concurrent
    func callAsFunction() async throws -> LibrarySyncSummary {
        // Las pistas de las playlists son lo último que se lee: si faltan, la lectura inicial se quedó ahí.
        // Las que Apple no sabe dar no cuentan, o no acabaría nunca.
        let unreadable = failures.ids
        let isInitial = try !library.isComplete(Set(LibraryKind.allCases)) || library.playlistSyncStates().contains { $0.trackCount == nil && !unreadable.contains($0.id) }
        let readsEverything = try mode == .full || !library.isComplete([.albums, .songs, .artists])
        send(.started(isInitial: isInitial))
        if mode == .full {
            try await library.write(ifEpoch: epoch) { transaction in
                // Lo que aún no se ha leído nunca se va a leer entero de todas formas.
                for kind in [LibraryKind.albums, .songs, .artists] { try transaction.updateSyncState(kind) { $0.needsRelist = $0.isComplete || $0.needsRelist } }
            }
        }
        var changes: Set<LibraryChange> = []
        // Lo que antes se ve va primero; las canciones, que son dos tercios de la espera, al final.
        if try await synchronize(Self.albums) { changes.insert(.albums) }
        if try await synchronizePlaylists() { changes.insert(.playlists) }
        if isInitial, try await synchronize(Self.artists) { changes.insert(.artists) }
        if try await synchronize(Self.songs) { changes.insert(.songs) }
        // Los artistas van a remolque de los álbumes y las canciones: aquí ya se sabe si han cambiado.
        if try await synchronize(Self.artists) { changes.insert(.artists) }
        changes.formUnion(try await synchronizePlaylistTracks(isInitial: isInitial))
        if readsEverything { try await library.write(ifEpoch: epoch) { [now] in try $0.setFullSyncDate(now()) } }
        return LibrarySyncSummary(isInitial: isInitial, changes: changes)
    }

    // MARK: - Listas largas

    /// Una lista que se lee por páginas: qué pedir y cómo guardarlo.
    private struct Listing<Item: Decodable & Sendable & Identifiable>: Sendable where Item.ID == String {
        let kind: LibraryKind
        let change: LibraryChange
        let phase: LibrarySyncProgress.Phase
        let page: @Sendable (_ limit: Int, _ offset: Int) -> APIRequest<Page<Item>>
        /// Petición barata con el total y el elemento más reciente.
        let newest: APIRequest<Page<Item>>
        /// Si lo nuevo sale al principio de la lista.
        let isNewestFirst: Bool
        /// El segundo parámetro da el puesto por fecha de añadido de cada elemento, si se sabe.
        let save: @Sendable (LibraryTransaction, [Item], (Int) -> Int?) throws -> Int
    }

    private static let albums = Listing<Album>(
        kind: .albums, change: .albums, phase: .albums, page: { .librarySyncAlbums(limit: $0, offset: $1) }, newest: .libraryNewestAlbum, isNewestFirst: true
    ) { transaction, items, _ in try transaction.save(items.map(LibraryAlbumRecord.init)) }

    private static let songs = Listing<Song>(
        kind: .songs, change: .songs, phase: .songs, page: { .librarySyncSongs(limit: $0, offset: $1) }, newest: .libraryNewestSong, isNewestFirst: true
    ) { transaction, items, order in
        try transaction.save(items.enumerated().map { LibrarySongRecord(librarySong: $1, addedOrder: order($0)) })
    }

    private static let artists = Listing<Artist>(
        kind: .artists, change: .artists, phase: .artists, page: { .librarySyncArtists(limit: $0, offset: $1) }, newest: .librarySyncArtists(limit: 1), isNewestFirst: false
    ) { transaction, items, _ in try transaction.save(items.map(LibraryArtistRecord.init)) }

    /// Devuelve si ha cambiado algo.
    private func synchronize<Item>(_ listing: Listing<Item>) async throws -> Bool {
        var changed = false
        if try !library.syncState(listing.kind).isComplete {
            let isSettled = try await readForTheFirstTime(listing)
            changed = true
            if isSettled { return true }
        }
        return try await update(listing) || changed
    }

    /// Lee la lista entera guardando cada página al llegar, o lo que falte si una lectura anterior
    /// se quedó a medias. Devuelve `true` si lo guardado cuadra con el servidor.
    private func readForTheFirstTime<Item>(_ listing: Listing<Item>) async throws -> Bool {
        let kind = listing.kind, size = LibrarySyncLimits.pageSize
        let before = try library.syncState(kind)
        var done = try library.syncedPages(kind)
        let total: Int
        var isUntouched = true

        func store(_ page: Page<Item>, at offset: Int) async throws {
            let pageTotal = try page.requiredTotal()
            let count = try await library.write(ifEpoch: epoch) { transaction in
                // Contando desde el más antiguo, el puesto no cambia aunque se añada algo a la vez.
                _ = try listing.save(transaction, page.data) { pageTotal - 1 - offset - $0 }
                try transaction.markPage(kind, offset: offset)
                try transaction.updateSyncState(kind) {
                    // Al quitar algo, los puestos de esta página ya no encajan con los de las anteriores.
                    if pageTotal < $0.total ?? 0 { $0.needsRelist = true }
                    $0.total = pageTotal
                    if offset == 0 { $0.newestID = page.data.first?.id }
                }
                return try transaction.syncState(kind).storedCount
            }
            send(.changed([listing.change]))
            send(.progress(.init(phase: listing.phase, completed: min(count, pageTotal), total: pageTotal)))
        }

        if done.isEmpty {
            let first = try await transport.fetch(listing.page(size, 0))
            total = try first.requiredTotal()
            try await store(first, at: 0)
            done = [0]
        } else {
            total = try await transport.fetch(listing.newest).requiredTotal()
            if total != before.total {
                isUntouched = false
                // Lo añadido desde entonces ha empujado el resto hacia delante: de las páginas ya leídas
                // solo valen las seguidas desde el principio. Lo nuevo lo recoge después `update`.
                // Si se ha quitado algo pasa lo contrario, y no vale ninguna.
                let valid = total > before.total ?? 0 && listing.isNewestFirst ? (0...).first { !done.contains($0 * size) }! * size : 0
                done = done.filter { $0 < valid }
                try await library.write(ifEpoch: epoch) {
                    try $0.forgetPages(kind, from: valid)
                    if valid == 0 { try $0.updateSyncState(kind) { $0.needsRelist = true } }
                }
            }
            send(.progress(.init(phase: listing.phase, completed: min(before.storedCount, total), total: total)))
        }

        let pending = stride(from: 0, to: total, by: size).filter { !done.contains($0) }
        try await forEachConcurrently(pending, width: Self.concurrentRequests) { [transport] in
            try await transport.fetch(listing.page(size, $0))
        } deliver: { offset, page in
            if page.total != total { isUntouched = false }
            try await store(page, at: offset)
        }

        let isSettled = try await library.write(ifEpoch: epoch) { [isUntouched] transaction in
            try transaction.forgetPages(kind)
            var state = try transaction.syncState(kind)
            let isSettled = isUntouched && !state.needsRelist && state.storedCount == total
            state.isComplete = true
            // Si solo hay altas, `update` las trae sin leer todo otra vez.
            if !isSettled, !listing.isNewestFirst { state.needsRelist = true }
            state.checkedAt = Date()
            try transaction.setSyncState(state, for: kind)
            return isSettled
        }
        send(.changed([listing.change]))
        return isSettled
    }

    /// Compara con el servidor y trae solo lo que haya cambiado. Devuelve si ha cambiado algo.
    private func update<Item>(_ listing: Listing<Item>) async throws -> Bool {
        let kind = listing.kind
        var state = try library.syncState(kind)
        var changed = false
        if !state.needsRelist {
            // Sin orden por fecha no hay forma barata de saber si hay cambios. Los artistas solo
            // cambian si cambian los álbumes o las canciones, y entonces queda apuntado `needsRelist`.
            guard listing.isNewestFirst else { return false }
            let newest = try await transport.fetch(listing.newest)
            let total = try newest.requiredTotal()
            let expected = state.storedCount + state.discrepancy
            let newestID = newest.data.first?.id
            if total == expected, newestID == state.newestID {
                try await library.write(ifEpoch: epoch) { try $0.updateSyncState(kind) { $0.checkedAt = Date() } }
                return false
            }
            let isNewestKnown = if let newestID { try await !received(kind, among: [newestID]).isEmpty } else { true }
            if !isNewestKnown || total > max(expected, state.explainedCounts.upperBound + state.discrepancy) { changed = try await readAdditions(listing) }
            state = try library.syncState(kind)
            if !state.needsRelist, state.storedCount + state.discrepancy == total {
                try await library.write(ifEpoch: epoch) {
                    try $0.updateSyncState(kind) {
                        $0.total = total
                        $0.newestID = newestID
                        $0.checkedAt = Date()
                    }
                }
                return changed
            }
            // La diferencia es la de lo que el usuario acaba de añadir o quitar, y lo más reciente ya está
            // aquí: las listas de Apple aún no se han enterado. No se apunta nada, para volver a mirar en la
            // próxima vuelta; releerlas serían decenas de peticiones para traer lo mismo. Si al caducar el
            // diario sigue sin cuadrar, ya no hay nada que lo explique y se releen.
            if !state.needsRelist, state.explainedCounts.contains(total - state.discrepancy) { return changed }
        }
        return try await relist(listing) || changed
    }

    /// Cuáles de estos identificadores ha traído ya la sincronización. Se pregunta en una escritura porque
    /// solo ahí se ve lo que dijo Apple sin los cambios del usuario encima: lo que acaba de añadir desde
    /// Presto pasaría por conocido y su fila de verdad no se pediría nunca.
    private func received(_ kind: LibraryKind, among ids: [String]) async throws -> Set<String> {
        try await library.write(ifEpoch: epoch) { try $0.received(kind, among: ids) }
    }

    /// Trae páginas desde la más reciente hasta dar con algo conocido, y las guarda de una vez: si se
    /// interrumpe, la próxima comprobación vuelve a encontrar las mismas altas.
    private func readAdditions<Item>(_ listing: Listing<Item>) async throws -> Bool {
        let kind = listing.kind, size = LibrarySyncLimits.pageSize
        var items: [Item] = []
        var known: Set<String> = []
        for index in 0... {
            guard index < Self.maximumAdditionPages else {
                try await library.write(ifEpoch: epoch) { try $0.updateSyncState(kind) { $0.needsRelist = true } }
                return false
            }
            let page = try await transport.fetch(listing.page(size, index * size))
            let ids = page.data.map(\.id)
            let knownHere = try await received(kind, among: ids)
            // La página se aprovecha entera: el orden por fecha de los álbumes no es exacto y puede
            // haber algo nuevo por detrás de lo primero conocido.
            items += page.data
            known.formUnion(knownHere)
            if !knownHere.isEmpty || page.receivedCount < size { break }
        }
        var seen: Set<String> = []
        items.removeAll { !seen.insert($0.id).inserted }
        let newIDs = items.map(\.id).filter { !known.contains($0) }
        let changed = try await library.write(ifEpoch: epoch) { [items] transaction in
            let base = try transaction.latestAddedOrder() ?? -1
            let orders = Dictionary(uniqueKeysWithValues: newIDs.enumerated().map { ($1, base + newIDs.count - $0) })
            let changed = try listing.save(transaction, items) { orders[items[$0].id] }
            if !newIDs.isEmpty { try transaction.updateSyncState(.artists) { $0.needsRelist = true } }
            return changed > 0
        }
        if changed { send(.changed([listing.change])) }
        return changed
    }

    /// Vuelve a leer la lista entera: actualiza lo que haya cambiado, añade lo que falte y borra lo
    /// que ya no esté. Solo borra si la lectura es coherente de principio a fin; si no, queda
    /// apuntado para la próxima vez.
    private func relist<Item>(_ listing: Listing<Item>) async throws -> Bool {
        let kind = listing.kind, size = LibrarySyncLimits.pageSize
        // El recuento, sin los cambios del usuario encima, como el del final: así se comparan dos iguales.
        let storedCount = try await library.write(ifEpoch: epoch) {
            try $0.updateSyncState(kind) { $0.needsRelist = true }
            return try $0.syncState(kind).storedCount
        }
        var changed = false
        var previous: [String]?

        for _ in 0..<3 {
            var pages: [Int: [String]] = [:]
            var received = 0
            var isStable = true
            let first = try await transport.fetch(listing.page(size, 0))
            let total = try first.requiredTotal()

            func store(_ page: Page<Item>, at offset: Int) async throws {
                pages[offset] = page.data.map(\.id)
                received += page.receivedCount
                if page.total != total { isStable = false }
                let count = try await library.write(ifEpoch: epoch) { try listing.save($0, page.data) { _ in nil } }
                if count > 0 {
                    changed = true
                    send(.changed([listing.change]))
                }
            }
            try await store(first, at: 0)
            try await forEachConcurrently(Array(stride(from: size, to: total, by: size)), width: Self.concurrentRequests) { [transport] in
                try await transport.fetch(listing.page(size, $0))
            } deliver: { try await store($1, at: $0) }

            let listed = pages.sorted { $0.key < $1.key }.flatMap(\.value)
            var seen: Set<String> = []
            let ids = listed.filter { seen.insert($0).inserted }
            // Repetidos, páginas con otro total o una biblioteca que se queda vacía de golpe: algo se ha
            // movido durante la lectura. Si sale dos veces lo mismo, es que es así.
            let isTrustworthy = isStable && received == total && ids.count == listed.count && (total > 0 || storedCount == 0)
            if isTrustworthy || previous == ids {
                let removed = try await library.write(ifEpoch: epoch) { transaction in
                    let removed = try transaction.removeAll(kind, except: ids)
                    if kind == .songs { try transaction.setAddedOrder(newestFirst: ids) }
                    var state = try transaction.syncState(kind)
                    state.total = total
                    state.newestID = ids.first
                    state.discrepancy = total - state.storedCount
                    state.isComplete = true
                    state.needsRelist = false
                    state.checkedAt = Date()
                    try transaction.setSyncState(state, for: kind)
                    if kind != .artists, removed > 0 || state.storedCount != storedCount { try transaction.updateSyncState(.artists) { $0.needsRelist = true } }
                    return removed
                }
                if removed > 0 { send(.changed([listing.change])) }
                return changed || removed > 0
            }
            previous = ids
        }
        return changed
    }

    // MARK: - Playlists

    /// Lista de playlists y barra lateral. Devuelve si ha cambiado algo.
    private func synchronizePlaylists() async throws -> Bool {
        let isInitial = try !library.syncState(.playlists).isComplete
        // La primera vez se piden también las carátulas. Después solo cambian con las pistas, y
        // entonces llegan con ellas.
        let request: APIRequest<Page<Playlist>> = isInitial ? .libraryPlaylists(limit: LibrarySyncLimits.pageSize) : .libraryPlaylistRevisions()
        var pages = try await transport.fetchAll(request)
        // Quedarse de golpe sin ninguna es tan raro que se pregunta dos veces.
        if pages.allSatisfy(\.data.isEmpty), try library.syncState(.playlists).storedCount > 0 { pages = try await transport.fetchAll(request) }
        let received = pages.reduce(0) { $0 + $1.receivedCount }
        let isWhole = pages.first?.total.map { $0 == received } ?? true

        var records = pages.flatMap(\.data).map(LibraryPlaylistRecord.init)
        let folders = try await readFolders()
        // Lo guardado, para las carpetas que no se hayan podido leer.
        let saved = folders.values.contains(nil) ? try library.playlistTree() : []
        let listed = Set(records.map(\.id))
        // Por si alguna saliera en la barra lateral y no en la lista.
        for case .playlist(let playlist) in folders.values.compactMap(\.self).joined() where !listed.contains(playlist.id) && !playlist.isReference {
            records.append(LibraryPlaylistRecord(playlist))
        }

        let changed = try await library.write(ifEpoch: epoch) { [records] transaction in
            var changed = try transaction.save(records) > 0
            if isWhole, try transaction.removeAll(.playlists, except: records.map(\.id)) > 0 { changed = true }
            // Sin saber qué hay en la barra lateral, se queda como estaba.
            if folders[Self.rootFolder] != nil, try transaction.arrangePlaylists(Self.placement(of: Self.rootFolder, in: folders, saved: saved)) { changed = true }
            try transaction.updateSyncState(.playlists) {
                $0.total = received
                $0.isComplete = true
                $0.checkedAt = Date()
            }
            return changed
        }
        if isInitial { send(.progress(.init(phase: .playlists, completed: records.count, total: records.count))) }
        if changed || isInitial { send(.changed([.playlists])) }
        return changed
    }

    private static let rootFolder = "p.playlistsroot"

    /// Contenido de cada carpeta, empezando por la raíz. Una petición por carpeta. `nil` si Apple no sabe
    /// dar una; si es la raíz, no sale ninguna.
    private func readFolders() async throws -> [String: [Resource]?] {
        var contents: [String: [Resource]?] = [:]
        var pending = [Self.rootFolder]
        while !pending.isEmpty {
            var found: [String] = []
            try await forEachConcurrently(pending, width: Self.concurrentRequests) { [transport] id -> [Resource]? in
                do {
                    return try await transport.fetchAll(.libraryPlaylistFolderChildren(id: id, limit: LibrarySyncLimits.pageSize)).flatMap(\.data)
                } catch MusicAPIError.http(status: 404, _) where id != Self.rootFolder {
                    // Así dice Apple que una lista de pistas está vacía; de una carpeta, además, puede ser que
                    // se haya borrado mientras tanto.
                    return []
                } catch {
                    guard await transport.isOnlyAbout(theItem: error) else { throw error }
                    Metrics.event("library.folder", "no se puede leer: \(error)")
                    return nil
                }
            } deliver: { id, children in
                if children == nil, id == Self.rootFolder { return }
                contents.updateValue(children, forKey: id)
                guard let children else { return }
                for case .playlistFolder(let folder) in children { found.append(folder.id) }
            }
            // Una carpeta que se contuviera a sí misma no se pide dos veces.
            pending = Set(found).filter { contents[$0] == nil }.sorted()
        }
        return contents
    }

    /// - Parameter saved: la barra lateral guardada: de ahí sale el contenido de las que no se han podido leer.
    private static func placement(of folder: String, in contents: [String: [Resource]?], saved: [LibraryPlaylistNode]) -> [LibraryPlaylistPlacement] {
        var contents = contents
        func children(of id: String) -> [LibraryPlaylistPlacement] {
            guard let content = contents.removeValue(forKey: id) else { return [] }
            guard let content else { return Self.placement(of: Self.children(of: id, in: saved) ?? []) }
            return content.compactMap { resource in
                switch resource {
                case .playlist(let playlist): return .playlist(id: playlist.id)
                // Cada carpeta se coloca una sola vez, la primera que sale.
                case .playlistFolder(let folder) where contents[folder.id] != nil:
                    return .folder(id: folder.id, name: folder.name, children: children(of: folder.id))
                default: return nil
                }
            }
        }
        return children(of: folder)
    }

    private static func children(of folder: String, in nodes: [LibraryPlaylistNode]) -> [LibraryPlaylistNode]? {
        for case .folder(let id, _, let children) in nodes {
            if id == folder { return children }
            if let found = Self.children(of: folder, in: children) { return found }
        }
        return nil
    }

    private static func placement(of nodes: [LibraryPlaylistNode]) -> [LibraryPlaylistPlacement] {
        nodes.map { node in
            switch node {
            case .playlist(let playlist): .playlist(id: playlist.id)
            case .folder(let id, let name, let children): .folder(id: id, name: name, children: placement(of: children))
            }
        }
    }

    /// Descarga las pistas de las playlists que han cambiado o que nunca se han leído.
    private func synchronizePlaylistTracks(isInitial: Bool) async throws -> Set<LibraryChange> {
        let states = try library.playlistSyncStates()
        let pending = states.filter { (mode == .full || $0.needsTracks) && !failures.isWaiting($0, at: now()) }
        var changes: Set<LibraryChange> = []
        var completed = states.count - pending.count
        try await forEachConcurrently(pending, width: Self.concurrentPlaylists, load: refreshPlaylist) { playlist, changed in
            completed += 1
            if changed { changes.insert(.playlist(id: playlist.id)) }
            if isInitial { send(.progress(.init(phase: .playlistTracks, completed: completed, total: states.count))) }
        }
        return changes
    }
}
