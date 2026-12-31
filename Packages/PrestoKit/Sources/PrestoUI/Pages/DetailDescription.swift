import SwiftUI

/// La descripción de un álbum o de una playlist: tres líneas y, si no cabe, «MÁS», que la enseña entera.
struct DetailDescription: View {
    let title: String
    let text: String
    var alignment = TextAlignment.leading

    @Environment(\.windowColorScheme) private var windowScheme
    @State private var shownHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0
    @State private var moreSize = CGSize.zero
    @State private var isOpen = false

    /// Más ancha, el ojo se pierde al volver a la línea siguiente.
    static let maxWidth: CGFloat = 560
    static let lines = 3

    private var isTruncated: Bool { fullHeight > shownHeight + 1 }

    var body: some View {
        Text(verbatim: text)
            .prestoFont(.callout)
            .foregroundStyle(PageInk.secondary)
            .multilineTextAlignment(alignment)
            .prestoLineLimit(Self.lines)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shownHeight = $0 }
            // El final de la última línea se desvanece debajo de «MÁS».
            .mask { TailMask(hole: isTruncated ? moreSize : .zero) }
            .background { whole }
            .overlay(alignment: .bottomTrailing) { if isTruncated { more } }
            .frame(maxWidth: Self.maxWidth, alignment: alignment == .center ? .center : .leading)
    }

    /// Lo que mediría sin tope de líneas. No se pinta ni se lee.
    private var whole: some View {
        Text(verbatim: text)
            .prestoFont(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
            .hidden()
            .accessibilityHidden(true)
    }

    private var more: some View {
        Button { isOpen = true } label: {
            // `textCase` pondría también en mayúsculas lo que lee VoiceOver.
            Text(verbatim: L10n.more.text.uppercased(with: L10n.locale)).prestoFont(.callout.weight(.semibold)).padding(.leading, 4).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { moreSize = $0 }
        .accessibilityLabel(L10n.descriptionShowAll.text)
        .accessibilityInputLabels([Text(verbatim: L10n.more.text), Text(verbatim: L10n.descriptionShowAll.text)])
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            DescriptionPopover(title: title, text: text).environment(\.colorScheme, windowScheme)
        }
    }
}

struct DescriptionPopover: View {
    let title: String
    let text: String

    @TextScaled private var width = 400.0

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: title).prestoFont(.headline).accessibilityAddTraits(.isHeader)
                Text(verbatim: text).prestoFont(.body)
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: min(width, 640))
        .frame(maxHeight: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Todo menos la esquina de abajo a la derecha, con el borde de ese hueco desvanecido.
private struct TailMask: View {
    let hole: CGSize

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
            if hole != .zero {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 28)
                    Color.clear.frame(width: hole.width)
                }
                .frame(height: hole.height)
            }
        }
    }
}
