import SwiftUI

/// Página de un artista: la foto de lado a lado, con el nombre y los botones encima, y sus filas.
/// Sin foto, el nombre va como título de página.
struct ArtistPage: View {
    let header: ArtistHeader
    let shelves: [Shelf]
    let page: PageModel

    @Environment(\.pageLayout) private var layout

    var body: some View {
        let _ = BodyCount.add("ArtistPage")
        GeometryReader { proxy in
            ScrollViewReader { reader in
                PageScrollView(page: page) {
                    LazyVStack(alignment: .leading, spacing: Self.spacing) {
                        if header.artwork != nil {
                            ArtistHero(header: header, width: layout.width, pageHeight: proxy.size.height + proxy.safeAreaInsets.top)
                        } else {
                            VStack(alignment: .leading, spacing: 12) {
                                PageTitle(title: header.name)
                                ArtistActions(header: header).padding(.horizontal, PageLayout.margin)
                            }
                        }
                        if let highlights = header.highlights {
                            ArtistHighlightsView(highlights: highlights, page: page) { reader.scrollTo(ArtistHighlightsView.songsID) }
                        }
                        ForEach(uniqueItems(shelves)) { ShelfView(shelf: $0.value, page: page).preparesNext(after: $0.index, in: shelves) }
                    }
                    // La foto empieza en el borde de la ventana, por debajo de la barra de herramientas.
                    .padding(.top, header.artwork == nil ? 0 : -proxy.safeAreaInsets.top)
                }
                // Las canciones populares caben enteras: en vertical basta con llevarlas a la vista.
                .modifier(TrackReveal(page: page) { _ in reader.scrollTo(ArtistHighlightsView.songsID) })
            }
        }
    }

    /// Separación entre las filas.
    static let spacing: CGFloat = 26
}

struct ArtistHero: View {
    let header: ArtistHeader
    let width: CGFloat
    /// Lo que hay de alto en la ventana.
    var pageHeight = CGFloat.infinity

    /// Para que el esqueleto mida lo mismo antes de conocer el margen de la ventana.
    static let toolbarHeight: CGFloat = 52
    /// Con un panel abierto, la página se queda en esto y el nombre no cabe a su tamaño.
    private static let narrowWidth: CGFloat = 540
    /// Tope de píxeles de ancho de la foto: a 2× serían más de 7 MB decodificados.
    private static let maximumPixelWidth: CGFloat = 1600
    /// La foto se pide en escalones de este tamaño, para no pedir una distinta por cada punto.
    private static let step: CGFloat = 64
    /// Parte de la ventana que ocupa como mucho, la de Música: siempre asoma lo que hay debajo.
    private static let share: CGFloat = 0.63

    static func height(width: CGFloat, pageHeight: CGFloat = .infinity) -> CGFloat {
        let photo = min(560, max(320, width * 0.48))
        return min(photo, max(280, pageHeight * share)).rounded()
    }

    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @TextScaled private var nameSize = 44.0

    var body: some View {
        let height = Self.height(width: width, pageHeight: pageHeight)
        let requested = CGSize(width: (width / Self.step).rounded(.up) * Self.step, height: (height / Self.step).rounded(.up) * Self.step)
        ArtworkView(header.artwork, size: requested, cornerRadius: 0, hasBorder: false, placeholder: "music.microphone")
            .environment(\.displayScale, min(displayScale, Self.maximumPixelWidth / requested.width))
            .frame(width: width, height: height)
            .animatedArtwork(header.motion, size: CGSize(width: width, height: height))
            .clipped()
            // La prolonga, reflejada y desenfocada, por debajo de la barra lateral, como en Música.
            .backgroundExtensionEffect()
            .overlay {
                // Oscurece la parte del nombre, para que se lea sobre cualquier foto.
                let shade = contrast == .increased ? 0.8 : 0.55
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.45),
                        .init(color: .black.opacity(shade), location: 0.85),
                        .init(color: .black.opacity(colorScheme == .dark ? shade : 0.65), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                // En oscuro además se funde con el fondo de la página.
                if colorScheme == .dark {
                    Rectangle().fill(.windowBackground).mask {
                        LinearGradient(stops: [.init(color: .clear, location: 0.85), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom)
                    }
                }
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 12) {
                    Text(verbatim: header.name)
                        .font(.system(size: width < Self.narrowWidth ? (nameSize * 0.7).rounded() : nameSize, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.4), radius: 8, y: 2)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.5)
                        .accessibilityAddTraits(.isHeader)
                    // Sobre la foto oscurecida, los colores del modo oscuro.
                    ArtistActions(header: header, isCentered: true).environment(\.colorScheme, .dark)
                }
                .padding(.horizontal, PageLayout.margin)
                .padding(.bottom, 22)
                // Antes del marco, que ocupa casi toda la foto: después, la oscurecería entera.
                .heroTextScrim(bottom: 22)
                // Con el texto grande, el nombre encoge antes que salirse por arriba de la foto.
                .frame(maxHeight: height - Self.toolbarHeight, alignment: .bottom)
            }
    }
}
