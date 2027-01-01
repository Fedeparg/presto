import AppKit
import SwiftUI

/// Una tarjeta en dos capas: lo que se ve y, encima, lo que se pulsa, que no pinta nada.
///
/// Lo que se pulsa (el botón, el menú, el arrastre, la ayuda y lo que lee VoiceOver) cuesta más de montar que la carátula
/// y los textos juntos. Yendo por separado, al desplazarse no tienen que hacerse en el mismo fotograma: la tarjeta se
/// pinta en cuanto entra y lo demás llega al pararse la página, o antes si hace falta (`CardQueue`). Además, buscar qué
/// hay bajo el ratón, que el sistema hace en cada paso del desplazamiento, ya no recorre lo que se ve. Las cifras, en
/// `docs/fases/fase-10-tarjetas-ligeras.md`.
struct CardSurface<Face: View, Buttons: View>: View {
    private let card: MediaCard
    /// Lo que dice VoiceOver, que lo que se ve no lo lee nadie más.
    private let spoken: String
    /// Por dónde va el aro del teclado. `nil`: el rectángulo de la tarjeta.
    private let focusShape: RoundedRectangle?
    private let queue: CardQueue
    private let face: Face
    private let buttons: Buttons

    @Environment(RootModel.self) private var root
    @State private var isReady: Bool
    @State private var ticket = CardQueue.Ticket()
    @State private var isPressed = false
    @State private var isHovering = false
    /// El `body` no lo lee, así que usarlo no repinta nada.
    @State private var gate = HoverGate()

    init(card: MediaCard, spoken: String, focusShape: RoundedRectangle? = nil, queue: CardQueue = .shared, @ViewBuilder face: () -> Face, @ViewBuilder buttons: () -> Buttons) {
        (self.card, self.spoken, self.focusShape, self.queue, self.face, self.buttons) = (card, spoken, focusShape, queue, face(), buttons())
        _isReady = State(initialValue: queue.isFree)
    }

    var body: some View {
        if card.opensSomething {
            face
                .brightness(isPressed ? CardButtonStyle.pressed : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .overlay {
                    if isReady {
                        touch
                    } else {
                        Color.clear.allowsHitTesting(false)
                            .onAppear { queue.add(ticket) { isReady = true } }
                            .onDisappear { queue.remove(ticket) }
                    }
                }
                // Al ratón se le sigue desde fuera: si al llegar lo que se pulsa ya estaba encima, hay que saberlo.
                .contentShape(Rectangle())
                .onHover { inside in
                    CardLinkPointer.moved(inside, over: card, root)
                    gate.hover(inside) { isHovering = $0 }
                }
                .onDisappear { gate.forget() }
        } else {
            // Nada que pulsar: se lee de una vez, con sus textos.
            face.contentShape(Rectangle()).accessibilityElement(children: .combine).modifier(CardHelp(card: card))
        }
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

    /// Lo que se lee en la tarjeta, seguido.
    var spoken: String {
        [title, isExplicit ? L10n.explicit.text : nil, subtitle].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Las tarjetas que han entrado al desplazarse y a las que aún les falta lo que se pulsa.
///
/// Lo reciben cuando la página se para, unas pocas en cada fotograma, o todas a la vez en cuanto el usuario hace cualquier
/// otra cosa: un clic, una tecla o mover el ratón se atienden con las tarjetas ya completas, aunque la página siga en
/// marcha. Al abrir una página, o al llegar a una tarjeta con las flechas, no hay espera.
@MainActor
final class CardQueue {
    static let shared = CardQueue()
    /// Una fila. Más a la vez no cabe en un fotograma.
    static let batch = 6

    /// Una tarjeta que espera.
    final class Ticket {}

    private let isMoving: @MainActor () -> Bool
    private let stop: @MainActor () async -> Void
    private var waiting: [(ticket: Ticket, finish: @MainActor () -> Void)] = []
    private var task: Task<Void, Never>?
    private var monitor: Any?

    nonisolated init(
        isMoving: @escaping @MainActor () -> Bool = CardQueue.isScrolling,
        stop: @escaping @MainActor () async -> Void = { await MotionSettings.shared.settled(for: HoverGate.pause) }
    ) { (self.isMoving, self.stop) = (isMoving, stop) }

    /// El usuario se está desplazando con el ratón o con el trackpad. Con VoiceOver o Control por botón no cuenta: se
    /// mueven por lo que hay en la página, no por lo que se ve.
    private static func isScrolling() -> Bool {
        guard MotionSettings.shared.hasScrolled(within: HoverGate.pause), NSApp?.currentEvent?.type == .scrollWheel else { return false }
        return !NSWorkspace.shared.isVoiceOverEnabled && !NSWorkspace.shared.isSwitchControlEnabled
    }

    /// Una tarjeta nueva nace completa.
    var isFree: Bool { !isMoving() }
    var count: Int { waiting.count }

    func add(_ ticket: Ticket, finish: @escaping @MainActor () -> Void) {
        guard isMoving() else { return finish() }
        waiting.append((ticket, finish))
        listen()
        guard task == nil else { return }
        task = Task { [weak self, stop] in
            while let self, !waiting.isEmpty {
                await stop()
                self.finish(Self.batch)
                try? await Task.sleep(for: .milliseconds(16))
            }
            self?.task = nil
        }
    }

    /// Se ha ido antes de que le tocara.
    func remove(_ ticket: Ticket) {
        waiting.removeAll { $0.ticket === ticket }
        if waiting.isEmpty { ignore() }
    }

    func finish(_ count: Int = .max) {
        let ready = waiting.prefix(count)
        waiting.removeFirst(ready.count)
        if waiting.isEmpty { ignore() }
        for card in ready { card.finish() }
    }

    /// Todas, y antes de volver: lo siguiente que pase en la ventana ya las encuentra.
    func finish(in window: NSWindow?) {
        finish()
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    /// Lo que no es desplazarse no espera: cuando llega a la ventana, las tarjetas ya están completas.
    private func listen() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .mouseMoved, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.finish(in: event.window)
            }
            return event
        }
    }

    private func ignore() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
