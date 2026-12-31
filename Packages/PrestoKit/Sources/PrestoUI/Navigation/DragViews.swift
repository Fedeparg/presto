import SwiftUI

/// Se puede arrastrar a la barra lateral. Con la edición apagada también, pero no hay dónde soltarlo: quitarlo
/// entonces obligaría a rehacer cada fila al encenderla.
struct DragSource: ViewModifier {
    let root: RootModel
    let content: () -> DragContent

    @State private var id = UUID()

    /// Fuera de Presto no hay nada que hacer con ello: sin esto, en el Finder dejaría un archivo.
    private static let configuration = DragConfiguration(operationsWithinApp: .init(allowMove: true, allowDelete: true), operationsOutsideApp: .init(allowCopy: false))

    func body(content view: Content) -> some View {
        view
            .draggable(root.drags.begin(content(), from: id)) { DragPreview(content: content) }
            .dragConfiguration(Self.configuration)
            .onDragSessionUpdated {
                switch $0.phase {
                // Al arrastrar lo mismo por segunda vez, SwiftUI no vuelve a pedir el testigo, y lo elegido puede ser otra cosa.
                case .initial: root.drags.begin(content(), from: id)
                case .ended: root.drags.end()
                default: break
                }
            }
    }
}

/// Lo que acompaña al ratón: qué es o cuántas canciones son.
private struct DragPreview: View {
    let content: () -> DragContent

    var body: some View {
        let (title, artwork, symbol) = parts
        HStack(spacing: 8) {
            if let artwork { ArtworkView(artwork, side: 24, cornerRadius: 4) } else { Image(systemName: symbol).frame(width: 24, height: 24) }
            Text(verbatim: title).lineLimit(1)
        }
        .font(.body)
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .padding(.vertical, 5)
        .frame(maxWidth: 260)
        .fixedSize()
        .background(.background, in: .rect(cornerRadius: 8, style: .continuous))
    }

    private var parts: (title: String, artwork: ArtworkSpec?, symbol: String) {
        switch content() {
        case .tracks(let tracks, _) where tracks.count > 1: (L10n.draggedSongs.text(tracks.count.formatted(.number.locale(L10n.locale))), nil, "music.note.list")
        case .tracks(let tracks, _): (tracks.first?.title ?? "", tracks.first?.artwork, "music.note")
        case .card(let card): (card.title, card.artwork, card.shape.placeholder)
        case .pin(let pin): (pin.title, pin.artwork, pin.shape.placeholder)
        case .playlist(let playlist): (playlist.name, playlist.artwork, playlist.isFolder ? "folder" : "music.note.list")
        }
    }
}

/// Un sitio de la barra lateral, o la página, donde se puede soltar algo.
struct DropTarget: ViewModifier {
    let spot: DropSpot
    let root: RootModel
    /// La fila se despliega: lleva la flecha justo delante.
    var hasArrow = false

    @State private var action: DropAction?

    func body(content: Content) -> some View {
        content
            .background { if isHighlighted { DropHighlight(hasArrow: hasArrow) } }
            .overlay(alignment: isBelow ? .bottom : .top) { if case .movePin = action { DropLine() } }
            .dropDestination(for: DragToken.self, isEnabled: root.source.canEditLibrary) { (tokens: [DragToken], _: DropSession) in root.drop(tokens, on: spot) }
            .dropConfiguration { _ in DropConfiguration(operation: root.dropAction(on: spot)?.operation ?? .cancel) }
            .onDropSessionUpdated { action = $0.isInside ? root.dropAction(on: spot) : nil }
    }

    private var isHighlighted: Bool {
        switch action {
        case .addToPlaylist, .move, .pin: true
        default: false
        }
    }

    /// Un fijado que baja se pone detrás del que tiene debajo del ratón.
    private var isBelow: Bool {
        if case .movePin(_, let previous?) = action, case .pin(previous) = spot { return true }
        return false
    }
}

/// Entre las canciones de una playlist propia: encima o debajo de esta, según la mitad en la que esté el ratón.
struct TrackDropTarget: ViewModifier {
    let row: Int
    let track: TrackRow
    let page: PageModel
    let root: RootModel

    /// Debajo de la fila, o encima.
    @State private var isBelow: Bool?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: isBelow == true ? .bottom : .top) { if isBelow != nil { DropLine().padding(.horizontal, TrackRowStyle.detailMargin) } }
            .dropDestination(for: DragToken.self, isEnabled: root.source.canEditLibrary) { (tokens: [DragToken], session: DropSession) in root.drop(tokens, on: spot(session)) }
            .dropConfiguration { DropConfiguration(operation: root.dropAction(on: spot($0))?.operation ?? .cancel) }
            .onDropSessionUpdated { session in
                if session.isInside, case .moveTracks = root.dropAction(on: spot(session)) { isBelow = isInLowerHalf(session) } else { isBelow = nil }
            }
            // Lo mismo que arrastrar, sin buscarlo en el menú.
            .modifier(DragActions {
                if root.source.canEditLibrary {
                    // De la última a la primera (ver `MenuActions`).
                    if row < (page.state.content?.tracks.count ?? 0) - 1 { button(.down) }
                    if row > 0 { button(.up) }
                }
            })
    }

    private func isInLowerHalf(_ session: DropSession) -> Bool { session.location.y > session.size.height / 2 }

    private func spot(_ session: DropSession) -> DropSpot { .track(row, TrackPlace(track), isBelow: isInLowerHalf(session), route: page.route) }

    private func button(_ direction: LibraryMoves) -> some View {
        let command = MenuCommand.moveTrack(direction)
        return Button(command.title.text) { root.perform(command, on: .track(track, route: page.route)) }
    }
}

extension DropSession {
    fileprivate var isInside: Bool { phase == .entering || phase == .active }
}

/// La fila en la que caerá lo que se arrastra.
private struct DropHighlight: View {
    let hasArrow: Bool

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.accentColor.opacity(0.22))
            .strokeBorder(Color.accentColor, lineWidth: contrast == .increased ? 2 : 1)
            // Sin salirse por delante, donde está la flecha.
            .padding(.leading, hasArrow ? 0 : -4)
            .padding(.trailing, -4)
            .padding(.vertical, -3)
            .accessibilityHidden(true)
    }
}

/// Dónde se pondrá.
private struct DropLine: View {
    var body: some View {
        Capsule().fill(Color.accentColor).frame(height: 2).allowsHitTesting(false).accessibilityHidden(true)
    }
}
