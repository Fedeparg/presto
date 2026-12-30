import SwiftUI

/// Fila del panel de la cola.
struct QueueRow: View {
    let entry: QueueEntry
    /// Del historial: ya ha sonado.
    let isPast: Bool
    let player: PlayerBarModel

    static let height: CGFloat = 50

    var body: some View {
        let _ = BodyCount.add("QueueRow")
        HStack(spacing: 12) {
            ArtworkView(entry.artwork, side: 36, cornerRadius: 4).opacity(isPast ? 0.6 : 1)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(verbatim: entry.title).foregroundStyle(isPast ? .secondary : .primary)
                    if entry.isExplicit { ExplicitBadge() }
                }
                .font(.system(size: 13))
                Text(verbatim: [entry.artist, entry.album].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " — "))
                    .font(.system(size: 12))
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
        .frame(height: Self.height)
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
        .accessibilityElement(children: .combine)
    }
}

/// Lo que se puede hacer con una entrada: en su botón «…» y en el menú contextual.
struct QueueEntryMenu: View {
    let id: QueueEntry.ID
    let player: PlayerBarModel

    var body: some View {
        Button(L10n.play.text, systemImage: "play") { player.playEntry(id) }
            .disabled(player.actions.playEntry == nil)
        if player.actions.removeEntry != nil, player.queue.upcoming.contains(where: { $0.id == id }) {
            Button(L10n.removeFromQueue.text, systemImage: "minus.circle") {
                withAnimation(PlayerMotion.control) { player.removeEntry(id) }
            }
        }
    }
}
