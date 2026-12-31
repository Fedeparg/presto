import Foundation
import LibrarySync
import Metrics
import MusicAPI
import PrestoUI
import Store
import os

/// Por dónde salen las escrituras. `lookup` es la única lectura que hace falta.
protocol LibraryWriteTransport: Sendable {
    @discardableResult
    func send<Response>(_ request: APIWriteRequest<Response>) async throws -> Data
    func data<Response>(for request: APIRequest<Response>) async throws -> Data
}

extension MusicAPIClient: LibraryWriteTransport {}

/// Las órdenes que cambian la biblioteca.
///
/// Cada una se aplica en SQLite antes de volver, para que la interfaz la enseñe en el acto, y se
/// envía después. Si Apple no la acepta, se deshace y se avisa.
///
/// - Las peticiones salen de una en una y en el orden en que se pidieron, así que dos órdenes
///   seguidas sobre lo mismo no se cruzan.
/// - Lo que aún no se ha confirmado, o se acaba de confirmar, lo protege el diario de `LibraryStore`
///   de una sincronización que todavía no lo sepa.
///
/// Si se puede editar lo dice un interruptor, que se mira en cada orden: se enciende y se apaga con la app
/// abierta. Apagado, no hace nada: ni cambia la base de datos ni toca la red. Lo que ya se había pedido al
/// apagarlo se termina de enviar, porque el usuario lo vio hecho.
@MainActor
final class LibraryEditor {
    /// Variable de entorno que enciende (`1`) o apaga (`0`) las escrituras.
    static let environmentKey = "PRESTO_ALLOW_LIBRARY_WRITES"
    /// Empieza por aquí el identificador de lo que aún no tiene uno de Apple.
    nonisolated static let localPrefix = "local."

    /// Modos en los que la app se maneja sola (capturas, mediciones, pruebas): ahí nadie ha
    /// pedido cambiar nada en la cuenta. Una prueba busca en el código los que la app reconoce: si
    /// se añade uno y no está aquí, falla.
    static let unattendedModes = [
        "PRESTO_SNAPSHOT", "PRESTO_MEASURE", "PRESTO_PLAYBACK_CHECK", "PRESTO_EDIT_CHECK", "PRESTO_MOTION_CHECK", "PRESTO_VIDEO_CHECK",
        "PRESTO_PROFILE", "PRESTO_SELFTEST",
    ]

    /// La edición viene encendida desde el 30-12-2026, tras probarla contra la cuenta real.
    /// `PRESTO_ALLOW_LIBRARY_WRITES=0` la apaga. En los modos automáticos viene apagada y solo la
    /// enciende un `1` expreso.
    static func writesAllowed(_ environment: [String: String]) -> Bool {
        switch environment[environmentKey] {
        case "1": true
        case "0": false
        default: !unattendedModes.contains { environment[$0]?.isEmpty == false }
        }
    }

    /// El interruptor de Ajustes, fijado si lo decide quien abre la app.
    static func editing(_ environment: [String: String], defaults: UserDefaults = .standard) -> SwitchSetting {
        SwitchSetting(key: SwitchSetting.libraryEditingKey, lock: lock(environment), defaults: defaults)
    }

    /// Lo mismo que decide `writesAllowed`, y además por qué. `nil`: decide el usuario.
    private static func lock(_ environment: [String: String]) -> SwitchSetting.Lock? {
        let isAllowed = writesAllowed(environment)
        if ["0", "1"].contains(environment[environmentKey]) { return .variable(environmentKey, isOn: isAllowed) }
        return isAllowed ? nil : .unattended
    }

    /// Una orden pendiente de enviar.
    private struct Order {
        var tokens: [LibraryEditToken]
        /// Sobre qué actúa: si falla la orden que lo crea, caen las que venían detrás.
        var subject: String
        var creates = false
        var epoch: Int
        var changes: Set<LibraryChange>
        var failure: String
        /// El favorito que cambia, si es una de esas órdenes.
        var favorite: Favorite?
        /// Envía la orden. Devuelve el cambio con los identificadores de Apple, si los ha dado.
        var send: @MainActor () async throws -> LibraryLocalChange?
    }

    private struct Favorite {
        var kind: LibraryFavoriteKind
        var item: LibraryItemKey
        var isFavorite: Bool
    }

    private struct NotYetInLibrary: Error {}

    /// La orden salió y no se sabe qué ha hecho Apple con ella.
    private struct Unconfirmed: Error {}

    let editing: SwitchSetting
    /// Se puede observar: quien lo lee al pintarse se entera de los cambios.
    var isEnabled: Bool { editing.isOn }
    let store: LibraryStore
    private static let logger = Logger(subsystem: "app.presto.Presto", category: "Library")
    private let transport: any LibraryWriteTransport
    private let library: LibraryService

    private var queue: [Order] = []
    private var worker: Task<Void, Never>?
    /// Lo que no se ha podido guardar en la base local, y la palabra con que se apunta en el registro. Se
    /// repite antes de la siguiente orden y en cada vuelta de la sincronización: mientras tanto se seguiría
    /// viendo un cambio que Apple ha rechazado.
    private var unsaved: [(name: String, save: @MainActor () throws -> Void)] = []
    /// Identificadores de biblioteca que Apple ha dado al añadir, por `tipo:catálogo`.
    private var added: [String: String] = [:]
    let hub = NoticeHub()

    /// Qué partes de la biblioteca acaban de cambiar en local.
    var onChange: (@MainActor (Set<LibraryChange>) -> Void)?
    /// Un favorito ha cambiado en local, o Apple lo ha aceptado o rechazado.
    var onFavoriteChange: (@MainActor (LibraryFavoriteKind, LibraryItemKey) -> Void)?

    init(library: LibraryService, transport: some LibraryWriteTransport, editing: SwitchSetting) {
        self.library = library
        store = library.store
        self.transport = transport
        self.editing = editing
        library.beforeSync = { [weak self] in self?.saveUnsaved() }
    }

    /// Espera a que no quede nada por enviar.
    func idle() async {
        while let worker { await worker.value }
    }

    func notices() -> AsyncStream<LibraryNotice> { hub.notices() }

    private func notify(_ message: String) { hub.send(message) }

    // MARK: Canciones, álbumes y playlists en la biblioteca

    func add(_ song: LibrarySongRecord) {
        guard isEnabled, let catalogID = song.catalogID else { return }
        guard (try? store.membership(ofSong: .init(id: song.id, catalogID: catalogID))) == nil else { return }
        enqueue([.addSong(song)], subject: "song:\(catalogID)", creates: true, changes: [.songs], failure: "edit.add") { editor in
            guard let id = try await editor.addToLibrary(.songs, catalogID: catalogID) else { return nil }
            var real = song
            real.id = id
            real.playParameters = LibraryPlayParameters(id: id, kind: song.playParameters?.kind ?? "song", isLibrary: true, catalogID: catalogID)
            return .addSong(real)
        }
    }

    func add(_ album: LibraryAlbumRecord, songs: [LibrarySongRecord]) {
        guard isEnabled, let catalogID = album.catalogID else { return }
        guard (try? store.membership(ofAlbum: .init(id: album.id, catalogID: catalogID))) == nil else { return }
        enqueue([.addAlbum(album, songs: songs)], subject: "album:\(catalogID)", creates: true, changes: [.albums, .songs], failure: "edit.add") { editor in
            guard let id = try await editor.addToLibrary(.albums, catalogID: catalogID) else { return nil }
            var real = album
            real.id = id
            real.playParameters = LibraryPlayParameters(id: id, kind: "album", isLibrary: true, catalogID: catalogID)
            return .addAlbum(real, songs: songs)
        }
    }

    /// Una playlist del catálogo.
    func add(_ playlist: LibraryPlaylistRecord) {
        guard isEnabled, let catalogID = playlist.catalogID else { return }
        guard (try? store.membership(ofPlaylist: .init(id: playlist.id, catalogID: catalogID))) == nil else { return }
        enqueue([.addPlaylist(playlist, isNew: false)], subject: "playlist:\(catalogID)", creates: true, changes: [.playlists], failure: "edit.add") { editor in
            guard let id = try await editor.addToLibrary(.playlists, catalogID: catalogID) else { return nil }
            var real = playlist
            real.id = id
            real.playParameters = LibraryPlayParameters(id: id, kind: "playlist", isLibrary: true, catalogID: catalogID)
            return .addPlaylist(real, isNew: false)
        }
    }

    func removeSong(_ item: LibraryItemKey) {
        guard isEnabled, let member = try? store.membership(ofSong: item) else { return }
        remove(.songs, member, prefix: "i.", subject: "song", change: .removeSong(.init(id: member.id, catalogID: member.catalogID)), changes: [.songs])
    }

    func removeAlbum(_ item: LibraryItemKey) {
        guard isEnabled, let member = try? store.membership(ofAlbum: item) else { return }
        remove(.albums, member, prefix: "l.", subject: "album", change: .removeAlbum(.init(id: member.id, catalogID: member.catalogID)), changes: [.albums, .songs])
    }

    /// Quitar de la biblioteca una playlist propia es borrarla.
    func removePlaylist(_ item: LibraryItemKey) {
        guard isEnabled, let member = try? store.membership(ofPlaylist: .init(id: store.canonicalPlaylistID(item.id), catalogID: item.catalogID)) else { return }
        remove(.playlists, member, prefix: "p.", subject: "playlist", change: .removePlaylist(.init(id: member.id, catalogID: member.catalogID)), changes: [.playlists, .playlist(id: member.id)])
    }

    /// - Parameter prefix: por dónde empiezan los identificadores de biblioteca de este tipo.
    private func remove(_ type: LibraryItemType, _ member: LibraryMembership, prefix: String, subject: String, change: LibraryLocalChange, changes: Set<LibraryChange>) {
        let key = member.catalogID ?? member.id
        enqueue([change], subject: "\(subject):\(key)", changes: changes, failure: "edit.remove") { editor in
            let id = try await editor.libraryID(type, member, prefix: prefix)
            try await editor.write(.removeFromLibrary(type, id: id))
            editor.added["\(type.rawValue):\(key)"] = nil
            return nil
        }
    }

    private func addToLibrary(_ type: LibraryItemType, catalogID: String) async throws -> String? {
        let request = APIWriteRequest.addToLibrary(type, catalogIDs: [catalogID])
        let data = try await write(request)
        // Apple puede contestar sin cuerpo: entonces el identificador llega con la sincronización.
        let id = (try? request.decode(data))?.data.first { $0.type == "library-\(type.rawValue)" }?.id
        added["\(type.rawValue):\(catalogID)"] = id
        return id
    }

    private func libraryID(_ type: LibraryItemType, _ member: LibraryMembership, prefix: String) async throws -> String {
        if type == .playlists {
            let id = store.canonicalPlaylistID(member.id)
            if id.hasPrefix(prefix) { return id }
        }
        if member.id.hasPrefix(prefix) { return member.id }
        guard let catalogID = member.catalogID else { throw NotYetInLibrary() }
        if let id = added["\(type.rawValue):\(catalogID)"] { return id }
        let request = APIRequest.libraryCounterpart(type, catalogID: catalogID)
        do {
            guard let id = try request.decode(try await transport.data(for: request)).data.first?.id else { throw NotYetInLibrary() }
            return id
        } catch MusicAPIError.http(status: 404, _) {
            throw NotYetInLibrary()
        }
    }

    // MARK: Favoritas

    func setFavorite(_ kind: LibraryFavoriteKind, _ item: LibraryItemKey, _ isFavorite: Bool) {
        guard isEnabled, (try? store.isFavorite(kind, item)) != isFavorite else { return }
        let type = kind.itemType
        enqueue([.setFavorite(kind, item, isFavorite)], subject: "favorite:\(kind.rawValue):\(item.catalogID ?? item.id)", changes: [], failure: "edit.favorite", favorite: Favorite(kind: kind, item: item, isFavorite: isFavorite)) { editor in
            let id = item.catalogID ?? editor.store.canonicalPlaylistID(item.id)
            guard !id.hasPrefix(Self.localPrefix) else { throw NotYetInLibrary() }
            let isLibraryID = item.catalogID == nil
            try await editor.write(isFavorite
                ? .addFavorite(type, id: id, isLibraryID: isLibraryID)
                : .removeFavorite(type, id: id, isLibraryID: isLibraryID))
            return nil
        }
    }

    // MARK: Playlists

    /// Canción que se mete en una playlist: cómo se guarda y cómo se le nombra a Apple.
    struct Track: Sendable {
        var song: LibrarySongRecord
        var reference: TrackReference
    }

    func createPlaylist(name: String, tracks: [Track] = [], date: Date = Date()) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEnabled, !name.isEmpty else { return }
        let id = Self.localPrefix + UUID().uuidString
        let record = LibraryPlaylistRecord(
            id: id, name: name, canEdit: true, dateAdded: date,
            playParameters: LibraryPlayParameters(id: id, kind: "playlist", isLibrary: true)
        )
        var changes: [LibraryLocalChange] = [.addPlaylist(record, isNew: true)]
        if !tracks.isEmpty { changes.append(.addTracks(playlist: id, Self.additions(tracks) { _ in 0 })) }
        enqueue(changes, subject: "playlist:\(id)", creates: true, changes: [.playlists, .playlist(id: id)], failure: "edit.createPlaylist") { editor in
            let request = APIWriteRequest.createPlaylist(name: name, tracks: tracks.map(\.reference))
            let data = try await editor.write(request)
            guard let real = (try? request.decode(data))?.data.first?.id else {
                // Se ha creado, pero sin decir cuál es: se quita la provisional y la traerá la
                // sincronización.
                throw CreatedWithoutID()
            }
            try editor.store.renameEditedPlaylist(from: id, to: real)
            editor.changed([.playlists, .playlist(id: id), .playlist(id: real)])
            return nil
        }
    }

    private struct CreatedWithoutID: Error {}

    func renamePlaylist(id: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = store.canonicalPlaylistID(id)
        guard isEnabled, !name.isEmpty, let playlist = try? store.playlist(id: id), playlist.canEdit, playlist.name != name else { return }
        enqueue([.renamePlaylist(id: id, name: name)], subject: "playlist:\(id)", changes: [.playlists, .playlist(id: id)], failure: "edit.rename") { editor in
            try await editor.write(.renamePlaylist(id: try editor.existingPlaylist(id), name: name))
            return nil
        }
    }

    func addTracks(_ tracks: [Track], toPlaylist id: String) {
        let id = store.canonicalPlaylistID(id)
        guard isEnabled, !tracks.isEmpty, (try? store.playlist(id: id))?.canEdit == true else { return }
        let additions = Self.additions(tracks) { (try? store.copies(of: .init(id: $0.id, catalogID: $0.catalogID), inPlaylist: id)) ?? 0 }
        enqueue([.addTracks(playlist: id, additions)], subject: "playlist:\(id)", changes: [.playlists, .playlist(id: id)], failure: "edit.addTracks") { editor in
            let real = try editor.existingPlaylist(id)
            try await editor.write(.addTracks(toPlaylist: real, tracks.map(\.reference)))
            // Trae las pistas tal como las ha guardado Apple, con sus identificadores.
            Task { [library = editor.library] in try? await library.refreshPlaylist(id: real) }
            return nil
        }
    }

    /// Cuántas copias de cada canción tiene que haber al acabar.
    private static func additions(_ tracks: [Track], present: (LibrarySongRecord) -> Int) -> [LibraryPlaylistAddition] {
        var wanted: [String: Int] = [:]
        for track in tracks {
            let identity = track.song.catalogID ?? track.song.id
            wanted[identity] = (wanted[identity] ?? present(track.song)) + 1
        }
        return tracks.map { LibraryPlaylistAddition(song: $0.song, copies: wanted[$0.song.catalogID ?? $0.song.id]!) }
    }

    /// Quita una canción. Si está repetida no se quita ninguna: la petición se las llevaría todas.
    func removeTrack(_ track: Track, fromPlaylist id: String) {
        let id = store.canonicalPlaylistID(id)
        guard isEnabled, (try? store.playlist(id: id))?.canEdit == true else { return }
        let item = LibraryItemKey(id: track.song.id, catalogID: track.song.catalogID)
        guard let copies = try? store.copies(of: item, inPlaylist: id), copies > 0 else { return }
        guard copies == 1 else { return notify(Strings.text("edit.repeated")) }
        enqueue([.removeTrack(playlist: id, item)], subject: "playlist:\(id)", changes: [.playlists, .playlist(id: id)], failure: "edit.removeTrack") { editor in
            try await editor.write(.removeTrack(fromPlaylist: try editor.existingPlaylist(id), track.reference))
            return nil
        }
    }

    private func existingPlaylist(_ id: String) throws -> String {
        let real = store.canonicalPlaylistID(id)
        guard !real.hasPrefix(Self.localPrefix) else { throw NotYetInLibrary() }
        return real
    }

    // MARK: Cola

    private func changed(_ changes: Set<LibraryChange>) {
        library.revision.bump()
        onChange?(changes)
    }

    /// Lo que ha cambiado la biblioteca hasta ahora.
    var revision: LibraryRevision { library.revision }

    private func enqueue(
        _ local: [LibraryLocalChange], subject: String, creates: Bool = false, changes: Set<LibraryChange>, failure: String, favorite: Favorite? = nil,
        send: @escaping @MainActor (LibraryEditor) async throws -> LibraryLocalChange?
    ) {
        let interval = Metrics.begin("library.edit", subject.prefix { $0 != ":" }.description)
        var tokens: [LibraryEditToken] = []
        do {
            let epoch = try store.epoch()
            for change in local { tokens.append(try store.applyEdit(change)) }
            queue.append(Order(tokens: tokens, subject: subject, creates: creates, epoch: epoch, changes: changes, failure: failure, favorite: favorite) { [unowned self] in
                try await send(self)
            })
        } catch {
            Self.logger.error("No se ha podido aplicar un cambio en la base local: \(error)")
            if !tokens.isEmpty { save("deshacer") { [store, tokens] in try store.revertEdits(tokens) } }
            interval.end("error")
            return notify(Strings.text(failure))
        }
        if !changes.isEmpty { changed(changes) }
        if let favorite { onFavoriteChange?(favorite.kind, favorite.item) }
        interval.end()
        if worker == nil {
            worker = Task { [weak self] in await self?.drain() }
        }
    }

    /// Todas las escrituras salen por aquí, que es donde se decide qué quiere decir cada fallo.
    @discardableResult
    private func write<Response>(_ request: APIWriteRequest<Response>) async throws -> Data {
        do {
            return try await transport.send(request)
        } catch MusicAPIError.http(status: 404, _) where request.method == .delete {
            // Ya no estaba: lo han quitado en otro dispositivo, y es lo que se quería.
            return Data()
        } catch where Self.mayHaveArrived(error) {
            throw Unconfirmed()
        }
    }

    /// Si Apple puede haber hecho lo que se le pedía aunque la respuesta sea un fallo. Sin conexión, seguro
    /// que no; si se corta a medias o contesta que no puede, no se sabe.
    static func mayHaveArrived(_ error: any Error) -> Bool {
        let failure: URLError
        switch error {
        case MusicAPIError.http(let status, _): return status >= 500
        case MusicAPIError.transport(let error): failure = error
        case let error as URLError: failure = error
        default: return false
        }
        return switch failure.code {
        case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff, .callIsActive,
             .secureConnectionFailed, .appTransportSecurityRequiresSecureConnection: false
        default: true
        }
    }

    private func drain() async {
        saveUnsaved()
        var succeeded = false, isInDoubt = false
        while !queue.isEmpty {
            let order = queue.removeFirst()
            // La biblioteca se ha vaciado o es de otra cuenta: la orden ya no tiene sentido.
            guard isCurrent(order) else { continue }
            do {
                // Antes de escribir se comprueba de quién es la cuenta.
                try await library.checkAccount()
                guard isCurrent(order) else { continue }
                let replacement = try await order.send()
                guard isCurrent(order) else { continue }
                save("confirmar") { [store, weak self] in
                    for (index, token) in order.tokens.enumerated() { try store.confirmEdit(token, replacement: index == 0 ? replacement : nil) }
                    if replacement != nil, !order.changes.isEmpty { self?.changed(order.changes) }
                }
                if let favorite = order.favorite {
                    onFavoriteChange?(favorite.kind, favorite.item)
                    // Hasta ahora podía deshacerse: decirlo al pulsar era mentir si Apple no lo aceptaba.
                    hub.send(.favoriteChanged(favorite.isFavorite))
                }
                succeeded = true
            } catch _ where !isCurrent(order) {
                // Era de otra cuenta: no hay nada que deshacer ni a quién avisar.
                continue
            } catch is CreatedWithoutID {
                if undo(order) { notify(Strings.text("edit.notYet")) }
                succeeded = true
            } catch is Unconfirmed {
                // Se deshace, y si Apple lo hizo lo traerá la sincronización. Decir solo que ha fallado
                // invita a repetirlo, y entonces quedan dos playlists o las canciones dos veces.
                undo(order)
                notify(Strings.text("edit.unconfirmed"))
                isInDoubt = true
            } catch {
                undo(order)
                let reason = error is NotYetInLibrary ? Strings.text("edit.notYet") : ErrorText.describe(error)
                notify("\(Strings.text(order.failure)) \(reason)")
            }
        }
        worker = nil
        if succeeded || isInDoubt { library.syncSoon() }
        // Sus listas tardan en enterarse: si ahora no está, se mira otra vez.
        if isInDoubt { library.syncSoon(after: .seconds(20)) }
    }

    /// Si la biblioteca sigue siendo la misma que cuando se pidió. Si no se puede leer, se da por buena.
    private func isCurrent(_ order: Order) -> Bool {
        guard let epoch = try? store.epoch() else { return true }
        return epoch == order.epoch
    }

    private func save(_ name: String, _ body: @escaping @MainActor () throws -> Void) {
        unsaved.append((name, body))
        saveUnsaved()
    }

    private func saveUnsaved() {
        guard !unsaved.isEmpty else { return }
        unsaved = unsaved.filter { change in
            do {
                try change.save()
                return false
            } catch {
                Self.logger.error("No se ha podido \(change.name, privacy: .public) un cambio en la base local; se repetirá: \(error)")
                Metrics.event("library.edit", "unsaved")
                return true
            }
        }
    }

    /// Deshace una orden y, si era la que creaba algo, las que venían detrás sobre ello. Devuelve
    /// si ha caído alguna de estas.
    @discardableResult
    private func undo(_ order: Order) -> Bool {
        var tokens = order.tokens
        var changes = order.changes
        if order.creates {
            for dependent in queue where dependent.subject == order.subject {
                tokens += dependent.tokens
                changes.formUnion(dependent.changes)
            }
            queue.removeAll { $0.subject == order.subject }
        }
        save("deshacer") { [store, weak self, changes, tokens] in
            try store.revertEdits(tokens)
            if !changes.isEmpty { self?.changed(changes) }
            if let favorite = order.favorite { self?.onFavoriteChange?(favorite.kind, favorite.item) }
        }
        return tokens.count > order.tokens.count
    }
}
