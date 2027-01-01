import Foundation
import MusicAPI
import PrestoUI
import Store

/// Cómo se llama un videoclip en la biblioteca (`i.…`) y en el catálogo. Basta con saber uno de los dos.
struct VideoKey: Hashable {
    var libraryID: String?
    var catalogID: String?

    init(libraryID: String? = nil, catalogID: String? = nil) {
        self.libraryID = libraryID
        self.catalogID = catalogID
    }

    init(_ row: TrackRow) {
        self.init(libraryID: row.id.hasPrefix(MusicID.song) ? row.id : nil, catalogID: MusicID.catalogNumber(row.id))
    }

    /// `nil` si la tarjeta no es la de un vídeo.
    init?(_ card: MediaCard) {
        guard case .video(let item) = card.playable else { return nil }
        self.init(libraryID: item.id.hasPrefix(MusicID.song) ? item.id : nil, catalogID: item.catalogID ?? MusicID.catalogNumber(item.id))
    }

    /// Lo que se sabe entre las dos.
    mutating func complete(with other: VideoKey) {
        libraryID = libraryID ?? other.libraryID
        catalogID = catalogID ?? other.catalogID
    }

    func matches(_ other: VideoKey) -> Bool {
        (libraryID != nil && libraryID == other.libraryID) || (catalogID != nil && catalogID == other.catalogID)
    }
}

/// Los videoclips que se han añadido o quitado desde Presto y que la lista de Apple aún puede no traer.
///
/// La biblioteca local no los guarda: su página se le pide a Apple cada vez. Esto es lo mismo que hace el
/// diario de `LibraryStore` con las canciones, pero encima de esa página: se ve en el acto, si Apple no lo
/// acepta se deshace, y una vez aceptado se sigue aplicando un rato, porque sus listas tardan en enterarse.
@MainActor
final class LibraryVideos {
    struct Edit {
        let id: UUID
        var key: VideoKey
        /// Lo que se enseña al añadirlo. `nil`: se ha quitado.
        var card: MediaCard?
        var confirmedAt: Date?
    }

    /// Los de su página, para encontrarlos sin recorrerla.
    struct Listed {
        /// Están todos: el que falta no está en la biblioteca.
        let isWhole: Bool
        private var known: [String: VideoKey] = [:]

        /// - Parameter state: `nil` si aún no se ha cargado nunca.
        init(_ state: PageState?) {
            isWhole = state?.content != nil && state?.isPartial == false
            guard case .grid(_, let cards) = state?.content else { return }
            for key in cards.lazy.compactMap(VideoKey.init) {
                for id in [key.libraryID, key.catalogID].compactMap(\.self) { known[id] = key }
            }
        }

        func find(_ key: VideoKey) -> VideoKey? { key.libraryID.flatMap { known[$0] } ?? key.catalogID.flatMap { known[$0] } }
    }

    /// Por orden: de lo que se haya hecho con un vídeo, vale lo último.
    private(set) var edits: [Edit] = []
    private let now: () -> Date
    /// La página de Apple. Si aún no la hay, la pide: así la próxima vez ya se sabe.
    var page: () -> PageState? = { nil }
    /// Ha cambiado algo de lo que se ve.
    var onChange: () -> Void = {}

    init(now: @escaping () -> Date = Date.init) { self.now = now }

    // MARK: Qué hay

    /// El vídeo, con lo que se sabe de él, y si está en la biblioteca.
    ///
    /// Tener un `i.…` no basta: también lo llevan las pistas de una playlist, que pueden no estar en ella. De esas, sin
    /// haber cargado su página, no se sabe (`nil`). De uno del catálogo se da por hecho que no está.
    ///
    /// - Parameters:
    ///   - isKnown: lo dice el sitio del que sale. Vale mientras no se haya cambiado desde Presto.
    ///   - page: los de su página. Quien pregunta por varios los lee una sola vez.
    func status(of key: VideoKey, isKnown: Bool, page: Listed? = nil) -> (key: VideoKey, isMember: Bool?) {
        let isInPlaylist = key.libraryID != nil, page = page ?? Listed(self.page())
        var key = key
        if let known = current.last(where: { $0.key.matches(key) })?.key { key.complete(with: known) }
        let listed = page.find(key)
        if let listed {
            key.complete(with: listed)
            // Para quitarlo vale el de su página, y no el que tenga en una playlist.
            key.libraryID = listed.libraryID ?? key.libraryID
        }
        if let last = current.last(where: { $0.key.matches(key) }) { return (key, last.card != nil) }
        if isKnown || listed != nil { return (key, true) }
        return (key, isInPlaylist && !page.isWhole ? nil : false)
    }

    /// Cómo se llama lo que quita esta orden, al ir a enviarla. Si se acaba de añadir, con el identificador que ha dado
    /// Apple al hacerlo, que no se sabía al pulsar; sin ninguno, si no lo ha dicho.
    ///
    /// `nil` si ya no está apuntada: al saberse de quién es la cuenta se olvida lo de antes.
    func key(removedBy id: UUID) -> VideoKey? {
        guard let index = edits.firstIndex(where: { $0.id == id }) else { return nil }
        let key = edits[index].key
        guard let before = edits[..<index].last(where: { $0.key.matches(key) }), before.card != nil else { return key }
        return before.key
    }

    /// Lo que ha contestado Apple con lo hecho en Presto encima.
    ///
    /// - Parameter isWhole: es la página de los vídeos, y lo añadido va en ella, por título.
    func applied(to cards: [MediaCard], isWhole: Bool) -> [MediaCard] {
        let edits = current
        guard !edits.isEmpty else { return cards }
        var cards = cards
        for edit in edits {
            guard let new = edit.card else {
                cards.removeAll { VideoKey($0)?.matches(edit.key) == true }
                continue
            }
            guard isWhole, !cards.contains(where: { VideoKey($0)?.matches(edit.key) == true }) else { continue }
            cards.insert(new, at: cards.firstIndex { $0.title.localizedStandardCompare(new.title) == .orderedDescending } ?? cards.endIndex)
        }
        return cards
    }

    /// Los fijados de la barra lateral sin los que se han quitado, como en su página.
    func withoutRemoved(_ pins: [SidebarPin]) -> [SidebarPin] {
        let removed = current.filter { $0.card == nil }.map(\.key)
        guard !removed.isEmpty else { return pins }
        return pins.filter { pin in
            guard let track = pin.track, track.isVideo else { return true }
            return !removed.contains { $0.matches(VideoKey(track)) }
        }
    }

    // MARK: Cambios

    func add(_ card: MediaCard, _ key: VideoKey) -> UUID { append(Edit(id: UUID(), key: key, card: card)) }
    func remove(_ key: VideoKey) -> UUID { append(Edit(id: UUID(), key: key)) }

    /// - Parameter libraryID: el que le ha dado Apple al añadirlo.
    func confirm(_ id: UUID, libraryID: String? = nil) {
        guard let index = edits.firstIndex(where: { $0.id == id }) else { return }
        edits[index].confirmedAt = now()
        if let libraryID { edits[index].key.libraryID = libraryID }
        onChange()
    }

    func revert(_ id: UUID) {
        let count = edits.count
        edits.removeAll { $0.id == id }
        if edits.count != count { onChange() }
    }

    /// La cuenta es otra.
    func reset() { edits = [] }

    private func append(_ edit: Edit) -> UUID {
        edits = current
        edits.append(edit)
        onChange()
        return edit.id
    }

    /// Lo que aún cuenta: lo que Apple aceptó hace tiempo ya lo traen sus listas.
    private var current: [Edit] {
        let now = now()
        return edits.filter { edit in edit.confirmedAt.map { now.timeIntervalSince($0) < LibraryStore.confirmedEditLifetime } ?? true }
    }
}

// MARK: - Órdenes

/// Añadir y quitar videoclips. Marcarlos como favoritos no se ofrece: no se ha comprobado que Apple lo admita.
extension LibraryEditor {
    /// Un vídeo de una fila o de una tarjeta, y si está en la biblioteca.
    ///
    /// - Parameters:
    ///   - card: la tarjeta, si sale de una: con un `i.…`, es de la biblioteca.
    ///   - route: dónde está la fila. Lo de «Fijados» está siempre en la biblioteca.
    func video(_ row: TrackRow, _ card: MediaCard?, route: Route? = nil) -> (key: VideoKey, isMember: Bool?) {
        if let key = card.flatMap(VideoKey.init) { return videos.status(of: key, isKnown: key.libraryID != nil) }
        var key = VideoKey(row)
        if key.catalogID == nil { key.catalogID = try? store.catalogID(ofSong: row.id) }
        return videos.status(of: key, isKnown: route == .pins || (try? store.membership(ofSong: .init(id: row.id, catalogID: key.catalogID))) != nil)
    }

    func addVideo(_ row: TrackRow, _ card: MediaCard?, route: Route? = nil) async {
        let (key, isMember) = video(row, card, route: route)
        guard isEnabled, let catalogID = key.catalogID, isMember == false else { return }
        let new = MediaCard(
            id: catalogID, title: row.title, subtitle: row.artist.isEmpty ? nil : row.artist, artwork: row.artwork, shape: .wide, isExplicit: row.isExplicit,
            playable: .video(VideoItem(id: catalogID, catalogID: catalogID, title: row.title, artist: row.artist))
        )
        // El `i.…` que tuviera antes, o el de una playlist, no es el que le va a dar Apple.
        let edit = videos.add(new, VideoKey(catalogID: catalogID))
        await enqueueVideo(edit, "video:\(catalogID)", creates: true, failure: "edit.add", spoken: .libraryChanged(added: true)) { editor in
            editor.videos.confirm(edit, libraryID: try await editor.addToLibrary(.musicVideos, catalogID: catalogID))
        }
    }

    func removeVideo(_ row: TrackRow, _ card: MediaCard?, route: Route? = nil) async {
        let (key, isMember) = video(row, card, route: route)
        guard isEnabled, isMember == true, let anyID = key.catalogID ?? key.libraryID else { return }
        let edit = videos.remove(key)
        await enqueueVideo(edit, "video:\(anyID)", failure: "edit.remove", spoken: .libraryChanged(added: false)) { editor in
            let id = try await editor.libraryID(.musicVideos, id: (editor.videos.key(removedBy: edit) ?? key).libraryID, catalogID: key.catalogID, prefix: MusicID.song)
            try await editor.deleteFromLibrary(.musicVideos, id: id)
            editor.forgetAdded(.musicVideos, anyID)
            editor.videos.confirm(edit)
        }
    }

    private func enqueueVideo(_ edit: UUID, _ subject: String, creates: Bool = false, failure: String, spoken: LibraryNotice, send: @escaping @MainActor (LibraryEditor) async throws -> Void) async {
        await enqueue([], subject: subject, creates: creates, changes: [], failure: failure, spoken: spoken, undone: { [videos] in videos.revert(edit) }) { editor in
            try await send(editor)
            return nil
        }
    }
}
