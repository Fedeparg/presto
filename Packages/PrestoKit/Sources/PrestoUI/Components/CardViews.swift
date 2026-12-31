import SwiftUI

/// Tarjeta con carátula cuadrada o redonda y dos líneas de texto debajo.
/// Su altura depende solo del lado, para que filas y rejillas no tengan que medir nada. La de un
/// vídeo es apaisada y ocupa el mismo ancho.
struct MediaCardView: View {
    let card: MediaCard
    let side: CGFloat

    private static let textHeight: CGFloat = 32
    @TextScaled private var textHeight = Self.textHeight
    private static let textGap: CGFloat = 8

    static func height(side: CGFloat) -> CGFloat { side + textGap + textHeight }

    var body: some View {
        let _ = BodyCount.add("MediaCardView")
        let artworkSize = card.shape.size(width: side)
        CardLink(card: card) {
            VStack(alignment: card.shape == .circle ? .center : .leading, spacing: Self.textGap) {
                artwork(size: artworkSize)
                VStack(alignment: card.shape == .circle ? .center : .leading, spacing: 0) {
                    HStack(spacing: 5) {
                        Text(verbatim: card.title).foregroundStyle(.primary)
                        if card.isExplicit { ExplicitBadge() }
                    }
                    if let subtitle = card.subtitle {
                        Text(verbatim: subtitle).foregroundStyle(PageInk.secondary)
                    }
                }
                .prestoFont(.callout)
                // Una línea también ampliado: el hueco de debajo de la carátula es fijo.
                .lineLimit(1)
                .frame(width: side, alignment: card.shape == .circle ? .top : .topLeading)
                // Si el sistema agranda el texto, la tarjeta crece en vez de cortarlo.
                .frame(minHeight: textHeight, alignment: .top)
            }
            .contentShape(Rectangle())
        }
        .modifier(CardPlayButton(card: card, artworkSize: artworkSize))
        .modifier(LibraryCardMenu(card: card))
    }

    @ViewBuilder private func artwork(size: CGSize) -> some View {
        let still = ArtworkView(card.artwork, size: size, isCircle: card.shape == .circle, placeholder: card.shape.placeholder)
        // Artistas, emisoras y canciones no cargan ni con el modificador.
        if let motion = card.motion {
            still.animatedArtwork(motion, size: size, cornerRadius: still.cornerRadius, hasBorder: true)
        } else {
            still
        }
    }
}

/// Tarjeta grande vertical, como «Recomendaciones» en Inicio. El texto va debajo de la carátula, en lo que le
/// deja `PageLayout.largeCardHeight`; solo las imágenes verticales, hechas para eso, lo llevan encima.
struct LargeCardView: View {
    let card: MediaCard
    let size: CGSize

    private static let margin: CGFloat = 16

    var body: some View {
        let _ = BodyCount.add("LargeCardView")
        CardLink(card: card) {
            ZStack(alignment: .bottomLeading) {
                artwork
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(verbatim: card.title).prestoFont(.headline).lineLimit(2)
                        if card.isExplicit { ExplicitBadge() }
                    }
                    // Lo que se acorta si no cabe todo es el subtítulo.
                    .layoutPriority(1)
                    if let subtitle = card.subtitle {
                        Text(verbatim: subtitle).prestoFont(.subheadline).lineLimit(3).opacity(0.85)
                    }
                }
                .foregroundStyle(usesDarkText ? .black : .white)
                .frame(maxHeight: max(0, size.height - size.width - Self.margin), alignment: .bottom)
                .padding([.horizontal, .bottom], Self.margin)
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
            .contentShape(Rectangle())
        }
        // Arriba: abajo está el texto.
        .modifier(CardPlayButton(card: card, artworkSize: CGSize(width: size.width, height: CardPlayButton.side + 2 * CardPlayButton.margin)))
        .modifier(LibraryCardMenu(card: card))
    }

    private var background: HexColor? { HexColor(card.artwork?.backgroundHex) }

    /// Las imágenes verticales llenan la tarjeta; las cuadradas van arriba y el resto
    /// continúa con su color de fondo.
    private var isPortrait: Bool {
        guard let width = card.artwork?.width, let height = card.artwork?.height else { return false }
        return Double(height) > Double(width) * 1.15
    }

    private var usesDarkText: Bool { !isPortrait && background?.isLight == true }

    @ViewBuilder private var artwork: some View {
        if isPortrait {
            ArtworkView(card.artwork, size: size, cornerRadius: 0, hasBorder: false)
                .animatedArtwork(card.motion.map { MotionSource(kind: $0.kind, id: $0.id, isTall: true) }, size: size)
            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
        } else if card.artwork?.urlTemplate.isEmpty != false {
            (background?.color ?? Color(white: 0.25)).overlay {
                Image(systemName: "music.note").font(.system(size: 80, weight: .light)).foregroundStyle(usesDarkText ? .black.opacity(0.25) : .white.opacity(0.25))
            }
        } else {
            let color = background?.color ?? Color(white: 0.25)
            ZStack(alignment: .top) {
                color
                ArtworkView(card.artwork, side: size.width, cornerRadius: 0, hasBorder: false)
                    .animatedArtwork(card.motion, size: CGSize(width: size.width, height: size.width))
                // Se funde con el color en el último tercio de la carátula, que es cuadrada.
                LinearGradient(
                    stops: [.init(color: color.opacity(0), location: 0.6 * size.width / size.height), .init(color: color, location: size.width / size.height)],
                    startPoint: .top, endPoint: .bottom
                )
            }
        }
    }
}

/// Clic para navegar, con precarga al pasar el ratón. Las tarjetas que no tienen página
/// (una canción, una emisora) se reproducen al pulsarlas.
struct CardLink<Label: View>: View {
    let card: MediaCard
    @ViewBuilder let label: Label

    @Environment(RootModel.self) private var root

    var body: some View {
        if card.playsOnClick {
            Button { root.source.play(card) } label: { label }
                .buttonStyle(CardButtonStyle())
                // Una canción suelta se deja lista con el ratón encima, como las filas.
                .onHover { inside in
                    guard case .track(let track) = card.playable else { return }
                    let route = root.navigation.current.route
                    if inside { root.source.prepare(track, in: route) } else { root.source.cancelPreparation(of: track) }
                }
        } else if let route = card.route {
            Button { root.open(route) } label: { label }
                .buttonStyle(CardButtonStyle())
                .onHover { root.prefetcher.hover(route, isInside: $0) }
        } else {
            // Sin nada que hacer al pulsarla, pero se lee de una vez, como las demás.
            label.accessibilityElement(children: .combine)
        }
    }
}

/// Sin adornos: solo se oscurece un poco mientras se pulsa.
private struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.brightness(configuration.isPressed ? -0.12 : 0)
    }
}

/// Botón de reproducir sobre la carátula, con el ratón encima o con el foco del teclado en la tarjeta: el
/// tabulador pasa de la tarjeta al botón. VoiceOver lo tiene como una acción de la tarjeta. Va por fuera del
/// enlace de la tarjeta para que pulsarlo no la abra.
struct CardPlayButton: ViewModifier {
    let card: MediaCard
    /// Zona de la tarjeta, desde arriba, en cuya esquina inferior izquierda va el botón.
    let artworkSize: CGSize

    static let side: CGFloat = 32
    static let margin: CGFloat = 10

    @Environment(RootModel.self) private var root
    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        if card.isPlayable {
            content
                .overlay(alignment: .topLeading) {
                    if isHovering || isFocused || UIAutomation.simulatesHover {
                        Button { root.source.play(card) } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(.white)
                                .frame(width: Self.side, height: Self.side)
                                .background(.black.opacity(0.55), in: .circle)
                                .contentShape(.circle)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHidden(true)
                        .padding(.leading, Self.margin)
                        .padding(.top, artworkSize.height - Self.side - Self.margin)
                    }
                }
                .focused($isFocused)
                .onHover { isHovering = $0 }
                .accessibilityAction(named: Text(verbatim: L10n.play.text)) { root.source.play(card) }
        } else {
            content
        }
    }
}
