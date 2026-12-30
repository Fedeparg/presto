import SwiftUI

/// Fila del panel de la cola.
struct QueueRow: View {
    let entry: QueueEntry
    let position: QueueLayout.Position
    let player: PlayerBarModel
    let panel: QueuePanelModel

    @State private var isHovering = false

    var body: some View {
        let _ = BodyCount.add("QueueRow")
        let isSelected = panel.selection == entry.id
        let drag = index == nil ? nil : panel.drag
        let shift = CGFloat(index.flatMap { drag?.shift(of: $0) } ?? 0) * QueueLayout.rowHeight
        QueueRowContent(entry: entry, isSelected: isSelected, isPast: index == nil, showsRemove: canRemove && (isHovering || UIAutomation.simulatesHover) && drag == nil) {
            player.removeEntry(entry.id)
        }
        .opacity(drag?.entry.id == entry.id ? 0 : 1)
        .offset(y: shift)
        // Sin arrastre no se anima: al soltar, la fila ya está en su sitio nuevo.
        .animation(drag == nil ? nil : .snappy(duration: 0.18), value: shift)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button(L10n.play.text) { player.playEntry(entry.id) }.disabled(player.actions.playEntry == nil)
            if canRemove { Button(L10n.removeFromQueue.text) { player.removeEntry(entry.id) } }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { player.playEntry(entry.id) }
    }

    /// Puesto en «a continuación»; `nil` si es del historial.
    private var index: Int? {
        if case .upcoming(let index) = position { index } else { nil }
    }

    private var canRemove: Bool { index != nil && player.actions.removeEntry != nil }
}

/// Copia de la fila arrastrada, que sigue al ratón por encima de las demás. No es la fila
/// misma porque esta puede salir de la parte visible mientras la lista avanza sola.
struct DraggedRow: View {
    let panel: QueuePanelModel

    var body: some View {
        if let drag = panel.drag {
            QueueRowContent(entry: drag.entry, isSelected: true, isPast: false, showsRemove: false) {}
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                .offset(y: panel.dragTop)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct QueueRowContent: View {
    let entry: QueueEntry
    let isSelected: Bool
    let isPast: Bool
    let showsRemove: Bool
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(entry.artwork, side: 36, cornerRadius: 4).opacity(isPast ? 0.6 : 1)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(verbatim: entry.title).foregroundStyle(isSelected ? AnyShapeStyle(.white) : isPast ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    if entry.isExplicit { ExplicitBadge() }
                }
                .font(.system(size: 13))
                Text(verbatim: [entry.artist, entry.album].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " — ")).font(.system(size: 12))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsRemove {
                Button(action: remove) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.removeFromQueue.text)
                .accessibilityLabel(L10n.removeFromQueue.text)
            } else if let duration = entry.durationMs {
                Text(verbatim: DurationText.format(milliseconds: duration)).font(.system(size: 11).monospacedDigit())
            }
        }
        .lineLimit(1)
        .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.85)) : isPast ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
        .padding(.horizontal, 8)
        .frame(height: QueueLayout.rowHeight)
        .background {
            if isSelected { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor) }
        }
        .overlay(alignment: .bottom) {
            if !isSelected { Rectangle().fill(.separator).frame(height: 0.5).padding(.leading, 56).padding(.trailing, 8) }
        }
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
    }
}
