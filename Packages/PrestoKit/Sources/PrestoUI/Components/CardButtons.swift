import AppKit
import SwiftUI

/// Los botones de una tarjeta, encima de su carátula: reproducir a la izquierda y «…» a la derecha, como en Música.
/// Salen con el ratón encima o con el foco del teclado en la tarjeta: el tabulador pasa de la tarjeta a ellos.
/// Con un menú abierto se quedan, aunque el ratón se vaya a él.
/// VoiceOver no los ve, porque los tiene como acciones de la tarjeta. Van por fuera del enlace para que pulsarlos no
/// la abra, y no existen mientras no se enseñan.
struct CardButtons<Buttons: View>: ViewModifier {
    let card: MediaCard
    /// Si tiene el ratón encima, para quien ya lo sigue por su cuenta (`CardSurface`).
    var isPointed: Bool?
    /// Dónde van, desde la esquina de arriba a la izquierda de la tarjeta.
    @ViewBuilder let buttons: Buttons

    @Environment(RootModel.self) private var root
    @State private var isHovering = false
    @State private var isMenuOpen = false
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        if card.isPlayable || card.hasMenu {
            content
                .overlay(alignment: .topLeading) {
                    if (isPointed ?? isHovering) || isFocused || isMenuOpen || UIAutomation.simulatesHover {
                        // Solo escucha la tarjeta que los enseña. El aviso es del sistema: SwiftUI no dice cuándo se abre un `Menu`.
                        buttons.accessibilityHidden(true)
                            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in isMenuOpen = true }
                            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in isMenuOpen = false }
                    }
                }
                .focused($isFocused)
                // El único sitio que sigue al ratón: de aquí sale todo lo que aparece encima de una tarjeta, también su menú.
                .modifier(CardButtonsPointer(isOn: isPointed == nil) { isHovering = $0 })
                .modifier(CardPlayAction(card: card))
        } else {
            content
        }
    }
}

private struct CardButtonsPointer: ViewModifier {
    let isOn: Bool
    let action: @MainActor (Bool) -> Void

    func body(content: Content) -> some View {
        if isOn { content.onRestingHover(perform: action) } else { content }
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
struct CardPlayAction: ViewModifier {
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
                .onHover { root.source.preparePlay(card, isInside: $0) }
                // Con el teclado, el sistema solo atiende al espacio.
                .onKeyPress(.return) {
                    root.source.play(card)
                    return .handled
                }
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
            Menu { Self.items(card, root) } label: { CardButtonFace(symbol: "ellipsis") }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L10n.more.text)
                // No hay forma de abrir un `Menu` desde código: Intro se convierte en lo que sí lo abre.
                .onKeyPress(.return) { SpaceKey.press() ? .handled : .ignored }
        }
    }

    static func items(_ card: MediaCard, _ root: RootModel) -> LibraryMenuItems { LibraryMenuItems(target: .card(card), root: root) }
}

/// La barra espaciadora, pulsada desde código en la ventana que tiene el teclado.
@MainActor
enum SpaceKey {
    /// A la cola de la app, para cuando acabe de atenderse la tecla de ahora.
    static var post: (NSEvent) -> Void = { NSApp.postEvent($0, atStart: false) }

    static func press(in window: NSWindow? = NSApp.currentEvent?.window ?? NSApp.windows.first(where: \.isKeyWindow)) -> Bool {
        guard let window else { return false }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49
            ) else { return false }
            post(event)
        }
        return true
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
