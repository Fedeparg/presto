import SwiftUI

/// Fila del panel de la cola.
struct QueueRow: View {
    let entry: QueueEntry
    /// Del historial: ya ha sonado.
    let isPast: Bool
    let player: PlayerBarModel
    let selection: QueueSelection

    @State private var isHovering = false

    /// Con el tamaño de texto normal; crece con él.
    nonisolated static let height: CGFloat = 50

    @Environment(\.textScale) private var textScale

    /// Lo que crece son las líneas de texto, no los márgenes.
    nonisolated static func height(textScale: CGFloat) -> CGFloat {
        (height + 36 * (textScale - 1) + (isTall(textScale: textScale) ? 18 * textScale : 0)).rounded()
    }

    /// Con el texto muy ampliado, en una línea solo caben unas pocas letras: el título ocupa dos y la duración
    /// baja a la del artista. Todas las filas miden lo mismo, que es con lo que cuenta `QueueViewport`.
    nonisolated static func isTall(textScale: CGFloat) -> Bool { textScale >= 1.5 }

    var body: some View {
        let _ = BodyCount.add("QueueRow")
        let isTall = Self.isTall(textScale: textScale)
        let showsMenu = isHovering || selection.entry == entry.id || UIAutomation.simulatesHover
        HStack(spacing: 8) {
            ArtworkView(entry.artwork, side: 36, cornerRadius: 4).opacity(isPast ? 0.6 : 1)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(verbatim: entry.title).foregroundStyle(isPast ? .secondary : .primary).lineLimit(isTall ? 2 : 1)
                    if entry.isExplicit { ExplicitBadge() }
                }
                .prestoFont(.body)
                HStack(spacing: 8) {
                    Text(verbatim: [entry.artist, entry.album].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " — "))
                        .prestoFont(.callout)
                        .foregroundStyle(isPast ? .tertiary : .secondary)
                        .frame(maxWidth: isTall ? .infinity : nil, alignment: .leading)
                    if isTall { duration.layoutPriority(1) }
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            .padding(.leading, 4)
            if showsMenu { menu }
            if !isTall { duration }
        }
        .frame(height: Self.height(textScale: textScale))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
        // Un solo elemento: se activa para reproducir y lleva el menú como acciones.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(entry, format: QueueEntryFormat()))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { player.playEntry(entry.id) }
        .accessibilityActions { QueueEntryMenu(id: entry.id, player: player) }
    }

    @ViewBuilder private var duration: some View {
        if let duration = entry.durationMs {
            Text(verbatim: DurationText.format(milliseconds: duration))
                .prestoFont(.callout.monospacedDigit())
                .foregroundStyle(isPast ? .tertiary : .secondary)
        }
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

/// Lo que se puede hacer con una entrada: en su botón «…» y en el menú contextual.
struct QueueEntryMenu: View {
    let id: QueueEntry.ID
    let player: PlayerBarModel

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
                withAnimation(PlayerMotion.control) { player.removeEntry(id) }
                QueueSpeech.removed()
            }
        }
    }

    private func move(by step: Int) {
        withAnimation(PlayerMotion.control) { player.moveEntry(id, by: step) }
        QueueSpeech.moved(id, in: player.queue)
    }
}

/// Lo que se le dice a VoiceOver al cambiar la cola con sus órdenes: el cursor se queda donde estaba, o se va
/// con lo que se ha quitado, y nada más lo cuenta.
@MainActor
enum QueueSpeech {
    static func removed() { Announcer.post(L10n.removedFromQueue.text) }
    static func cleared() { Announcer.post(L10n.queueCleared.text) }

    static func moved(_ id: QueueEntry.ID, in queue: PlaybackQueue) {
        guard let index = queue.upcoming.firstIndex(where: { $0.id == id }) else { return }
        let position = [index + 1, queue.upcoming.count].map { $0.formatted(.number.locale(L10n.locale)) }
        Announcer.post(L10n.queuePosition.text(position[0], position[1]))
    }
}
