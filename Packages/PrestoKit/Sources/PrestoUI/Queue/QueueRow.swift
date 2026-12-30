import SwiftUI

/// Fila del panel de la cola.
struct QueueRow: View {
    let entry: QueueEntry
    /// Del historial: ya ha sonado.
    let isPast: Bool
    let player: PlayerBarModel

    /// Con el tamaño de texto normal; crece con él.
    nonisolated static let height: CGFloat = 50

    @ScaledMetric(relativeTo: .body) private var height = Self.height

    var body: some View {
        let _ = BodyCount.add("QueueRow")
        HStack(spacing: 12) {
            ArtworkView(entry.artwork, side: 36, cornerRadius: 4).opacity(isPast ? 0.6 : 1)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(verbatim: entry.title).foregroundStyle(isPast ? .secondary : .primary)
                    if entry.isExplicit { ExplicitBadge() }
                }
                .font(.body)
                Text(verbatim: [entry.artist, entry.album].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " — "))
                    .font(.callout)
                    .foregroundStyle(isPast ? .tertiary : .secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Menu {
                QueueEntryMenu(id: entry.id, player: player)
            } label: {
                Image(systemName: "ellipsis").frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(.secondary)
            .help(L10n.more.text)
            .accessibilityLabel(L10n.more.text)
        }
        .frame(height: height)
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
        // Un solo elemento: se activa para reproducir y lleva el menú como acciones.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PlayerSpeech.entry(entry))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { player.playEntry(entry.id) }
        .accessibilityActions { QueueEntryMenu(id: entry.id, player: player) }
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
            }
        }
    }

    private func move(by step: Int) {
        withAnimation(PlayerMotion.control) { player.moveEntry(id, by: step) }
    }
}
