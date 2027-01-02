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
/// Cada una se aplica en SQLite, fuera del hilo principal, la interfaz la enseña y se envía después. Si Apple no la
/// acepta, se deshace y se avisa.
///
/// - La interfaz las pide con `submit`: se aplican de una en una y en el orden en que se pidieron, así que cada una
///   decide viendo lo que ha dejado la anterior.
/// - Las peticiones salen de una en una y en el orden en que se pidieron, así que dos órdenes
///   seguidas sobre lo mismo no se cruzan. La única que se aparta es borrar una carpeta recién vaciada,
///   que espera a que Apple lo sepa mientras salen las demás: sobre una carpeta borrada ya no se pide nada.
/// - Lo que aún no se ha confirmado, o se acaba de confirmar, lo protege el diario de `LibraryStore`
///   de una sincronización que todavía no lo sepa.
///
/// Si se puede editar lo dice un interruptor, que se mira en cada orden: se enciende y se apaga con la app
/// abierta. Apagado, no hace nada: ni cambia la base de datos ni toca la red. Lo que ya se había pedido al
/// apagarlo se termina de enviar, porque el usuario lo vio hecho.
@MainActor
final class LibraryEditor {
#if !PRESTO_PUBLICA
    /// Variable de entorno que enciende (`1`) o apaga (`0`) las escrituras.
    static let environmentKey = "PRESTO_ALLOW_LIBRARY_WRITES"
    /// Modos en los que la app se maneja sola (capturas, mediciones, pruebas): ahí nadie ha
    /// pedido cambiar nada en la cuenta. Una prueba busca en el código los que la app reconoce: si
    /// se añade uno y no está aquí, falla.
    static let unattendedModes = [
        "PRESTO_SNAPSHOT", "PRESTO_MEASURE", "PRESTO_PLAYBACK_CHECK", "PRESTO_EDIT_CHECK", "PRESTO_API_PROBE", "PRESTO_MOTION_CHECK",
        "PRESTO_VIDEO_CHECK", "PRESTO_QUEUE_CHECK", "PRESTO_UPDATE_CHECK", "PRESTO_PROFILE", "PRESTO_SELFTEST",
    ]
#endif
    /// La edición viene encendida desde que se probó contra una cuenta real.
    /// `PRESTO_ALLOW_LIBRARY_WRITES=0` la apaga. En los modos automáticos viene apagada y solo la
    /// enciende un `1` expreso.
    ///
    /// En la compilación de publicación no hay modos automáticos ni variable: decide solo el ajuste del usuario.
    static func writesAllowed(_ environment: [String: String]) -> Bool {
#if PRESTO_PUBLICA
        true
#else
        switch environment[environmentKey] {
        case "1": true
        case "0": false
        default: !unattendedModes.contains { environment[$0]?.isEmpty == false }
        }
#endif
    }

    /// El interruptor de Ajustes, fijado si lo decide quien abre la app.
    static func editing(_ environment: [String: String], defaults: UserDefaults = .standard) -> SwitchSetting {
        SwitchSetting(key: SwitchSetting.libraryEditingKey, lock: lock(environment), defaults: defaults)
    }

    /// Lo mismo que decide `writesAllowed`, y además por qué. `nil`: decide el usuario.
    private static func lock(_ environment: [String: String]) -> SwitchSetting.Lock? {
#if PRESTO_PUBLICA
        nil
#else
        let isAllowed = writesAllowed(environment)
        if ["0", "1"].contains(environment[environmentKey]) { return .variable(environmentKey, isOn: isAllowed) }
        return isAllowed ? nil : .unattended
#endif
    }

    /// Una orden pendiente de enviar.
    private struct Order {
        var tokens: [LibraryEditToken]
        /// Sobre qué actúa: si falla la orden que lo crea, caen las que venían detrás.
        var subject: String
        /// Lo demás que tiene que existir, como la carpeta en la que se mete algo.
        var needs: Set<String> = []
        var creates = false
        var epoch: Int
        var changes: Set<LibraryChange>
        var failure: String
        /// Lo que se dice si no se sabe qué ha hecho Apple con ella.
        var unconfirmed: String
        /// De qué cambia la valoración, si es una de esas órdenes.
        var favorite: Favorite?
        /// La que va delante y hay que deshacer si esta no sale.
        var first: FirstHalf?
        /// Lo que se le dice a VoiceOver cuando Apple la acepta.
        var spoken: LibraryNotice?
        /// Lo que hay que deshacer fuera de la biblioteca local.
        var undone: (@MainActor () -> Void)?
        /// De qué orden para varias canciones es parte: de todas ellas se avisa una vez.
        var batch: UUID?
        /// Las canciones que lleva, si son parte de las que van seguidas a una misma playlist.
        var part: (series: Series, count: Int)?
        /// Cuántas veces ha esperado ya a que Apple se entere de otro cambio.
        var waits = 0
        /// Envía la orden. Devuelve el cambio con los identificadores de Apple, si los ha dado.
        var send: @MainActor () async throws -> LibraryLocalChange?
    }

    /// Muchas canciones para una playlist, en varias órdenes. Si una no sale, las que van detrás tampoco: la playlist se
    /// quedaría con un hueco en medio, y así está hasta donde se dice.
    @MainActor
    final class Series {
        let total: Int
        fileprivate(set) var added = 0
        fileprivate(set) var isStopped = false

        init(total: Int) { self.total = total }

        /// Hasta dónde ha llegado. `nil` si no ha entrado ninguna o eran todas de una vez: entonces vale lo que se dice siempre.
        fileprivate func progress(_ key: String) -> String? {
            let count = { (number: Int) in number.formatted(.number.locale(Locale(identifier: Strings.language))) }
            return added > 0 ? String(format: Strings.text(key), count(added), count(total)) : nil
        }
    }

    struct Favorite {
        var kind: LibraryFavoriteKind
        var item: LibraryItemKey
        /// La propia orden, si lo que hace es quitar una de las dos marcas.
        var clears: FirstHalf?

        var subject: String { "favorite:\(kind.rawValue):\(item.catalogID ?? item.id)" }
    }

    private enum Outcome { case accepted, refused, inDoubt, postponed }

    /// Lo que Apple ya ha contestado y aún no se ha llevado a la biblioteca.
    private struct Answers {
        /// Los aceptados que no se han podido apuntar en el acto.
        var confirmed: Set<LibraryEditToken> = []
        var replaced: [LibraryEditToken: LibraryLocalChange] = [:]
        var reverted: Set<LibraryEditToken> = []
        var changes: Set<LibraryChange> = []
        /// Los favoritos que se deshacen.
        var favorites: [Favorite] = []

        mutating func add(_ later: Answers) {
            confirmed.formUnion(later.confirmed)
            replaced.merge(later.replaced) { $1 }
            reverted.formUnion(later.reverted)
            changes.formUnion(later.changes)
            favorites += later.favorites
        }
    }

    struct NotYetInLibrary: Error {}

    /// La orden salió y no se sabe qué ha hecho Apple con ella.
    struct Unconfirmed: Error {
        /// Apple ha contestado, con un fallo suyo. Si no, se cortó antes.
        var wasAnswered = false
    }

    /// No se ha hecho, y esto es lo que hay que decir.
    struct Refused: Error {
        var message: String
    }

    /// Aún no se puede hacer: Apple no se ha enterado de otro cambio. Se prueba más tarde, sin parar a las demás.
    struct TryLater: Error {
        /// Lo que hay que decir si se acaba la espera.
        var message: String
        /// Lo que falta lo tiene que hacer otra orden que también espera: su tiempo no cuenta para esta.
        var isBehindAnother = false
    }

    let editing: SwitchSetting
    /// Se puede observar: quien lo lee al pintarse se entera de los cambios.
    var isEnabled: Bool { editing.isOn }
    let store: LibraryStore
    private static let logger = Logger(subsystem: "app.presto.Presto", category: "Library")
    let transport: any LibraryWriteTransport
    let library: LibraryService
    /// Los videoclips no están en la biblioteca local: lo que se hace con ellos se apunta aquí.
    let videos: LibraryVideos

    private var queue: [Order] = []
    private var worker: Task<Void, Never>?
    /// Las que esperan para volver a la cola, y sobre qué actúan.
    private var postponed: [UUID: (subject: String, wait: Task<Void, Never>)] = [:]
    /// Si la base local no se deja escribir se queda aquí, y se repite antes de la siguiente orden y en cada
    /// vuelta de la sincronización: mientras tanto se seguiría viendo un cambio que Apple ha rechazado.
    private var answers: Answers?
    /// Cada cuánto se lleva a la biblioteca lo que va contestando Apple mientras queden órdenes por enviar.
    private let window: Duration
    /// Las órdenes para varias canciones que aún se están repartiendo.
    private var batches: [UUID: Task<Void, Never>] = [:]
    /// Las órdenes pedidas que aún no se han aplicado en local, una detrás de otra: la última.
    private var turn: Task<Void, Never>?
    private var turns = 0
    /// Lo que se iba a crear y no se ha creado, por orden.
    private var fallen: [String] = []
    /// Lo que ya se ha dicho de cada una.
    private var told: [UUID: Set<String>] = [:]
    /// Lo último que se ha pedido quitar de cada cosa, «Sugerir menos» o el favorito, hasta que se sepa si Apple lo acepta.
    private var clearings: [String: (half: FirstHalf, epoch: Int)] = [:]
    /// Identificadores de biblioteca que Apple ha dado al añadir, por `tipo:catálogo`.
    private var added: [String: String] = [:]
    let hub = NoticeHub()

    /// Qué partes de la biblioteca acaban de cambiar en local.
    var onChange: (@MainActor (Set<LibraryChange>) -> Void)?
    /// Lo mismo, al contestar Apple a una orden. Nadie está esperando a verlo: se puede leer sin prisa.
    var onAnswer: (@MainActor (Set<LibraryChange>) -> Void)?
    /// Lo fijado, en su orden y tal como se ve. `nil` si aún no se sabe: entonces no se puede fijar nada.
    var pinned: @MainActor () -> [String]? = { nil }
    /// Cuánto se espera, cada vez, a que las listas de Apple se enteren de un cambio.
    let patience: [Duration]
    let sleep: @Sendable (Duration) async throws -> Void
    /// Los órdenes que Presto ha quitado o puesto hace poco: uno de estos en Apple no es un cambio de otro dispositivo.
    var recentOrders: [RecentOrder] = []
    let now: () -> Date
    /// Un favorito ha cambiado en local, o Apple lo ha aceptado o rechazado.
    var onFavoriteChange: (@MainActor (LibraryFavoriteKind, LibraryItemKey) -> Void)?

    init(
        library: LibraryService, transport: some LibraryWriteTransport, editing: SwitchSetting, window: Duration = .seconds(1),
        patience: [Duration] = [.seconds(2), .seconds(3), .seconds(5), .seconds(10)], now: @escaping () -> Date = Date.init,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        videos = LibraryVideos(now: now)
        self.now = now
        self.patience = patience
        self.sleep = sleep
        self.library = library
        store = library.store
        self.transport = transport
        self.editing = editing
        self.window = window
        library.beforeSync = { [weak self] in await self?.deliver() }
    }

    /// Espera a que no quede nada por enviar.
    func idle() async {
        while let pending = turn ?? batches.values.first ?? worker ?? postponed.values.first?.wait { await pending.value }
    }

    /// Si queda algo por guardar o por enviar.
    var isBusy: Bool { turn != nil || !batches.isEmpty || worker != nil || !postponed.isEmpty }

    /// Lo mismo que `idle()`, sin esperar más de un tiempo.
    func idle(atMost limit: Duration) async {
        let (ended, end) = AsyncStream<Void>.makeStream()
        let waits = [Task { await self.idle(); end.finish() }, Task { try? await Task.sleep(for: limit); end.finish() }]
        for await _ in ended {}
        waits.forEach { $0.cancel() }
    }

    // MARK: Una detrás de otra

    /// Da una orden sin esperarla. Se atiende cuando acaben de aplicarse las anteriores.
    func submit(_ work: @escaping @MainActor (LibraryEditor) async -> Void) {
        let previous = turn
        turns += 1
        turn = Task(priority: .userInitiated) { [turns] in
            await previous?.value
            await work(self)
            if self.turns == turns { turn = nil }
        }
    }

    private func inTurn<T: Sendable>(_ work: @escaping @MainActor (LibraryEditor) async -> T) async -> T {
        await withCheckedContinuation { continuation in submit { continuation.resume(returning: await work($0)) } }
    }

    /// Espera a que esté aplicado en local todo lo pedido. No espera a Apple.
    func applied() async {
        while let turn { await turn.value }
    }

    func notices() -> AsyncStream<LibraryNotice> { hub.notices() }

    func notify(_ message: String, batch: UUID? = nil) { tell(LibraryNotice(message: message), batch: batch ?? EditBatch.current?.id) }

    /// Lo mismo de cada canción de una orden para varias se dice una sola vez.
    private func tell(_ notice: LibraryNotice, batch: UUID?) {
        if let batch, !told[batch, default: []].insert(notice.message).inserted { return }
        hub.send(notice)
    }

    // MARK: Varias canciones a la vez

    /// Cuántas canciones se atienden de una vez. Entre tanda y tanda se atienden las demás órdenes.
    static let batchSize = 10

    /// Da órdenes para muchas canciones por tandas: la primera antes de volver, para que se vea cuanto antes,
    /// y las demás, cada una en su turno. No es otra forma de escribir: `work` da las órdenes de
    /// siempre, y si entretanto se apaga la edición o cambia la cuenta no se dan más.
    ///
    /// Las páginas abiertas se releen enteras con cada cambio (20 ms con 3.000 canciones): aquí, una vez
    /// tras la primera tanda y otra al final, y no una por canción.
    func inBatches<Element: Sendable>(of size: Int = batchSize, _ elements: [Element], _ work: @escaping @MainActor (LibraryEditor, ArraySlice<Element>) async -> Void) async {
        guard isEnabled, !elements.isEmpty, let epoch = try? store.epoch() else { return }
        let id = UUID()
        report(await gather(id) { await work(self, elements.prefix(size)) })
        guard elements.count > size else { return forgetTold() }
        batches[id] = Task { [weak self] in
            var changes: Set<LibraryChange> = []
            for start in stride(from: size, to: elements.count, by: size) {
                let more: Set<LibraryChange>? = await self?.inTurn { editor in
                    guard editor.isEnabled, (try? editor.store.epoch()) == epoch else { return nil }
                    return await editor.gather(id) { await work(editor, elements[start..<min(start + size, elements.count)]) }
                } ?? nil
                guard let more else { break }
                changes.formUnion(more)
            }
            guard let self else { return }
            batches[id] = nil
            report(changes)
            forgetTold()
        }
    }

    /// Con todo enviado, lo próximo que se pida se vuelve a decir.
    private func forgetTold() {
        if batches.isEmpty, worker == nil { told = [:] }
    }

    /// Lo que cambia mientras se hace, sin avisar todavía a nadie.
    private func gather(_ id: UUID, _ work: @MainActor () async -> Void) async -> Set<LibraryChange> {
        let batch = EditBatch(id: id)
        await EditBatch.$current.withValue(batch) { await work() }
        return batch.changes
    }

    private func report(_ changes: Set<LibraryChange>) {
        if !changes.isEmpty { changed(changes) }
    }

    // MARK: Canciones, álbumes y playlists en la biblioteca

    func add(_ song: LibrarySongRecord) async {
        guard isEnabled, let catalogID = song.catalogID else { return }
        guard (try? store.membership(ofSong: .init(id: song.id, catalogID: catalogID))) == nil else { return }
        await enqueue([.addSong(song)], subject: "song:\(catalogID)", creates: true, changes: [.songs], failure: "edit.add", spoken: .libraryChanged(added: true)) { editor in
            guard let id = try await editor.addToLibrary(.songs, catalogID: catalogID) else { return nil }
            var real = song
            real.id = id
            real.playParameters = LibraryPlayParameters(id: id, kind: song.playParameters?.kind ?? "song", isLibrary: true, catalogID: catalogID)
            return .addSong(real)
        }
    }

    func add(_ album: LibraryAlbumRecord, songs: [LibrarySongRecord]) async {
        guard isEnabled, let catalogID = album.catalogID else { return }
        guard (try? store.membership(ofAlbum: .init(id: album.id, catalogID: catalogID))) == nil else { return }
        await enqueue([.addAlbum(album, songs: songs)], subject: "album:\(catalogID)", creates: true, changes: [.albums, .songs], failure: "edit.add", spoken: .libraryChanged(added: true)) { editor in
            guard let id = try await editor.addToLibrary(.albums, catalogID: catalogID) else { return nil }
            var real = album
            real.id = id
            real.playParameters = LibraryPlayParameters(id: id, kind: "album", isLibrary: true, catalogID: catalogID)
            return .addAlbum(real, songs: songs)
        }
    }

    /// Una playlist del catálogo.
    func add(_ playlist: LibraryPlaylistRecord) async {
        guard isEnabled, let catalogID = playlist.catalogID else { return }
        guard (try? store.membership(ofPlaylist: .init(id: playlist.id, catalogID: catalogID))) == nil else { return }
        await enqueue([.addPlaylist(playlist, isNew: false)], subject: "playlist:\(catalogID)", creates: true, changes: [.playlists], failure: "edit.add", spoken: .libraryChanged(added: true)) { editor in
            guard let id = try await editor.addToLibrary(.playlists, catalogID: catalogID) else { return nil }
            var real = playlist
            real.id = id
            real.playParameters = LibraryPlayParameters(id: id, kind: "playlist", isLibrary: true, catalogID: catalogID)
            return .addPlaylist(real, isNew: false)
        }
    }

    func removeSong(_ item: LibraryItemKey) async {
        guard isEnabled, let member = try? store.membership(ofSong: item) else { return }
        await remove(.songs, member, prefix: MusicID.song, subject: "song", change: .removeSong(.init(id: member.id, catalogID: member.catalogID)), changes: [.songs])
    }

    func removeAlbum(_ item: LibraryItemKey) async {
        guard isEnabled, let member = try? store.membership(ofAlbum: item) else { return }
        await remove(.albums, member, prefix: MusicID.album, subject: "album", change: .removeAlbum(.init(id: member.id, catalogID: member.catalogID)), changes: [.albums, .songs])
    }

    /// Quitar de la biblioteca una playlist propia es borrarla.
    func removePlaylist(_ item: LibraryItemKey) async {
        guard isEnabled, let member = try? store.membership(ofPlaylist: .init(id: store.canonicalPlaylistID(item.id), catalogID: item.catalogID)) else { return }
        await remove(.playlists, member, prefix: MusicID.playlist, subject: "playlist", change: .removePlaylist(.init(id: member.id, catalogID: member.catalogID)), changes: [.playlists, .playlist(id: member.id)])
    }

    /// - Parameter prefix: por dónde empiezan los identificadores de biblioteca de este tipo.
    private func remove(_ type: LibraryItemType, _ member: LibraryMembership, prefix: String, subject: String, change: LibraryLocalChange, changes: Set<LibraryChange>) async {
        let key = member.catalogID ?? member.id
        await enqueue([change], subject: "\(subject):\(key)", changes: changes, failure: "edit.remove", spoken: .libraryChanged(added: false)) { editor in
            let id = try await editor.libraryID(type, id: member.id, catalogID: member.catalogID, prefix: prefix)
            try await editor.deleteFromLibrary(type, id: id)
            editor.forgetAdded(type, key)
            return nil
        }
    }

    func addToLibrary(_ type: LibraryItemType, catalogID: String) async throws -> String? {
        let request = APIWriteRequest.addToLibrary(type, catalogIDs: [catalogID])
        let data = try await write(request)
        // Apple puede contestar sin cuerpo: entonces el identificador llega con la sincronización.
        let id = (try? request.decode(data))?.data.first { $0.type == "library-\(type.rawValue)" }?.id
        added["\(type.rawValue):\(catalogID)"] = id
        return id
    }

    /// Lo que Apple dijo al añadirlo ya no vale: se ha quitado.
    func forgetAdded(_ type: LibraryItemType, _ key: String) { added["\(type.rawValue):\(key)"] = nil }

    /// El identificador de biblioteca, preguntándoselo a Apple si hace falta.
    func libraryID(_ type: LibraryItemType, id: String?, catalogID: String?, prefix: String) async throws -> String {
        if let id {
            let id = type == .playlists ? store.canonicalPlaylistID(id) : id
            if id.hasPrefix(prefix) { return id }
        }
        guard let catalogID else { throw NotYetInLibrary() }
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

    func setFavorite(_ kind: LibraryFavoriteKind, _ item: LibraryItemKey, _ isFavorite: Bool) async {
        guard isEnabled, (try? store.isFavorite(kind, item)) != isFavorite else { return }
        let type = kind.itemType, batch = EditBatch.current?.id ?? UUID()
        var rated = Favorite(kind: kind, item: item)
        let first = isFavorite ? await clearSuggestLess(kind, item, batch: batch, failure: "edit.favorite") : nil
        let earlier = isFavorite && first == nil ? clearing(rated, isLess: true) : nil
        let half = isFavorite ? nil : FirstHalf(rated, isLess: false)
        rated.clears = half
        await enqueue(
            [.setFavorite(kind, item, isFavorite)], subject: rated.subject, changes: [], failure: "edit.favorite",
            favorite: rated, after: first, spoken: .favoriteChanged(isFavorite), batch: batch
        ) { editor in
            try (first ?? earlier)?.check()
            let id = item.catalogID ?? editor.store.canonicalPlaylistID(item.id)
            guard !id.hasPrefix(MusicID.local) else { throw NotYetInLibrary() }
            let isLibraryID = item.catalogID == nil
            try await editor.write(isFavorite
                ? .addFavorite(type, id: id, isLibraryID: isLibraryID)
                : .removeFavorite(type, id: id, isLibraryID: isLibraryID))
            half?.accept()
            return nil
        }
    }

    /// Lo que ya se había pedido quitar y Apple aún no ha aceptado, o acaba de rechazar. La marca contraria va detrás: si eso
    /// no sale, tampoco ella, que en Apple quedarían las dos.
    func clearing(_ rated: Favorite, isLess: Bool) -> FirstHalf? {
        guard let found = clearings[Self.clearingKey(rated, isLess: isLess)], found.epoch == (try? store.epoch()) else { return nil }
        return found.half
    }

    private static func clearingKey(_ rated: Favorite, isLess: Bool) -> String { "\(isLess):\(rated.subject)" }

    /// Ya se sabe cómo ha quedado, y la base local lo dice.
    private func settled(_ favorite: Favorite) {
        guard let half = favorite.clears else { return }
        let key = Self.clearingKey(favorite, isLess: half.isLess)
        if clearings[key]?.half === half { clearings[key] = nil }
    }

    // MARK: Playlists

    /// Canción que se mete en una playlist: cómo se guarda y cómo se le nombra a Apple.
    struct Track: Sendable {
        var song: LibrarySongRecord
        var reference: TrackReference
    }

    /// Devuelve el identificador provisional, con el que ya se le pueden meter más canciones.
    @discardableResult
    func createPlaylist(name: String, tracks: [Track] = [], of series: Series? = nil, date: Date = Date()) async -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEnabled, !name.isEmpty else { return nil }
        let id = MusicID.local + UUID().uuidString
        let record = LibraryPlaylistRecord(
            id: id, name: name, canEdit: true, dateAdded: date,
            playParameters: LibraryPlayParameters(id: id, kind: "playlist", isLibrary: true)
        )
        var changes: [LibraryLocalChange] = [.addPlaylist(record, isNew: true)]
        if !tracks.isEmpty { changes.append(.addTracks(playlist: id, Self.additions(tracks) { _ in 0 })) }
        await enqueue(changes, subject: "playlist:\(id)", creates: true, changes: [.playlists, .playlist(id: id)], failure: "edit.createPlaylist", spoken: .playlistCreated(name), part: series.map { ($0, tracks.count) }) { editor in
            let request = APIWriteRequest.createPlaylist(name: name, tracks: tracks.map(\.reference))
            let data = try await editor.write(request)
            guard let real = (try? request.decode(data))?.data.first?.id else {
                // Se ha creado, pero sin decir cuál es: se quita la provisional y la traerá la
                // sincronización.
                throw CreatedWithoutID()
            }
            try await editor.store.renameEditedPlaylist(from: id, to: real)
            editor.changed([.playlists, .playlist(id: id), .playlist(id: real)])
            return nil
        }
        return id
    }

    struct CreatedWithoutID: Error {}

    func renamePlaylist(id: String, to name: String) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = store.canonicalPlaylistID(id)
        guard isEnabled, !name.isEmpty, let playlist = try? store.playlist(id: id), playlist.canEdit, playlist.name != name else { return }
        await enqueue([.renamePlaylist(id: id, name: name)], subject: "playlist:\(id)", changes: [.playlists, .playlist(id: id)], failure: "edit.rename", spoken: .playlistRenamed(name)) { editor in
            try await editor.write(.renamePlaylist(id: try editor.existingPlaylist(id), name: name))
            return nil
        }
    }

    /// - Parameters:
    ///   - series: las demás que van con estas, si no caben en una petición.
    ///   - isLast: no vienen más: es cuando se dice que están añadidas.
    func addTracks(_ tracks: [Track], toPlaylist id: String, of series: Series? = nil, isLast: Bool = true) async {
        let id = store.canonicalPlaylistID(id)
        guard isEnabled, !tracks.isEmpty, let playlist = try? store.playlist(id: id), playlist.canEdit else { return }
        let additions = Self.additions(tracks) { (try? store.copies(of: .init(id: $0.id, catalogID: $0.catalogID), inPlaylist: id)) ?? 0 }
        await enqueue([.addTracks(playlist: id, additions)], subject: "playlist:\(id)", changes: [.playlists, .playlist(id: id)], failure: "edit.addTracks", spoken: isLast ? .playlistChanged(playlist.name, added: true) : nil, part: series.map { ($0, tracks.count) }) { editor in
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
    func removeTrack(_ track: Track, fromPlaylist id: String) async {
        let id = store.canonicalPlaylistID(id)
        guard isEnabled, let playlist = try? store.playlist(id: id), playlist.canEdit else { return }
        let item = LibraryItemKey(id: track.song.id, catalogID: track.song.catalogID)
        guard let copies = try? store.copies(of: item, inPlaylist: id), copies > 0 else { return }
        guard copies == 1 else { return notify(Strings.text("edit.repeated")) }
        await enqueue([.removeTrack(playlist: id, item)], subject: "playlist:\(id)", changes: [.playlists, .playlist(id: id)], failure: "edit.removeTrack", spoken: .playlistChanged(playlist.name, added: false)) { editor in
            let real = try editor.existingPlaylist(id)
            try await editor.delete(.removeTrack(fromPlaylist: real, track.reference)) {
                // Una que no está en la biblioteca se quita por su número de catálogo, y Apple la enseña como `a.<número>`.
                try await editor.appleTracks(ofPlaylist: real)?.contains { $0.reference.id == item.id || $0.identity == item.catalogID } == false
            }
            return nil
        }
    }

    /// El identificador de Apple de una playlist o de una carpeta.
    func existingPlaylist(_ id: String) throws -> String {
        let real = store.canonicalPlaylistID(id)
        guard !real.hasPrefix(MusicID.local) else { throw NotYetInLibrary() }
        return real
    }

    // MARK: Cola

    func changed(_ changes: Set<LibraryChange>) {
        if let batch = EditBatch.current {
            batch.changes.formUnion(changes)
            return
        }
        library.revision.bump()
        onChange?(changes)
    }

    /// Lo que ha cambiado la biblioteca hasta ahora.
    var revision: LibraryRevision { library.revision }

    /// - Parameters:
    ///   - needs: sobre qué otras cosas tiene que haberse hecho algo antes: si no se llegan a crear, esta cae también.
    ///   - unconfirmed: lo que se dice si no contesta y puede haberla hecho.
    ///   - first: la orden que va delante y que hay que deshacer si esta no sale.
    ///   - spoken: lo que se dice al aceptarla Apple.
    ///   - undone: qué deshacer, además de `local`, si no la acepta.
    ///   - batch: de qué orden es parte. Sin decirlo, de la que se está atendiendo.
    ///   - part: las canciones que lleva de las que van seguidas a una playlist.
    func enqueue(
        _ local: [LibraryLocalChange], subject: String, needs: Set<String> = [], creates: Bool = false, changes: Set<LibraryChange>, failure: String,
        unconfirmed: String = "edit.unconfirmed", favorite: Favorite? = nil, after first: FirstHalf? = nil, spoken: LibraryNotice? = nil, undone: (@MainActor () -> Void)? = nil, batch: UUID? = nil,
        part: (series: Series, count: Int)? = nil, send: @escaping @MainActor (LibraryEditor) async throws -> LibraryLocalChange?
    ) async {
        let interval = Metrics.begin("library.edit", subject.prefix { $0 != ":" }.description)
        let fallenBefore = fallen.count
        do {
            // Con lo que se acaba de mirar para decidirla: si al ir a guardarla la cuenta es otra, no se guarda.
            let epoch = try store.epoch()
            let tokens = local.isEmpty ? [] : try await store.applyEdits(local, ifEpoch: epoch)
            // Mientras se guardaba ha fallado lo que tenía que existir antes: cae con ello.
            if part?.series.isStopped == true || !needs.union([subject]).isDisjoint(with: fallen[fallenBefore...]) {
                if creates { fallen.append(subject) }
                answer {
                    $0.reverted.formUnion(tokens)
                    $0.changes.formUnion(changes)
                    if let favorite { $0.favorites.append(favorite) }
                }
                undone?()
                interval.end("fallen")
                return startSending()
            }
            queue.append(Order(
                tokens: tokens, subject: subject, needs: needs, creates: creates, epoch: epoch, changes: changes, failure: failure, unconfirmed: unconfirmed, favorite: favorite, first: first,
                spoken: spoken, undone: undone, batch: batch ?? EditBatch.current?.id, part: part
            ) { [unowned self] in
                try await send(self)
            })
            if let favorite, let half = favorite.clears { clearings[Self.clearingKey(favorite, isLess: half.isLess)] = (half, epoch) }
        } catch StoreError.libraryChangedOwner {
            // Era de otra cuenta: no hay nada que hacer ni a quién avisar.
            interval.end("another account")
            undone?()
            return
        } catch {
            Self.logger.error("No se ha podido aplicar un cambio en la base local: \(error)")
            interval.end("error")
            undone?()
            return notify(Strings.text(failure))
        }
        if !changes.isEmpty { changed(changes) }
        if let favorite { onFavoriteChange?(favorite.kind, favorite.item) }
        interval.end()
        startSending()
    }

    private func startSending() {
        guard worker == nil else { return }
        // Envía las de todos: lo que diga no es de la tanda que se esté atendiendo ahora.
        EditBatch.$current.withValue(nil) { worker = Task { [weak self] in await self?.drain() } }
    }

    /// Si una orden sobre esto está por enviar, sin contar la que se está enviando.
    func isPending(_ subject: String) -> Bool {
        queue.contains { $0.subject == subject } || postponed.values.contains { $0.subject == subject }
    }

    /// Devuelve una orden a la cola pasado un rato. `false`: ya ha esperado todo lo que podía.
    private func postpone(_ order: Order, isBehindAnother: Bool) -> Bool {
        guard patience.indices.contains(order.waits) else { return false }
        let id = UUID(), wait = patience[order.waits]
        var order = order
        if !isBehindAnother { order.waits += 1 }
        postponed[id] = (order.subject, Task { [weak self, sleep, order] in
            try? await sleep(wait)
            guard let self else { return }
            postponed[id] = nil
            queue.append(order)
            startSending()
        })
        return true
    }

    /// Todas las escrituras salen por aquí, que es donde se decide qué quiere decir cada fallo.
    @discardableResult
    func write<Response>(_ request: APIWriteRequest<Response>) async throws -> Data {
        do {
            return try await transport.send(request)
        } catch MusicAPIError.http(status: 404, _) where request.method == .delete {
            // Ya no estaba: lo han quitado en otro dispositivo, y es lo que se quería.
            return Data()
        } catch where Self.mayHaveArrived(error) {
            var wasAnswered = false
            if case MusicAPIError.http = error { wasAnswered = true }
            throw Unconfirmed(wasAnswered: wasAnswered)
        }
    }

    /// Borra algo. Si no existe, Apple no contesta 404 sino 500, lo mismo que cuando falla de verdad: antes de
    /// darlo por fallido se mira si sigue ahí. Si no está, o ya lo habían quitado o lo acaba de quitar esta orden.
    func delete(_ request: APIWriteRequest<NoContent>, isGone: @MainActor () async throws -> Bool) async throws {
        do {
            try await write(request)
        } catch let failure as Unconfirmed where failure.wasAnswered {
            guard (try? await isGone()) == true else { throw failure }
            Metrics.event("library.edit", "alreadyGone")
        }
    }

    func deleteFromLibrary(_ type: LibraryItemType, id: String) async throws {
        try await delete(.removeFromLibrary(type, id: id)) { try await self.isGone(.libraryPresence(type, id: id)) }
    }

    /// Lo borrado contesta 404, o 200 sin nombre.
    func isGone(_ request: APIRequest<LibraryPresence>) async throws -> Bool {
        do {
            return try await !request.decode(transport.data(for: request)).exists
        } catch MusicAPIError.http(status: 404, _) {
            return true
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
        // Lo que no se pudo guardar la última vez.
        await deliver()
        var succeeded = false, isInDoubt = false
        var delivered = ContinuousClock.now
        repeat {
            while !queue.isEmpty {
                switch await send(queue.removeFirst()) {
                case .accepted: succeeded = true
                case .inDoubt: isInDoubt = true
                case .refused, .postponed: break
                }
                guard delivered.duration(to: .now) >= window else { continue }
                await deliver()
                delivered = .now
            }
            await deliver()
        } while !queue.isEmpty
        worker = nil
        forgetTold()
        if succeeded || isInDoubt { library.syncSoon() }
        // Sus listas tardan en enterarse: si ahora no está, se mira otra vez.
        if isInDoubt { library.syncSoon(after: .seconds(20)) }
    }

    /// Si la biblioteca sigue siendo la misma que cuando se pidió. Si no se puede leer, se da por buena.
    private func isCurrent(_ order: Order) -> Bool {
        guard let epoch = try? store.epoch() else { return true }
        return epoch == order.epoch
    }

    /// Envía una orden.
    private func send(_ order: Order) async -> Outcome {
        // La biblioteca se ha vaciado o es de otra cuenta: la orden ya no tiene sentido.
        guard isCurrent(order) else { return .refused }
        do {
            // Antes de escribir se comprueba de quién es la cuenta.
            try await library.verifyAccount()
            guard isCurrent(order) else { return .refused }
            let replacement = try await order.send()
            if let part = order.part { part.series.added += part.count }
            // Un favorito aceptado sale del diario. Si queda por deshacer uno de antes, deshacerlo después
            // se lo llevaría por delante.
            if order.favorite != nil { await deliver() }
            guard isCurrent(order) else { return .refused }
            let mustWait = order.favorite != nil && answers != nil
            for (index, token) in order.tokens.enumerated() {
                if index == 0, let replacement {
                    answer {
                        $0.replaced[token] = replacement
                        $0.changes.formUnion(order.changes)
                    }
                } else {
                    let isKept = mustWait ? false : (try? await store.confirmEdit(token)) != nil
                    if !isKept { answer { $0.confirmed.insert(token) } }
                }
            }
            if order.changes.contains(.pins) { onAnswer?([.pins]) }
            if let favorite = order.favorite {
                settled(favorite)
                onFavoriteChange?(favorite.kind, favorite.item)
            }
            // Hasta ahora podía deshacerse: decirlo al pulsar era mentir si Apple no lo aceptaba.
            if let spoken = order.spoken { tell(spoken, batch: order.batch) }
            return .accepted
        } catch _ where !isCurrent(order) {
            // Era de otra cuenta: no hay nada que deshacer ni a quién avisar.
            return .refused
        } catch is FirstHalf.Refused {
            // Ya se ha avisado de la primera, y de las dos se dice una sola cosa.
            undo(order)
            return .refused
        } catch is CreatedWithoutID {
            // Está creada con las primeras, pero sin saber cuál es no se le pueden meter las demás.
            if let part = order.part { part.series.added += part.count }
            let isShort = order.part.map { $0.series.added < $0.series.total } ?? false
            if undo(order) || isShort { notify(progress(of: order) ?? Strings.text("edit.notYet"), batch: order.batch) }
            return .accepted
        } catch let later as TryLater {
            if postpone(order, isBehindAnother: later.isBehindAnother) { return .postponed }
            library.syncSoon()
            undo(order)
            notify(later.message, batch: order.batch)
            return .refused
        } catch let refusal as Refused {
            undo(order)
            notify(refusal.message, batch: order.batch)
            return .refused
        } catch is PinLimitReached {
            undo(order)
            notify(Strings.text("edit.pinLimit"), batch: order.batch)
            return .refused
        } catch is Unconfirmed {
            // Se deshace, y si Apple lo hizo lo traerá la sincronización. Decir solo que ha fallado
            // invita a repetirlo, y entonces quedan dos playlists o las canciones dos veces.
            undo(order)
            if await !putBackFirst(of: order, isInDoubt: true, saying: Strings.text(order.failure)) { notify(progress(of: order, "edit.addedUnconfirmed") ?? Strings.text(order.unconfirmed), batch: order.batch) }
            return .inDoubt
        } catch {
            undo(order)
            let reason = error is NotYetInLibrary ? Strings.text("edit.notYet") : ErrorText.describe(error)
            let message = "\(progress(of: order) ?? Strings.text(order.failure)) \(reason)"
            if await !putBackFirst(of: order, isInDoubt: false, saying: message) { notify(message, batch: order.batch) }
            return .refused
        }
    }

    private func progress(of order: Order, _ key: String = "edit.addedPartly") -> String? { order.part?.series.progress(key) }

    /// De dos órdenes seguidas ha salido la primera y no la segunda: pide que se deshaga. Devuelve si lo ha pedido;
    /// entonces lo que haya que decir va con ello.
    private func putBackFirst(of order: Order, isInDoubt: Bool, saying message: String) async -> Bool {
        // Con otra orden detrás sobre la misma canción, el usuario ya ha decidido otra cosa.
        guard let first = order.first, first.isAccepted, !queue.contains(where: { $0.subject == order.subject }) else { return false }
        await first.putBack(in: self, isInDoubt: isInDoubt, saying: LibraryNotice(message: message), batch: order.batch)
        return true
    }

    /// Apunta que hay que deshacer una orden y, si era la que creaba algo o parte de una serie, las que venían detrás.
    /// Devuelve si ha caído alguna de estas.
    @discardableResult
    private func undo(_ order: Order) -> Bool {
        var fallen = [order]
        // Lo que no se crea no puede llevar nada dentro: caen también, a su vez, las de lo que cae.
        var missing: Set<String> = order.creates ? [order.subject] : []
        func falls(_ order: Order) -> Bool { missing.contains(order.subject) || !missing.isDisjoint(with: order.needs) }
        while case let next = queue.filter(falls), !next.isEmpty {
            fallen += next
            // By the same rule that chose them: the ones of a music video have no tokens, and would stay here forever.
            queue.removeAll(where: falls)
            missing.formUnion(next.filter(\.creates).map(\.subject))
        }
        // Las que aún no se han pedido, tampoco: lo mira quien las reparte.
        if let series = order.part?.series {
            series.isStopped = true
            fallen += queue.filter { $0.part?.series === series }
            queue.removeAll { $0.part?.series === series }
        }
        self.fallen += missing
        answer {
            for order in fallen {
                $0.reverted.formUnion(order.tokens)
                $0.changes.formUnion(order.changes)
                if let favorite = order.favorite { $0.favorites.append(favorite) }
            }
        }
        for order in fallen { order.undone?() }
        return fallen.count > 1
    }

    // MARK: Lo que contesta Apple

    private func answer(_ add: (inout Answers) -> Void) {
        var new = answers ?? Answers()
        add(&new)
        answers = new
    }

    /// Lleva a la biblioteca lo contestado hasta ahora, todo junto. Deshacer un cambio, o ponerle el
    /// identificador de Apple, obliga a rehacer todos los pendientes: de uno en uno, trescientas canciones sin
    /// red eran veinte segundos de tirones. Junto, y fuera del hilo principal, es una vez.
    private func deliver() async {
        guard let ready = answers else { return }
        answers = nil
        do {
            try await store.settleEdits(confirmed: ready.confirmed, replaced: ready.replaced, reverted: ready.reverted)
        } catch {
            Self.logger.error("No se ha podido guardar en la base local lo que ha contestado Apple; se repetirá: \(error)")
            Metrics.event("library.edit", "unsaved")
            // Lo que haya llegado entretanto va detrás.
            var pending = ready
            if let answers { pending.add(answers) }
            answers = pending
            return
        }
        ready.favorites.forEach(settled)
        if !ready.changes.isEmpty {
            library.revision.bump()
            onAnswer?(ready.changes)
        }
        for (index, favorite) in ready.favorites.enumerated() {
            // Cada uno se lee del almacén.
            if index % Self.batchSize == Self.batchSize - 1 { await Task.yield() }
            onFavoriteChange?(favorite.kind, favorite.item)
        }
    }
}

/// Una orden para varias canciones, mientras se atiende una de sus tandas. Va con la tarea que la atiende y no en el
/// editor: aplicar cada cambio espera, y entretanto se contestan otras.
@MainActor
final class EditBatch {
    @TaskLocal nonisolated static var current: EditBatch?

    let id: UUID
    /// Lo que ha cambiado, para avisar una vez.
    var changes: Set<LibraryChange> = []

    init(id: UUID) { self.id = id }
}
