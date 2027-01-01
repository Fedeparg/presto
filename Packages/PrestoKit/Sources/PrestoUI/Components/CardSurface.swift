import AppKit
import SwiftUI

/// Una tarjeta en dos capas: lo que se ve y, encima, lo que se pulsa, que no pinta nada.
///
/// Lo que se ve lleva lo justo para usarla sin ratón encima: lo que lee VoiceOver, con sus acciones, y el menú contextual.
/// El botón, el arrastre, la ayuda, el foco del teclado y los botones de encima cuestan tanto de montar como la carátula y
/// los textos juntos, y casi ninguna tarjeta llega a usarlos: se montan al parar el ratón encima, al pulsar o al usar el
/// tabulador (`CardHands`). Las cifras, en `docs/fases/fase-10-estanterias.md`.
struct CardSurface<Face: View, Buttons: View>: View {
    private let card: MediaCard
    /// Lo que dice VoiceOver, que lo que se ve no lo lee nadie más.
    private let spoken: String
    /// Por dónde va el aro del teclado. `nil`: el rectángulo de la tarjeta.
    private let focusShape: RoundedRectangle?
    private let hands: CardHands
    private let face: Face
    private let buttons: Buttons

    @Environment(RootModel.self) private var root
    /// Ya está lo que se pulsa. No vuelve atrás: quitarlo costaría otra vez.
    @State private var isReady: Bool
    @State private var isPressed = false
    @State private var isHovering = false
    /// El `body` no los lee, así que usarlos no repinta nada.
    @State private var ticket = CardHands.Ticket()
    @State private var gate = HoverGate()

    init(card: MediaCard, spoken: String, focusShape: RoundedRectangle? = nil, hands: CardHands = .shared, @ViewBuilder face: () -> Face, @ViewBuilder buttons: () -> Buttons) {
        (self.card, self.spoken, self.focusShape, self.hands, self.face, self.buttons) = (card, spoken, focusShape, hands, face(), buttons())
        _isReady = State(initialValue: hands.areNeeded)
    }

    var body: some View {
        if card.opensSomething {
            // Sin `allowsHitTesting(false)`: con él, cada cambio de la página recorría entera cada tarjeta que hubiera montada.
            face
                .brightness(isPressed ? CardButtonStyle.pressed : 0)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(card.playsOnClick ? L10n.play.text : "")
                .accessibilityAction { card.open(in: root) }
                .modifier(CardPlayAction(card: card))
                .modifier(LibraryCardMenu(card: card, isDraggable: false))
                .accessibilityHidden(isReady)
                .overlay { if isReady { touch } }
                // Al ratón se le sigue desde fuera: si al llegar lo que se pulsa ya estaba encima, hay que saberlo.
                .onHover { inside in
                    CardLinkPointer.moved(inside, over: card, root)
                    hands.point(at: inside ? ticket : nil, leaving: ticket)
                    gate.hover(inside) {
                        isHovering = $0
                        if $0 { finish() }
                    }
                }
                .onAppear { if !isReady { hands.add(ticket, finish: finish) } }
                .onDisappear {
                    gate.forget()
                    hands.remove(ticket)
                }
        } else {
            // Nada que pulsar: se lee de una vez, con sus textos.
            face.contentShape(Rectangle()).accessibilityElement(children: .combine).modifier(CardHelp(card: card))
        }
    }

    private func finish() {
        hands.remove(ticket)
        if !isReady { isReady = true }
    }

    private var touch: some View {
        CardLink(card: card, isPressed: $isPressed) {
            if let focusShape {
                Color.clear.contentShape(Rectangle()).contentShape(.focusEffect, focusShape)
            } else {
                Color.clear.contentShape(Rectangle())
            }
        }
        .accessibilityLabel(spoken)
        .modifier(CardButtons(card: card, isPointed: isHovering) { buttons })
        .modifier(LibraryCardMenu(card: card))
        .modifier(CardHelp(card: card))
    }
}

extension MediaCard {
    /// Pulsarla abre su página o la reproduce.
    var opensSomething: Bool { playsOnClick || route != nil }

    @MainActor func open(in root: RootModel) {
        if playsOnClick { root.source.play(self) } else if let route { root.open(route) }
    }

    /// Lo que se lee en la tarjeta, seguido.
    var spoken: String {
        [title, isExplicit ? L10n.explicit.text : nil, subtitle].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Las tarjetas a la vista a las que les falta lo que se pulsa, y cuándo hace falta.
///
/// - Al pulsar: la que tenga el ratón encima lo recibe antes de que el clic llegue a su ventana, aunque la página siga en
///   marcha.
/// - Con el tabulador o las flechas, si el Mac deja ir con él a los botones: todas, también antes de atender la tecla, y las
///   que vayan apareciendo hasta que se vuelva a pulsar con el ratón.
/// - Con VoiceOver o Control por botón, siempre.
///
/// También las filas que aún son un dibujo (`RowStage`): al pulsar sobre una, o con el teclado, se montan antes de atenderlo.
@MainActor
final class CardHands {
    static let shared = CardHands()

    /// Una tarjeta que espera.
    final class Ticket {}

    private let isAssisted: @MainActor () -> Bool
    private var waiting: [ObjectIdentifier: @MainActor () -> Void] = [:]
    private var pointed: ObjectIdentifier?
    private var rows: [RowStage] = []
    private var usesKeyboard = false
    /// Se está montando la fila que se acaba de pulsar: sus tarjetas nacen completas.
    private var isPressing = false
    private var monitor: Any?

    nonisolated init(isAssisted: @escaping @MainActor () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.isSwitchControlEnabled }) { self.isAssisted = isAssisted }

    /// Una tarjeta nueva nace completa.
    var areNeeded: Bool { usesKeyboard || isPressing || UIAutomation.simulatesHover || isAssisted() }
    var count: Int { waiting.count }

    func add(_ ticket: Ticket, finish: @escaping @MainActor () -> Void) {
        // Puede haber empezado a hacer falta entre que se hizo y que se ve.
        guard !areNeeded else { return finish() }
        waiting[ObjectIdentifier(ticket)] = finish
        listen()
    }

    func remove(_ ticket: Ticket) {
        let id = ObjectIdentifier(ticket)
        waiting[id] = nil
        if pointed == id { pointed = nil }
    }

    func add(_ row: RowStage) {
        rows.append(row)
        listen()
    }

    func remove(_ row: RowStage) { rows.removeAll { $0 === row } }

    /// El ratón entra en una tarjeta o sale de ella. Al pasar de una a otra, el aviso de la nueva puede llegar antes.
    func point(at ticket: Ticket?, leaving old: Ticket) {
        if let ticket { pointed = ObjectIdentifier(ticket) } else if pointed == ObjectIdentifier(old) { pointed = nil }
    }

    /// Antes de que le llegue a la ventana: lo que pase en ella ya encuentra las tarjetas completas.
    func prepare(for event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            if event.type == .leftMouseDown { usesKeyboard = false }
            let finish = event.type == .leftMouseDown ? pointed.flatMap { waiting[$0] } : nil, row = row(under: event)
            guard finish != nil || row != nil else { return }
            finish?()
            row?.mount(.max)
            isPressing = row != nil
        case .keyDown:
            // El tabulador y las cuatro flechas.
            guard [48, 123, 124, 125, 126].contains(event.keyCode), NSApp.isFullKeyboardAccessEnabled else { return }
            useKeyboard()
        default: return
        }
        event.window?.contentView?.layoutSubtreeIfNeeded()
        isPressing = false
    }

    private func row(under event: NSEvent) -> RowStage? {
        guard !rows.isEmpty, let content = event.window?.contentView else { return nil }
        let point = content.convert(event.locationInWindow, from: nil)
        return rows.first { $0.frame.contains(CGPoint(x: point.x, y: content.isFlipped ? point.y : content.bounds.height - point.y)) }
    }

    func useKeyboard() {
        usesKeyboard = true
        for finish in Array(waiting.values) { finish() }
        for row in rows { row.mount(.max) }
    }

    /// Ya no se quita: sin tarjetas esperando no hace nada.
    private func listen() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.prepare(for: event) }
            return event
        }
    }
}
