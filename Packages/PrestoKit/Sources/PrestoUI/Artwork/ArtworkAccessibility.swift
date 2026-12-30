import SwiftUI

extension View {
    /// La carátula de una cabecera, para VoiceOver: una imagen, «Carátula de X». Se lee igual con
    /// vídeo que sin él: el vídeo es un adorno y no añade nada.
    func artworkAccessibility(of title: String) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.artworkOf.text(title))
            .accessibilityAddTraits(.isImage)
    }

    /// Oscurece lo que hay detrás de un nombre blanco para que se lea sobre cualquier foto o
    /// fotograma. Mide lo que mida el texto, así que vale con dos líneas o con la letra más grande.
    /// `bottom` es el margen que el nombre lleva debajo: ahí se deshace, para acabar en el color de la página.
    func heroTextScrim(bottom: CGFloat) -> some View { modifier(HeroTextScrim(bottom: bottom)) }
}

struct HeroTextScrim: ViewModifier {
    let bottom: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    private static let fade: CGFloat = 48

    /// Negro que hace falta para que un texto grande blanco se lea sobre un fotograma **blanco**:
    /// 3:1, el mínimo para letra grande, y 7:1 con «Aumentar contraste».
    nonisolated static func opacity(_ contrast: ColorSchemeContrast) -> Double { contrast == .increased ? 0.66 : 0.43 }

    func body(content: Content) -> some View {
        let color = Color.black.opacity(Self.opacity(contrast))
        content
            .frame(maxWidth: .infinity)
            .background {
                VStack(spacing: 0) {
                    LinearGradient(colors: [color.opacity(0), color], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.fade)
                    color
                    LinearGradient(colors: [color, color.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: bottom)
                }
                .padding(.top, -Self.fade)
            }
    }
}
