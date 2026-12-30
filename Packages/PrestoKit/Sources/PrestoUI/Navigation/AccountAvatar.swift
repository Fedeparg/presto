import SwiftUI

/// La foto de la cuenta, sus iniciales o, si no se sabe el nombre, un símbolo. Decorativo: el nombre va al lado.
struct AccountAvatar: View {
    let account: SidebarAccount
    let side: CGFloat

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if let artwork = account.artwork {
            ArtworkView(artwork, side: side, isCircle: true, placeholder: "person.crop.circle")
        } else if account.initials.isEmpty {
            Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary).frame(width: side, height: side).accessibilityHidden(true)
        } else {
            Text(verbatim: account.initials)
                // Va dentro de un círculo de tamaño fijo: crece con él, no con el texto.
                .font(.system(size: side * 0.43, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: side, height: side)
                .background(color.gradient, in: .circle)
                .accessibilityHidden(true)
        }
    }

    private var color: Color {
        contrast == .increased ? Color.indigo.mix(with: .black, by: 0.4) : Color.indigo.mix(with: .gray, by: 0.5)
    }
}
