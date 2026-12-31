import SwiftUI

/// La «E» de contenido explícito.
struct ExplicitBadge: View {
    var size: CGFloat = 9

    var body: some View {
        Image(systemName: "e.square.fill")
            .prestoFont(.system(size: size))
            .foregroundStyle(PageInk.secondary)
            .accessibilityLabel(L10n.explicit.text)
    }
}
