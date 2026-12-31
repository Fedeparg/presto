import SwiftUI

/// Los botones de una tarjeta, encima de su carátula: reproducir a la izquierda y «…» a la derecha, como en Música.
/// Salen con el ratón encima o con el foco del teclado en la tarjeta: el tabulador pasa de la tarjeta a ellos.
/// VoiceOver no los ve, porque los tiene como acciones de la tarjeta. Van por fuera del enlace para que pulsarlos no
/// la abra, y no existen mientras no se enseñan.
struct CardButtons<Buttons: View>: ViewModifier {
    let card: MediaCard
    /// Dónde van, desde la esquina de arriba a la izquierda de la tarjeta.
    @ViewBuilder let buttons: Buttons

    @Environment(RootModel.self) private var root
    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        if card.isPlayable || card.hasMenu {
            content
                .overlay(alignment: .topLeading) {
                    if isHovering || isFocused || UIAutomation.simulatesHover { buttons.accessibilityHidden(true) }
                }
                .focused($isFocused)
                .onHover { isHovering = $0 }
                .modifier(CardPlayAction(card: card))
        } else {
            content
        }
    }
}

extension CardButtons where Buttons == CardCornerButtons {
    /// - Parameter artworkSize: zona de la tarjeta, desde arriba, en cuyas esquinas de abajo van.
    init(card: MediaCard, artworkSize: CGSize) {
        self.init(card: card) { CardCornerButtons(card: card, size: artworkSize) }
    }
}

enum CardButtonMetrics {
    static let side: CGFloat = 32
    /// Hasta los bordes de la carátula.
    static let margin: CGFloat = 10
}

struct CardCornerButtons: View {
    let card: MediaCard
    let size: CGSize

    var body: some View { CardButtonRow(card: card).frame(width: size.width, height: size.height, alignment: .bottom) }
}

/// Uno en cada lado.
struct CardButtonRow: View {
    let card: MediaCard

    var body: some View {
        HStack {
            CardPlayButton(card: card)
            Spacer(minLength: 0)
            CardMoreButton(card: card)
        }
        .padding(CardButtonMetrics.margin)
    }
}

/// Reproducir, para VoiceOver.
private struct CardPlayAction: ViewModifier {
    let card: MediaCard

    @Environment(RootModel.self) private var root

    func body(content: Content) -> some View {
        if card.isPlayable {
            content.accessibilityAction(named: Text(verbatim: L10n.play.text)) { root.source.play(card) }
        } else {
            content
        }
    }
}

struct CardPlayButton: View {
    let card: MediaCard

    @Environment(RootModel.self) private var root

    var body: some View {
        if card.isPlayable {
            Button { root.source.play(card) } label: { CardButtonFace(symbol: "play.fill") }
                .buttonStyle(.plain)
                .help(L10n.play.text)
        }
    }
}

/// «…»: el menú del clic derecho con un clic normal.
struct CardMoreButton: View {
    let card: MediaCard

    @Environment(RootModel.self) private var root

    var body: some View {
        let _ = BodyCount.add("CardMoreButton")
        if card.hasMenu {
            Menu { LibraryMenuItems(target: .card(card), root: root) } label: { CardButtonFace(symbol: "ellipsis") }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L10n.more.text)
        }
    }
}

private struct CardButtonFace: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: CardButtonMetrics.side, height: CardButtonMetrics.side)
            .background(.black.opacity(0.55), in: .circle)
            .contentShape(.circle)
            .contentShape(.focusEffect, .circle)
    }
}
