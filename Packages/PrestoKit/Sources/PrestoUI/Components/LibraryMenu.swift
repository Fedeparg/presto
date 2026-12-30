import Observation
import SwiftUI

/// Lo que hace falta preguntar antes de dar una orden: un nombre o una confirmación.
enum LibraryPrompt: Hashable {
    case newPlaylist(LibraryTarget)
    case rename(LibraryTarget, current: String)
    case remove(LibraryTarget, name: String, isOwnPlaylist: Bool)
}

/// Preguntas y avisos de la edición de la biblioteca en una ventana.
@MainActor
@Observable
final class LibraryEditingModel {
    var prompt: LibraryPrompt?
    var draft = ""
    private(set) var notice: LibraryNotice?
    /// Cómo se le dice a VoiceOver. Las pruebas que no lo miran lo callan.
    @ObservationIgnored var say: (String) -> Void = { Announcer.post($0) }

    @ObservationIgnored private var dismissal: Task<Void, Never>?
    private static let noticeDuration = Duration.seconds(6)

    func ask(_ prompt: LibraryPrompt) {
        draft = if case .rename(_, let current) = prompt { current } else { "" }
        self.prompt = prompt
    }

    /// Da la orden que se estaba preguntando.
    func confirm(_ prompt: LibraryPrompt, in root: RootModel) {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        self.prompt = nil
        switch prompt {
        case .newPlaylist(let target):
            if !name.isEmpty { root.source.editLibrary(.createPlaylist(name: name), on: target) }
        case .rename(let target, _):
            if !name.isEmpty { root.source.editLibrary(.renamePlaylist(name: name), on: target) }
        case .remove(let target, _, let isOwnPlaylist):
            root.source.editLibrary(.removeFromLibrary, on: target)
            // La página de una playlist borrada ya no enseña nada.
            if isOwnPlaylist, case .card(let card) = target, card.route == root.navigation.current.route { root.select(section: .home) }
        }
    }

    /// Enseña los avisos hasta que se cancele la tarea.
    func follow(_ notices: AsyncStream<LibraryNotice>) async {
        for await incoming in notices { show(incoming) }
    }

    /// Con VoiceOver hay que oírlo sin ir a buscarlo: el aviso se va solo a los pocos segundos.
    func show(_ incoming: LibraryNotice) {
        say(incoming.message)
        guard !incoming.isSpokenOnly else { return }
        notice = incoming
        dismissal?.cancel()
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: Self.noticeDuration)
            if !Task.isCancelled { self?.notice = nil }
        }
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
    /// Puede tener órdenes de la biblioteca: canciones, álbumes y playlists.
    var isLibraryEditable: Bool {
        switch route {
        case .album, .playlist: return true
        case nil: if case .track = playable { return true } else { return false }
        default: return false
        }
    }
}

/// Menú contextual de una tarjeta de canción, álbum o playlist.
struct LibraryCardMenu: ViewModifier {
    let card: MediaCard

    @Environment(RootModel.self) private var root

    func body(content: Content) -> some View {
        if card.isLibraryEditable {
            content.contextMenu { LibraryMenuItems(target: .card(card), root: root) }
        } else {
            content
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
        content.onAppear {
            if root.source.canEditLibrary { root.source.loadFavorite(of: card, at: index, among: cards ?? [card]) }
        }
    }
}

/// Diálogos y avisos de la edición, para la ventana entera.
struct LibraryDialogs: ViewModifier {
    let root: RootModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        @Bindable var editing = root.editing
        content
            .alert(title(editing.prompt), isPresented: Binding { editing.prompt != nil } set: { if !$0 { editing.prompt = nil } }, presenting: editing.prompt) { prompt in
                switch prompt {
                case .newPlaylist, .rename:
                    TextField(L10n.playlistName.text, text: $editing.draft)
                    Button(isRename(prompt) ? L10n.rename.text : L10n.create.text) { editing.confirm(prompt, in: root) }
                case .remove:
                    Button(L10n.delete.text, role: .destructive) { editing.confirm(prompt, in: root) }
                }
                Button(L10n.cancel.text, role: .cancel) {}
            }
            .overlay(alignment: .top) {
                ZStack {
                    if let notice = editing.notice {
                        // Un botón: el aviso también se cierra con el teclado y con VoiceOver.
                        Button { editing.dismissNotice() } label: {
                            Text(verbatim: notice.message)
                                .prestoFont(.callout)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(.regularMaterial, in: .rect(cornerRadius: 18, style: .continuous))
                                .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.separator, lineWidth: 0.5) }
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .padding(12)
                        .transition(.notice(reduceMotion: reduceMotion))
                    }
                }
                .animation(Motion.appear, value: editing.notice?.message)
            }
            .task { await editing.follow(root.source.libraryNotices()) }
    }

    private func isRename(_ prompt: LibraryPrompt) -> Bool {
        if case .rename = prompt { true } else { false }
    }

    private func title(_ prompt: LibraryPrompt?) -> String {
        switch prompt {
        case .newPlaylist: L10n.newPlaylistTitle.text
        case .rename: L10n.renameTitle.text
        case .remove(_, let name, let isOwnPlaylist): (isOwnPlaylist ? L10n.confirmDeletePlaylist : .confirmRemove).text(name)
        case nil: ""
        }
    }
}
