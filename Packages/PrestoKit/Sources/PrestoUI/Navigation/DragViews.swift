import SwiftUI

/// Se puede arrastrar a la cola.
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
        case .tracks(let tracks, _) where tracks.count > 1: (SelectionSpeech.count(tracks.count), nil, "music.note.list")
        case .tracks(let tracks, _): (tracks.first?.title ?? "", tracks.first?.artwork, "music.note")
        case .card(let card): (card.title, card.artwork, card.shape.placeholder)
        }
    }
}
