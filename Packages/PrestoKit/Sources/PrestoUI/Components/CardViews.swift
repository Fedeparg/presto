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
        CardSurface(card: card, spoken: card.spoken) {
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
                        Text(verbatim: subtitle).foregroundStyle(PageInk.secondary)
                    }
                }
                .prestoFont(.callout)
                .lineLimit(Self.lines(textScale: textScale))
                .multilineTextAlignment(card.shape == .circle ? .center : .leading)
                .frame(width: side, alignment: card.shape == .circle ? .top : .topLeading)
                .frame(minHeight: Self.textHeight(textScale: textScale), alignment: .top)
            }
        } buttons: {
            CardCornerButtons(card: card, size: artworkSize)
        }
    }

    @ViewBuilder private func artwork(size: CGSize) -> some View {
        let still = ArtworkView(card.artwork, size: size, isCircle: card.shape == .circle, placeholder: card.shape.placeholder, loadSize: card.shape.size(width: ArtworkStep.size(side)))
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

    /// Con el nombre también cuando la tarjeta no lo escribe (`MediaCard.showsTitle`).
    static func text(_ card: MediaCard) -> String { [card.title, card.subtitle].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " — ") }

    func body(content: Content) -> some View {
        content
            .help(Self.text(card))
            // `help` es también la pista de VoiceOver, que ya ha leído las dos cosas: la pista es para decir que
            // pulsarla no abre nada, sino que suena.
            .accessibilityHint(card.playsOnClick ? L10n.play.text : "")
    }
}

/// Oscurece la imagen detrás del texto de una tarjeta, y mide lo que mida el texto: con la letra ampliada o con
/// dos líneas de título tapa más.
struct CardTextScrim: View {
    /// `nil`: el de una imagen cualquiera, que podría ser blanca. Es más oscuro que el de una cabecera
    /// (`HeroTextScrim`) porque la letra es pequeña.
    var amount: Double?
    var color = HexColor.black
    /// Lo que sube por encima del texto hasta desaparecer.
    let fade: CGFloat

    @Environment(\.colorSchemeContrast) private var contrast

    /// Negro que hace falta para que un texto pequeño y blanco se lea sobre una imagen **blanca**: 4,5:1, el
    /// mínimo para letra pequeña, y más de 7:1 con «Aumentar contraste».
    nonisolated static func opacity(_ contrast: ColorSchemeContrast) -> Double { contrast == .increased ? 0.72 : 0.6 }

    var body: some View {
        let amount = amount ?? Self.opacity(contrast)
        // Empieza y acaba despacio: un degradado recto que se para en seco deja a la vista una raya.
        let stops = [0, 0.25, 0.5, 0.75, 1].map { Gradient.Stop(color: color.color.opacity(amount * $0 * $0 * (3 - 2 * $0)), location: $0) }
        VStack(spacing: 0) {
            LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom).frame(height: fade)
            color.color.opacity(amount)
        }
        .padding(.top, -fade)
    }
}

extension HexColor {
    /// Con esa parte de negro encima.
    func veiled(_ amount: Double) -> HexColor { mixed(with: .black, by: amount) }

    /// Lo justo que hay que ponerle encima, de negro o de otro color oscuro, para que un texto blanco llegue a ese contraste.
    func veil(contrast: Double, color: HexColor = .black) -> Double {
        var amount = 0.0
        while amount < 1, HexColor.white.contrast(with: mixed(with: color, by: amount)) < contrast { amount = min(1, amount + 0.02) }
        return amount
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
        CardSurface(card: card, spoken: card.spoken) {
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
                        .background { if hasImage { CardTextScrim(fade: size.height * 0.45) } }
                }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
        } buttons: {
            // Arriba: abajo está el nombre.
            CardButtonRow(card: card).frame(width: size.width, height: size.height, alignment: .top)
        }
    }

    private var hasImage: Bool { card.artwork?.urlTemplate.isEmpty == false }

    @ViewBuilder private var image: some View {
        if hasImage {
            ArtworkView(card.artwork, size: size, cornerRadius: 0, hasBorder: false)
        } else {
            // Un enlace sin imagen: su color, o uno neutro.
            HexColor(card.artwork?.backgroundHex).map { $0.veiled($0.veil(contrast: 4.5)).color } ?? Color(white: 0.35)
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
        CardSurface(card: card, spoken: card.spoken) {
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
        } buttons: {
            // Es baja: el de reproducir tapa la imagen, y «…» va al final, donde acaba el texto.
            HStack {
                CardPlayButton(card: card).padding(.leading, Self.inset + (Self.artworkSide - CardButtonMetrics.side) / 2)
                Spacer(minLength: 0)
                CardMoreButton(card: card).padding(.trailing, Self.inset)
            }
            .frame(width: size.width, height: size.height)
        }
    }
}

/// Clic para navegar, con precarga al pasar el ratón. Las tarjetas que no tienen página
/// (una canción, una emisora) se reproducen al pulsarlas.
struct CardLink<Label: View>: View {
    let card: MediaCard
    /// Para quien pinta la tarjeta aparte y tiene que oscurecerla y seguir al ratón (`CardSurface`). `nil`: lo hace él.
    var isPressed: Binding<Bool>?
    @ViewBuilder let label: Label

    @Environment(RootModel.self) private var root

    var body: some View {
        if card.playsOnClick {
            Button { root.source.play(card) } label: { label }
                .buttonStyle(CardButtonStyle(isPressed: isPressed))
                .modifier(CardLinkPointer(card: card, isOn: isPressed == nil))
        } else if let route = card.route {
            Button { root.open(route) } label: { label }
                .buttonStyle(CardButtonStyle(isPressed: isPressed))
                .modifier(CardLinkPointer(card: card, isOn: isPressed == nil))
        } else {
            // Sin nada que hacer al pulsarla, pero se lee de una vez, como las demás.
            label.accessibilityElement(children: .combine)
        }
    }
}

/// Lo que se adelanta con el ratón encima: la página de la tarjeta o, si es una canción suelta, dejarla lista como las filas.
struct CardLinkPointer: ViewModifier {
    let card: MediaCard
    let isOn: Bool

    @Environment(RootModel.self) private var root

    func body(content: Content) -> some View {
        if isOn { content.onHover { Self.moved($0, over: card, root) } } else { content }
    }

    static func moved(_ isInside: Bool, over card: MediaCard, _ root: RootModel) {
        if card.playsOnClick {
            guard case .track(let track) = card.playable else { return }
            if isInside { root.source.prepare(track, in: root.navigation.current.route) } else { root.source.cancelPreparation(of: track) }
        } else if let route = card.route {
            root.prefetcher.hover(route, isInside: isInside)
        }
    }
}

/// Sin adornos: solo se oscurece un poco mientras se pulsa.
struct CardButtonStyle: ButtonStyle {
    var isPressed: Binding<Bool>?
    static let pressed = -0.12

    func makeBody(configuration: Configuration) -> some View {
        if let isPressed {
            configuration.label.onChange(of: configuration.isPressed) { isPressed.wrappedValue = $1 }
        } else {
            configuration.label.brightness(configuration.isPressed ? Self.pressed : 0)
        }
    }
}
