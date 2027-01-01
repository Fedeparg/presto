import SwiftUI

/// Fila del panel de la cola. Como en Música, a la derecha lleva siempre su «…», y la duración va en la ayuda.
struct QueueRow: View {
    let entry: QueueEntry
    /// Del historial: ya ha sonado.
    let isPast: Bool
    let player: PlayerBarModel
    private let hands: CardHands

    /// Con el tamaño de texto normal; crece con él.
    nonisolated static let height: CGFloat = 50

    @Environment(\.textScale) private var textScale
    /// Ya está el menú del «…». Hasta que hace falta se ve solo su dibujo, como en las tarjetas (`CardHands`): los de todas
    /// las filas a la vista eran una parte de lo que tardaba en abrirse la cola.
    @State private var hasMenu: Bool
    /// El `body` no los lee, así que usarlos no repinta nada.
    @State private var ticket = CardHands.Ticket()
    @State private var gate = HoverGate()

    init(entry: QueueEntry, isPast: Bool, player: PlayerBarModel, hands: CardHands = .shared) {
        (self.entry, self.isPast, self.player, self.hands) = (entry, isPast, player, hands)
        _hasMenu = State(initialValue: hands.areNeeded)
    }

    /// Lo que crece son las líneas de texto, no los márgenes.
    nonisolated static func height(textScale: CGFloat) -> CGFloat {
        (height + 36 * (textScale - 1) + (isTall(textScale: textScale) ? 18 * textScale : 0)).rounded()
    }

    /// Con el texto muy ampliado, en una línea solo caben unas pocas letras: el título ocupa dos. Todas las filas
    /// miden lo mismo, que es con lo que cuenta `QueueViewport`.
    nonisolated static func isTall(textScale: CGFloat) -> Bool { textScale >= 1.5 }

    var body: some View {
        let _ = BodyCount.add("QueueRow")
        HStack(spacing: 8) {
            ArtworkView(entry.artwork, side: 36, cornerRadius: 4).opacity(isPast ? 0.6 : 1)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(verbatim: entry.title).foregroundStyle(isPast ? .secondary : .primary).lineLimit(Self.isTall(textScale: textScale) ? 2 : 1)
                    if entry.isExplicit { ExplicitBadge() }
                }
                .prestoFont(.body)
                Text(verbatim: PlayerSpeech.byline(entry))
                    .prestoFont(.callout)
                    .foregroundStyle(isPast ? .tertiary : .secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            .padding(.leading, 4)
            if hasMenu { menu } else { dots }
        }
        .frame(height: Self.height(textScale: textScale))
        .contentShape(Rectangle())
        .onHover { inside in
            hands.point(at: inside ? ticket : nil, leaving: ticket)
            gate.hover(inside) { if $0 { mountMenu() } }
        }
        .onAppear { if !hasMenu { hands.add(ticket, finish: mountMenu) } }
        .onDisappear {
            gate.forget()
            hands.remove(ticket)
        }
        .help(PlayerSpeech.help(entry))
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
        // Un solo elemento: se activa para reproducir y lleva el menú como acciones.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PlayerSpeech.entry(entry))
        .accessibilityValue(Text(QueueEntrySpeech.Input(durationMs: entry.durationMs, isPast: isPast), format: QueueEntrySpeech()))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { player.playEntry(entry.id) }
        .accessibilityActions { QueueEntryMenu(id: entry.id, player: player, isForVoiceOver: true) }
    }

    private func mountMenu() {
        hands.remove(ticket)
        if !hasMenu { hasMenu = true }
    }

    private var dots: some View {
        Image(systemName: "ellipsis").prestoFont(.body).frame(minWidth: 22, minHeight: 22).contentShape(Rectangle()).foregroundStyle(.secondary)
    }

    private var menu: some View {
        Menu {
            QueueEntryMenu(id: entry.id, player: player)
        } label: {
            Image(systemName: "ellipsis").prestoFont(.body).frame(minWidth: 22, minHeight: 22).contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
        .help(L10n.more.text)
    }
}

/// Lo que VoiceOver dice de una entrada además del título: lo que dura y si ya ha sonado, que a la vista solo es un
/// tono más apagado. Es un formato para que SwiftUI no lo componga hasta que alguien lo lea.
struct QueueEntrySpeech: FormatStyle {
    struct Input: Hashable {
        var durationMs: Int?
        var isPast = false
    }

    func format(_ input: Input) -> String {
        [input.durationMs.map(TrackSpeech.spoken(milliseconds:)), input.isPast ? L10n.alreadyPlayed.text : nil].compactMap(\.self).joined(separator: ", ")
    }
}

/// Lo que se puede hacer con una entrada: en su botón «…», en el menú contextual y como acciones de VoiceOver.
struct QueueEntryMenu: View {
    /// Las suyas. El sitio de cada una lo dice `MenuKind.order`.
    enum Order: Hashable {
        case play
        /// Lo mismo que arrastrar, para quien usa el teclado o VoiceOver.
        case move(Int)
        case remove

        var kind: MenuKind {
            switch self {
            case .play: .play
            case .move: .moveInQueue
            case .remove: .removeFromQueue
            }
        }
    }

    let id: QueueEntry.ID
    let player: PlayerBarModel
    /// Como acciones: sin separadores, que con ellos no sale ninguna, y de la última a la primera (ver `MenuActions`).
    var isForVoiceOver = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let groups = Self.groups(id, in: player)
        if isForVoiceOver {
            ForEach(groups.joined().reversed(), id: \.self) { item($0) }
        } else {
            MenuSections(groups: groups) { item($0) }.labelStyle(.titleAndIcon)
        }
    }

    @ViewBuilder private func item(_ order: Order) -> some View {
        switch order {
        case .play:
            Button { player.playEntry(id) } label: { MenuLabel(title: L10n.play.text, kind: .play) }.disabled(player.actions.playEntry == nil)
        case .move(let step): Button((step < 0 ? L10n.moveUp : .moveDown).text) { move(by: step) }
        case .remove:
            Button(L10n.removeFromQueue.text) {
                withAnimation(PlayerMotion.moving(PlayerMotion.control, reduceMotion: reduceMotion)) { player.removeEntry(id) }
                QueueSpeech.removed()
            }
        }
    }

    static func groups(_ id: QueueEntry.ID, in player: PlayerBarModel) -> [[Order]] {
        var offered: [Order] = [.play]
        offered += [-1, 1].filter { player.canMoveEntry(id, by: $0) }.map(Order.move)
        if player.actions.removeEntry != nil, player.queue.upcoming.contains(where: { $0.id == id }) { offered.append(.remove) }
        return MenuKind.arranged(offered, by: \.kind)
    }

    private func move(by step: Int) {
        withAnimation(PlayerMotion.moving(PlayerMotion.control, reduceMotion: reduceMotion)) { player.moveEntry(id, by: step) }
        QueueSpeech.moved(id, in: player.queue)
    }
}

/// Lo que se le dice a VoiceOver al cambiar la cola con sus órdenes: el cursor se queda donde estaba, o se va
/// con lo que se ha quitado, y nada más lo cuenta.
@MainActor
enum QueueSpeech {
    static func removed() { Announcer.post(L10n.removedFromQueue.text) }
    static func cleared() { Announcer.post(L10n.queueCleared.text) }

    static func moved(_ id: QueueEntry.ID, in queue: QueueDisplay) {
        guard let index = queue.upcoming.firstIndex(where: { $0.id == id }) else { return }
        let position = [index + 1, queue.upcoming.count].map { $0.formatted(.number.locale(L10n.locale)) }
        Announcer.post(L10n.queuePosition.text(position[0], position[1]))
    }
}
