import AppKit
import Observation
import SwiftUI

/// Lo que hace falta preguntar antes de dar una orden: un nombre o una confirmación.
enum LibraryPrompt: Hashable {
    case newPlaylist(LibraryTarget)
    /// Sin canciones.
    case newEmptyPlaylist
    case rename(LibraryTarget, current: String)
    case remove(LibraryTarget, name: String, isOwnPlaylist: Bool)
    // Varias canciones elegidas a la vez en una lista (ver `SelectionMenu.swift`).
    case newPlaylistWith([TrackRow], route: Route)
    case removeTracks([TrackRow], route: Route)
    // Carpetas de la barra lateral (ver `Navigation/FolderMenu.swift`).
    case newFolder(parent: String?, containing: String?)
    case renameFolder(id: String, current: String)
    case removeFolder(id: String, name: String)

    /// Si no, es una confirmación.
    var asksName: Bool {
        switch self {
        case .newPlaylist, .newEmptyPlaylist, .rename, .newPlaylistWith, .newFolder, .renameFolder: true
        case .remove, .removeTracks, .removeFolder: false
        }
    }
}

/// Preguntas y avisos de la edición de la biblioteca en una ventana.
@MainActor
@Observable
final class LibraryEditingModel {
    var prompt: LibraryPrompt?
    var draft = ""
    /// Lo que se va a añadir a una playlist, mientras se elige cuál.
    var choice: PlaylistChoice?
    /// Lo que hay que preguntar en cuanto se vaya la hoja de elegirla.
    @ObservationIgnored var pending: LibraryPrompt?
    private(set) var notice: LibraryNotice?
    /// Cómo se le dice a VoiceOver. Las pruebas que no lo miran lo callan.
    @ObservationIgnored var say: (String) -> Void = { Announcer.post($0) }

    /// Lo último que se ha preguntado y sigue valiendo. No basta con `prompt`: el sistema lo quita antes de
    /// hacer lo del botón.
    @ObservationIgnored private var asked: LibraryPrompt?
    @ObservationIgnored private var dismissal: Task<Void, Never>?
    private static let noticeDuration = Duration.seconds(6)

    func askPending() {
        if let pending { ask(pending) }
        pending = nil
    }

    func ask(_ prompt: LibraryPrompt) {
        draft = switch prompt {
        case .rename(_, let current), .renameFolder(_, let current): current
        default: ""
        }
        self.prompt = prompt
        asked = prompt
    }

    /// Otra cuenta: lo que estuviera a medias era para la de antes. El botón de un diálogo que aún se está
    /// yendo ya no hace nada.
    func reset() {
        prompt = nil
        asked = nil
        choice = nil
        pending = nil
        draft = ""
        dismissNotice()
    }

    /// Da la orden que se estaba preguntando.
    func confirm(_ prompt: LibraryPrompt, in root: RootModel) {
        guard asked == prompt else { return }
        asked = nil
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        self.prompt = nil
        switch prompt {
        case .newPlaylist(let target):
            if !name.isEmpty { root.source.editLibrary(.createPlaylist(name: name), on: target) }
        case .newEmptyPlaylist:
            if !name.isEmpty { root.source.organizeSidebar(.createPlaylist(name: name)) }
        case .rename(let target, _):
            if !name.isEmpty { root.source.editLibrary(.renamePlaylist(name: name), on: target) }
        case .remove(let target, _, let isOwnPlaylist):
            root.source.editLibrary(.removeFromLibrary, on: target)
            // La página de una playlist borrada ya no enseña nada.
            if isOwnPlaylist, case .card(let card) = target, card.route == root.navigation.current.route { root.select(section: .home) }
        // Varias canciones a la vez.
        case .newPlaylistWith(let tracks, let route):
            if !name.isEmpty { root.source.editLibrary(.createPlaylist(name: name), on: tracks, in: route) }
        case .removeTracks(let tracks, let route):
            root.source.editLibrary(.removeFromLibrary, on: tracks, in: route)
        case .newFolder(let parent, let content):
            if !name.isEmpty { root.source.organizeSidebar(.createFolder(name: name, parent: parent, containing: content)) }
        case .renameFolder(let id, _):
            if !name.isEmpty { root.source.organizeSidebar(.renameFolder(id: id, name: name)) }
        case .removeFolder(let id, _): root.source.organizeSidebar(.removeFolder(id: id))
        }
    }

    /// Cuántas veces se están siguiendo los avisos. Al cerrar la ventana y volver a abrirla se pueden solapar.
    @ObservationIgnored private var followers = 0
    /// Hay una ventana abierta que los enseña y los dice.
    var isFollowing: Bool { followers > 0 }

    /// Enseña los avisos hasta que se cancele la tarea.
    func follow(_ notices: AsyncStream<LibraryNotice>) async {
        followers += 1
        dropWork()
        defer {
            followers -= 1
            dropWork()
        }
        for await incoming in notices { show(incoming) }
    }

    /// Con VoiceOver hay que oírlo sin ir a buscarlo: el aviso se va solo a los pocos segundos.
    ///
    /// - Parameter isSpoken: `false` si ya lo dice otra ventana.
    func show(_ incoming: LibraryNotice, isSpoken: Bool = true) {
        if incoming.work == .ended {
            if notice?.id == incoming.id { dismissNotice() }
            return
        }
        if isSpoken { say(incoming.message) }
        guard !incoming.isSpokenOnly else { return }
        notice = incoming
        dismissal?.cancel()
        // No se va hasta que acabe.
        guard incoming.work == nil else { return }
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: Self.noticeDuration)
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    /// Quita el de algo que tarda. Cuando nadie sigue los avisos, el de que ha acabado no llega y se quedaría fijo.
    func dropWork() {
        if notice?.work != nil { dismissNotice() }
    }

    func dismissNotice() {
        dismissal?.cancel()
        notice = nil
    }
}

extension LibraryTarget {
    var name: String {
        switch self {
        case .track(let row, _): row.title
        case .card(let card): card.title
        }
    }
}

extension MediaCard {
    /// Tiene algún menú: no lo tienen las que llevan a una lista.
    var hasMenu: Bool {
        switch route {
        case .album, .playlist, .artist, .station: return true
        case nil:
            switch playable {
            case .track, .video, .station: return true
            default: return false
            }
        default: return false
        }
    }

    var isStation: Bool {
        if case .station = route { return true }
        if case .station = playable { return true }
        return false
    }
}

/// Menú contextual de una tarjeta de canción, vídeo, álbum, playlist, artista o emisora.
struct LibraryCardMenu: ViewModifier {
    let card: MediaCard
    /// `false`: solo el menú y las acciones.
    var isDraggable = true

    @Environment(RootModel.self) private var root

    func body(content: Content) -> some View {
        if card.isStation {
            // No se puede llevar a ningún sitio: ni a la cola, ni a una playlist, ni a «Fijados».
            content
                .contextMenu { LibraryMenuItems(target: .card(card), root: root) }
                .modifier(MenuAccessibility(target: .card(card), root: root))
        } else if card.hasMenu {
            content
                .contextMenu { LibraryMenuItems(target: .card(card), root: root) }
                .modifier(MenuAccessibility(target: .card(card), root: root))
                .modifier(CardDrag(card: card, isOn: isDraggable))
        } else {
            content
        }
    }
}

private struct CardDrag: ViewModifier {
    let card: MediaCard
    let isOn: Bool

    @Environment(RootModel.self) private var root

    func body(content: Content) -> some View {
        if isOn { content.modifier(DragSource(root: root) { .card(card) }) } else { content }
    }
}

/// Las órdenes del menú como acciones de VoiceOver, para quien no sabe que hay un menú. Con él apagado, solo
/// las que se saben sin preguntar nada: leer la biblioteca por cada tarjeta que aparece sería trabajo tirado.
struct MenuAccessibility: ViewModifier {
    /// `nil`: nada.
    let target: LibraryTarget?
    let root: RootModel
    /// Es una fila de «Fijados».
    var isPinRow = false

    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver
    @Environment(\.offersEveryMenuAction) private var offersAll

    func body(content: Content) -> some View {
        let offersAll = usesVoiceOver || offersAll, isFavorite = offersAll ? nil : favorite
        content.accessibilityActions {
            if offersAll, let target {
                MenuActions(target: target, root: root, isPinRow: isPinRow)
            } else {
                // Las del menú, de la última a la primera (ver `MenuActions`). Escritas a mano: ordenarlas aquí sería
                // trabajo por cada tarjeta que aparece.
                if let isFavorite { button(.favorite(!isFavorite)) }
                if target?.isQueueable == true {
                    button(.addToQueue)
                    button(.playNext)
                }
            }
        }
    }

    private func button(_ command: MenuCommand) -> some View {
        Button(command.title.text) { if let target { root.perform(command, on: target) } }
    }

    /// `nil` si no se puede marcar.
    private var favorite: Bool? {
        guard root.source.canEditLibrary, let favorites = root.source.favorites else { return nil }
        switch target {
        // Ni los vídeos ni las emisoras se marcan.
        case let target? where target.isVideo || target.isStation: return nil
        case .track(let track, _): return favorites.isFavorite(track: track.id)
        case .card(let card): return favorites.isFavorite(card)
        case nil: return nil
        }
    }
}

/// Pregunta si lo de una tarjeta es favorito, que es lo que ofrece su menú: marcarlo o desmarcarlo. Con la
/// edición apagada no sale en ningún sitio de la tarjeta y no se pregunta.
struct CardFavoriteLoad: ViewModifier {
    let card: MediaCard
    var index = 0
    /// Las que van con ella: se preguntan juntas.
    var cards: [MediaCard]?

    @Environment(RootModel.self) private var root

    func body(content: Content) -> some View {
        content
            .onAppear(perform: load)
            // Se puede encender en Ajustes con la tarjeta a la vista.
            .onChange(of: root.source.canEditLibrary, load)
    }

    private func load() {
        if root.source.canEditLibrary { root.source.loadFavorite(of: card, at: index, among: cards ?? [card]) }
    }
}

/// El último aviso, mientras dura.
struct LibraryNoticeView: View {
    let editing: LibraryEditingModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let notice = editing.notice {
                // Un botón: el aviso también se cierra con el teclado y con VoiceOver.
                Button { editing.dismissNotice() } label: {
                    HStack(spacing: 8) {
                        if notice.work != nil { ProgressView().controlSize(.small).accessibilityHidden(true) }
                        Text(verbatim: notice.message).prestoFont(.callout)
                    }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .floatingGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(12)
                .transition(.notice(reduceMotion: reduceMotion))
            }
        }
        .animation(Motion.appear, value: editing.notice?.message)
    }
}

/// Diálogos y avisos de la edición, para la ventana entera.
struct LibraryDialogs: ViewModifier {
    let root: RootModel

    func body(content: Content) -> some View {
        @Bindable var editing = root.editing
        content
            .alert(Self.title(editing.prompt), isPresented: Binding { editing.prompt != nil } set: { if !$0 { editing.prompt = nil } }, presenting: editing.prompt) { prompt in
                if prompt.asksName {
                    TextField((isFolder(prompt) ? L10n.folderName : .playlistName).text, text: $editing.draft)
                    Button(isRename(prompt) ? L10n.rename.text : L10n.create.text) { editing.confirm(prompt, in: root) }
                } else {
                    Button(L10n.delete.text, role: .destructive) { editing.confirm(prompt, in: root) }
                }
                Button(L10n.cancel.text, role: .cancel) {}
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willBeginSheetNotification)) { notice in
                guard let window = notice.object as? NSWindow, editing.prompt?.asksName == true else { return }
                // Se avisa justo antes de ponerla.
                Task { Self.focusName(in: window) }
            }
            .overlay(alignment: .top) { LibraryNoticeView(editing: editing) }
            .task { await editing.follow(root.source.libraryNotices()) }
            // El panel de «Obtener información»: ver `Info/InfoMenu.swift`.
            .modifier(InfoSheet(root: root))
            .modifier(PlaylistChooser(root: root))
    }

    /// Se empieza escribiendo el nombre. Con «Navegación con teclado» en el sistema, la alerta le da el foco a un botón, y
    /// ni `@FocusState` ni `defaultFocus` llegan a su campo (visto en macOS 27.3).
    private static func focusName(in window: NSWindow) {
        func field(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap(field).first
        }
        guard let sheet = window.attachedSheet, let name = sheet.contentView.flatMap(field) else { return }
        sheet.makeFirstResponder(name)
    }

    private func isRename(_ prompt: LibraryPrompt) -> Bool {
        switch prompt {
        case .rename, .renameFolder: true
        default: false
        }
    }

    private func isFolder(_ prompt: LibraryPrompt) -> Bool {
        switch prompt {
        case .newFolder, .renameFolder: true
        default: false
        }
    }

    static func title(_ prompt: LibraryPrompt?) -> String {
        switch prompt {
        case .newPlaylist, .newEmptyPlaylist: L10n.newPlaylistTitle.text
        case .rename: L10n.renameTitle.text
        case .remove(_, let name, let isOwnPlaylist): (isOwnPlaylist ? L10n.confirmDeletePlaylist : .confirmRemove).text(name)
        case .newPlaylistWith: L10n.newPlaylistTitle.text
        case .removeTracks(let tracks, _) where tracks.count == 1: L10n.confirmRemove.text(tracks[0].title)
        case .removeTracks(let tracks, _): L10n.confirmRemoveSeveral.text(tracks.count.formatted(.number.locale(L10n.locale)))
        case .newFolder: L10n.newFolderTitle.text
        case .renameFolder: L10n.renameFolderTitle.text
        case .removeFolder(_, let name): L10n.confirmDeleteFolder.text(name)
        case nil: ""
        }
    }
}
