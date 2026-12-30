import SwiftUI

/// Página de un artista con foto: la imagen de lado a lado, con el nombre encima, y sus filas.
struct ArtistPage: View {
    let header: ArtistHeader
    let shelves: [Shelf]
    let page: PageModel

    @Environment(\.pageLayout) private var layout

    var body: some View {
        let _ = BodyCount.add("ArtistPage")
        GeometryReader { proxy in
            PageScrollView(page: page) {
                LazyVStack(alignment: .leading, spacing: 26) {
                    ArtistHero(header: header, width: layout.width)
                    ForEach(uniqueItems(shelves)) { ShelfView(shelf: $0.value, page: page) }
                }
                // La foto empieza en el borde de la ventana, por debajo de la barra de herramientas.
                .padding(.top, -proxy.safeAreaInsets.top)
            }
        }
    }
}

struct ArtistHero: View {
    let header: ArtistHeader
    let width: CGFloat

    /// Para que el esqueleto mida lo mismo antes de conocer el margen de la ventana.
    static let toolbarHeight: CGFloat = 52
    /// Tope de píxeles de ancho de la foto: a 2× serían más de 7 MB decodificados.
    private static let maximumPixelWidth: CGFloat = 1600
    /// La foto se pide en escalones de este ancho, para no pedir una distinta por cada punto.
    private static let widthStep: CGFloat = 64

    static func height(width: CGFloat) -> CGFloat { min(440, max(280, (width * 0.36).rounded())) }

    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let height = Self.height(width: width)
        let requested = (width / Self.widthStep).rounded(.up) * Self.widthStep
        ArtworkView(header.artwork, size: CGSize(width: requested, height: height), cornerRadius: 0, hasBorder: false, placeholder: "music.microphone")
            .environment(\.displayScale, min(displayScale, Self.maximumPixelWidth / requested))
            .frame(width: width, height: height)
            .animatedArtwork(header.motion, size: CGSize(width: width, height: height))
            .clipped()
            .overlay {
                // Oscurece la parte del nombre, para que se lea sobre cualquier foto. En oscuro
                // además se funde con el fondo de la página.
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.45),
                        .init(color: .black.opacity(0.55), location: 0.85),
                        .init(color: colorScheme == .dark ? Color(nsColor: .windowBackgroundColor) : .black.opacity(0.65), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .overlay(alignment: .bottom) {
                Text(verbatim: header.name)
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.4), radius: 8, y: 2)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, PageLayout.margin)
                    .padding(.bottom, 22)
                    .accessibilityAddTraits(.isHeader)
                    .heroTextScrim(bottom: 22)
            }
    }
}
