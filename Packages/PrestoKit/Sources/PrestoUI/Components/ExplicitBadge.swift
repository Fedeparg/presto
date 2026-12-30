import SwiftUI

/// La «E» de contenido explícito.
struct ExplicitBadge: View {
    var size: CGFloat = 9

    var body: some View {
        Text(verbatim: "E")
            .font(.system(size: size * 0.8, weight: .bold))
            .foregroundStyle(.background)
            .frame(width: size, height: size)
            .background(.secondary, in: RoundedRectangle(cornerRadius: size * 0.2))
            .accessibilityLabel(L10n.explicit.text)
    }
}
