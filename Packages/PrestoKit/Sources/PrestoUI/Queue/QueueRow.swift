import SwiftUI

/// Fila del panel de la cola. Como en Música, a la derecha lleva siempre su «…», y la duración va en la ayuda.
struct QueueRow: View {
    let entry: QueueEntry
    /// Del historial: ya ha sonado.
    let isPast: Bool
    let player: PlayerBarModel

    /// Con el tamaño de texto normal; crece con él.
    nonisolated static let height: CGFloat = 50

    @Environment(\.textScale) private var textScale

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
            menu
        }
        .frame(height: Self.height(textScale: textScale))
        .contentShape(Rectangle())
        .help(PlayerSpeech.help(entry))
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
        // Un solo elemento: se activa para reproducir y lleva el menú como acciones.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PlayerSpeech.entry(entry))
        .accessibilityValue(Text(QueueEntrySpeech.Input(durationMs: entry.durationMs, isPast: isPast), format: QueueEntrySpeech()))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { player.playEntry(entry.id) }
        .accessibilityActions { QueueEntryMenu(id: entry.id, player: player) }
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

/// Lo que se puede hacer con una entrada: en su botón «…» y en el menú contextual.
struct QueueEntryMenu: View {
    let id: QueueEntry.ID
    let player: PlayerBarModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(L10n.play.text, systemImage: "play") { player.playEntry(id) }
            .disabled(player.actions.playEntry == nil)
        // Lo mismo que arrastrar, para quien usa el teclado o VoiceOver.
        if player.canMoveEntry(id, by: -1) {
            Button(L10n.moveUp.text, systemImage: "arrow.up") { move(by: -1) }
        }
        if player.canMoveEntry(id, by: 1) {
            Button(L10n.moveDown.text, systemImage: "arrow.down") { move(by: 1) }
        }
        if player.actions.removeEntry != nil, player.queue.upcoming.contains(where: { $0.id == id }) {
            Button(L10n.removeFromQueue.text, systemImage: "minus.circle") {
                withAnimation(PlayerMotion.moving(PlayerMotion.control, reduceMotion: reduceMotion)) { player.removeEntry(id) }
                QueueSpeech.removed()
            }
        }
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
