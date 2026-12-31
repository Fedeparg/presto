import SwiftUI

/// Tarjeta con carátula cuadrada o redonda y dos líneas de texto debajo.
/// Su altura depende solo del lado, para que filas y rejillas no tengan que medir nada. La de un
/// vídeo es apaisada y ocupa el mismo ancho.
struct MediaCardView: View {
    let card: MediaCard
    let side: CGFloat

    @Environment(\.textScale) private var textScale

    private static let lineHeight: CGFloat = 16
    private static let textGap: CGFloat = 8

    /// Líneas que caben a cada texto. Ampliado se parte antes de cortarse, y el hueco de debajo de la
    /// carátula crece con él.
    static func lines(textScale: CGFloat) -> Int { textScale > 1 ? 2 : 1 }
    private static func textHeight(textScale: CGFloat) -> CGFloat { (2 * lineHeight * CGFloat(lines(textScale: textScale)) * textScale).rounded() }
    static func height(side: CGFloat, textScale: CGFloat) -> CGFloat { side + textGap + textHeight(textScale: textScale) }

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
                    // Si no cabe todo, lo que se acorta es el subtítulo.
                    .layoutPriority(1)
                    if let subtitle = card.subtitle {
                        Text(verbatim: subtitle).foregroundStyle(.secondary)
                    }
                }
                .prestoFont(.callout)
                .lineLimit(Self.lines(textScale: textScale))
                .multilineTextAlignment(card.shape == .circle ? .center : .leading)
                .frame(width: side, alignment: card.shape == .circle ? .top : .topLeading)
                .frame(minHeight: Self.textHeight(textScale: textScale), alignment: .top)
            }
            .contentShape(Rectangle())
        }
        .modifier(CardPlayButton(card: card, artworkSize: artworkSize))
        .modifier(LibraryCardMenu(card: card))
        .modifier(CardHelp(card: card))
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

/// El título y el subtítulo enteros al parar el ratón encima: en la tarjeta pueden ir cortados.
struct CardHelp: ViewModifier {
    let card: MediaCard

    static func text(_ card: MediaCard) -> String { [card.title, card.subtitle].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " — ") }

    func body(content: Content) -> some View {
        content
            .help(Self.text(card))
            // `help` es también la pista de VoiceOver, que ya ha leído las dos cosas: la pista es para decir que
            // pulsarla no abre nada, sino que suena.
            .accessibilityHint(card.playsOnClick ? L10n.play.text : "")
    }
}

/// Tarjeta grande vertical, como «Recomendaciones» en Inicio. El texto va debajo de la carátula, en lo que le
/// deja `PageLayout.largeCardHeight`; solo las imágenes verticales, hechas para eso, lo llevan encima.
struct LargeCardView: View {
    let card: MediaCard
    let size: CGSize

    @Environment(\.colorSchemeContrast) private var contrast

    private static let margin: CGFloat = 16
    /// Dónde empieza la carátula a fundirse con el color de debajo, en partes de su lado: abajo del todo, para
    /// no comerse los rótulos que muchas llevan ahí.
    private static let fadeStart: CGFloat = 0.82
    /// Lo que se ve del blanco en el antetítulo y el subtítulo. Con menos, el velo de una imagen blanca no basta.
    static let secondaryOpacity = 0.85

    var body: some View {
        let _ = BodyCount.add("LargeCardView")
        CardLink(card: card) {
            artwork
                .frame(width: size.width, height: size.height)
                .overlay(alignment: .bottomLeading) { text }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
                .contentShape(Rectangle())
        }
        // Arriba: abajo está el texto.
        .modifier(CardPlayButton(card: card, artworkSize: CGSize(width: size.width, height: CardPlayButton.side + 2 * CardPlayButton.margin)))
        .modifier(LibraryCardMenu(card: card))
        .modifier(CardHelp(card: card))
    }

    private var text: some View {
        // Con «Aumentar contraste», nada de letra translúcida.
        let isFaded = contrast != .increased
        return VStack(alignment: .leading, spacing: 2) {
            if let badge = card.badge, !badge.isEmpty {
                Text(verbatim: badge).prestoFont(.subheadline).prestoLineLimit(1).opacity(isFaded ? Self.secondaryOpacity : 1).layoutPriority(1)
            }
            HStack(spacing: 5) {
                Text(verbatim: card.title).prestoFont(.headline).prestoLineLimit(2)
                if card.isExplicit { ExplicitBadge() }
            }
            // Lo que se acorta si no cabe todo es el subtítulo.
            .layoutPriority(1)
            if let subtitle = card.subtitle {
                Text(verbatim: subtitle).prestoFont(.subheadline).prestoLineLimit(size.width < PageLayout.minimumLargeSide ? 2 : 3).opacity(isFaded ? Self.secondaryOpacity : 1)
            }
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(usesDarkText ? .black : .white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding([.horizontal, .bottom], Self.margin)
        // Antes del marco, que ocupa siempre lo mismo: el velo mide lo que mida el texto.
        .background { if isPortrait { CardTextScrim() } }
        .frame(maxHeight: max(0, size.height - size.width), alignment: .bottom)
    }

    /// El color que da Apple, oscurecido lo justo para que se lea todo el texto blanco, también el translúcido.
    static func backdrop(_ color: HexColor, _ contrast: ColorSchemeContrast) -> HexColor {
        contrast == .increased ? color.darkened(contrast: 7) : color.darkened(contrast: 5.5).darkened(contrast: 4.5, opacity: secondaryOpacity)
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
        let color = background.map { usesDarkText ? $0.color : Self.backdrop($0, contrast).color } ?? Color(white: 0.25)
        if isPortrait {
            ArtworkView(card.artwork, size: size, cornerRadius: 0, hasBorder: false)
                .animatedArtwork(card.motion.map { MotionSource(kind: $0.kind, id: $0.id, isTall: true) }, size: size)
        } else if card.artwork?.urlTemplate.isEmpty != false {
            color.overlay {
                Image(systemName: "music.note").font(.system(size: 80, weight: .light)).foregroundStyle(usesDarkText ? .black.opacity(0.25) : .white.opacity(0.25))
            }
        } else {
            let edge = size.width / size.height
            ZStack(alignment: .top) {
                color
                ArtworkView(card.artwork, side: size.width, cornerRadius: 0, hasBorder: false)
                    .animatedArtwork(card.motion, size: CGSize(width: size.width, height: size.width))
                LinearGradient(
                    stops: [.init(color: color.opacity(0), location: Self.fadeStart * edge), .init(color: color, location: edge)],
                    startPoint: .top, endPoint: .bottom
                )
            }
        }
    }
}

/// Oscurece la imagen detrás del texto de una tarjeta, y mide lo que mida el texto: con la letra ampliada o con
/// dos líneas de título tapa más. Es más oscuro que el de una cabecera (`HeroTextScrim`) porque la letra es pequeña.
struct CardTextScrim: View {
    @Environment(\.colorSchemeContrast) private var contrast

    private static let fade: CGFloat = 44

    /// Negro que hace falta para que un texto pequeño y blanco se lea sobre una imagen **blanca**: 4,5:1, el
    /// mínimo para letra pequeña, también en la que va al 85 %; y más de 7:1 con «Aumentar contraste».
    nonisolated static func opacity(_ contrast: ColorSchemeContrast) -> Double { contrast == .increased ? 0.72 : 0.6 }

    var body: some View {
        let color = Color.black.opacity(Self.opacity(contrast))
        VStack(spacing: 0) {
            LinearGradient(colors: [color.opacity(0), color], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
            color
        }
        .padding(.top, -Self.fade)
    }
}

extension HexColor {
    /// Luminancia relativa de las WCAG.
    var luminance: Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// Contraste con este color de un texto encima. `opacity`: lo que se ve de él; lo demás es el fondo.
    func contrast(white: Bool = true, opacity: Double = 1) -> Double {
        func mixed(_ value: Double) -> Double { value + ((white ? 1 : 0) - value) * opacity }
        let text = HexColor(red: mixed(red), green: mixed(green), blue: mixed(blue)).luminance
        return (max(text, luminance) + 0.05) / (min(text, luminance) + 0.05)
    }

    private func scaled(_ amount: Double) -> HexColor { HexColor(red: red * amount, green: green * amount, blue: blue * amount) }

    /// El mismo color, con el negro justo para que un texto blanco de esa opacidad llegue a ese contraste.
    func darkened(contrast: Double, opacity: Double = 1) -> HexColor {
        var amount = 1.0
        while amount > 0, scaled(amount).contrast(opacity: opacity) < contrast { amount -= 0.04 }
        return scaled(max(0, amount))
    }
}

/// Categoría de Buscar: una ficha apaisada con su imagen y el nombre dentro.
struct TileCardView: View {
    let card: MediaCard
    let size: CGSize

    static func height(width: CGFloat) -> CGFloat { (width * 9 / 16).rounded() }
    private static let margin: CGFloat = 12

    var body: some View {
        let _ = BodyCount.add("TileCardView")
        CardLink(card: card) {
            image
                .frame(width: size.width, height: size.height)
                .overlay(alignment: .bottomLeading) {
                    Text(verbatim: card.title)
                        .prestoFont(.headline)
                        .prestoLineLimit(2)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding([.horizontal, .bottom], Self.margin)
                        .background { if hasImage { CardTextScrim() } }
                }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
                .contentShape(Rectangle())
        }
        .modifier(LibraryCardMenu(card: card))
        .modifier(CardHelp(card: card))
    }

    private var hasImage: Bool { card.artwork?.urlTemplate.isEmpty == false }

    @ViewBuilder private var image: some View {
        if hasImage {
            ArtworkView(card.artwork, size: size, cornerRadius: 0, hasBorder: false)
        } else {
            // Un enlace sin imagen: su color, o uno neutro.
            HexColor(card.artwork?.backgroundHex)?.darkened(contrast: 4.5).color ?? Color(white: 0.35)
        }
    }
}

/// Lo que más se parece a lo buscado: una ficha baja, con la imagen a la izquierda y, al lado, qué es y de quién.
struct CompactCardView: View {
    let card: MediaCard
    let size: CGSize

    static let height: CGFloat = 64
    private static let artworkSide: CGFloat = 48
    private static let inset: CGFloat = 8

    var body: some View {
        let _ = BodyCount.add("CompactCardView")
        CardLink(card: card) {
            HStack(spacing: 10) {
                ArtworkView(card.artwork, side: Self.artworkSide, cornerRadius: 5, isCircle: card.shape == .circle, placeholder: card.shape.placeholder)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(verbatim: card.title).prestoFont(.body.weight(.medium))
                        if card.isExplicit { ExplicitBadge() }
                    }
                    if let subtitle = card.subtitle { Text(verbatim: subtitle).prestoFont(.callout).foregroundStyle(.secondary) }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Self.inset)
            .frame(width: size.width, height: size.height)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .modifier(CardPlayButton(card: card, center: CGPoint(x: Self.inset + Self.artworkSide / 2, y: size.height / 2)))
        .modifier(LibraryCardMenu(card: card))
        .modifier(CardHelp(card: card))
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
    /// Dónde va el centro del botón, desde la esquina de arriba a la izquierda de la tarjeta.
    let center: CGPoint

    static let side: CGFloat = 32
    static let margin: CGFloat = 10

    init(card: MediaCard, center: CGPoint) { (self.card, self.center) = (card, center) }

    /// - Parameter artworkSize: zona de la tarjeta, desde arriba, en cuya esquina inferior izquierda va el botón.
    init(card: MediaCard, artworkSize: CGSize) {
        self.init(card: card, center: CGPoint(x: Self.margin + Self.side / 2, y: artworkSize.height - Self.margin - Self.side / 2))
    }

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
                        .padding(.leading, center.x - Self.side / 2)
                        .padding(.top, center.y - Self.side / 2)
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
