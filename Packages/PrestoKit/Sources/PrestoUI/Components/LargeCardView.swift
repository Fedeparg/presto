import SwiftUI

/// Tarjeta grande vertical, como «Recomendaciones» en Inicio. La imagen la llena entera, con el texto encima: si es
/// cuadrada, arriba va la carátula y debajo su reflejo borroso (`CardBackdrop`).
struct LargeCardView: View {
    let card: MediaCard
    let size: CGSize

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale
    @Environment(\.textScale) private var textScale
    /// Cambia al empezar o acabar la emisión, para repintar.
    @State private var revision = 0
    /// Lo que se sabe de la imagen que se está enseñando, aunque después se olvide.
    @State private var drawn: Drawn?

    private struct Drawn {
        let artwork: ArtworkSpec
        let backdrop: CardBackdrop
    }

    static let cornerRadius: CGFloat = 10
    private static let margin: CGFloat = 16
    private static let bottomMargin: CGFloat = 15
    /// Lo que ocupa como mucho el texto, sin ampliar: el antetítulo, dos líneas de título y tres de subtítulo.
    private static let textHeight: CGFloat = 96
    /// Hasta dónde sube el texto ampliado, en partes del alto: por encima se sigue viendo la imagen, y caben los botones.
    private static let textRoom: CGFloat = 0.75
    /// Lo que sube el velo por encima del texto, en partes del alto.
    private static let fade: CGFloat = 0.34

    var body: some View {
        let _ = BodyCount.add("LargeCardView")
        let _ = revision
        let backdrop = card.artwork.flatMap { CardBackdrops.backdrop(of: $0) ?? (drawn?.artwork == $0 ? drawn?.backdrop : nil) }
        let isLive = card.isLive()
        let ink = ink(over: backdrop?.tone ?? CardTone(plain: ground), isLive: isLive)
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        CardLink(card: card) {
            artwork(reflection: backdrop?.reflection)
                .frame(width: size.width, height: size.height)
                .overlay(alignment: .bottomLeading) {
                    text(ink, isLive: isLive)
                        .shadow(color: .black.opacity(ink.hasShadow ? 0.3 : 0), radius: 3, y: 0.5)
                        // Antes del marco, que ocupa siempre lo mismo: el velo mide lo que mida el texto.
                        .background { if ink.veil > 0 { CardTextScrim(amount: ink.veil, color: ink.veilColor, fade: size.height * Self.fade) } }
                        .frame(maxHeight: size.height * Self.textRoom, alignment: .bottom)
                }
                .clipShape(shape)
                .overlay { ArtworkBorder(shape: shape) }
                // La da una forma quieta puesta detrás, y no la tarjeta: con un vídeo encima habría que rehacerla en
                // cada fotograma. Cabe en lo que la fila deja sobresalir.
                .background { shape.fill(ground.color).shadow(color: .black.opacity(0.18), radius: 5, y: 2) }
                .contentShape(Rectangle())
                .contentShape(.focusEffect, shape)
        }
        // El título puede no estar escrito, y se dice igual.
        .accessibilityLabel(spoken(isLive: isLive))
        .modifier(CardButtons(card: card) {
            // Justo encima del texto, ocupe lo que ocupe: el texto se coloca otra vez, sin pintarse.
            VStack(spacing: 0) {
                CardButtonRow(card: card).padding(.horizontal, Self.margin - CardButtonMetrics.margin)
                text(ink, isLive: isLive).hidden().frame(maxHeight: size.height * Self.textRoom, alignment: .bottom).fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: size.width, height: size.height, alignment: .bottom)
        })
        .modifier(LibraryCardMenu(card: card))
        .modifier(CardHelp(card: card))
        // La imagen ya estaba en memoria, pero de ella no se sabía nada: a la que llega le pregunta `ArtworkView`.
        .task(id: card.artwork) {
            guard let artwork = card.artwork, CardBackdrops.backdrop(of: artwork) == nil, let image = ArtworkRequest(artwork, size: loadSize, scale: displayScale)?.cachedImage else { return }
            await study(image, of: artwork)
        }
        // Sin ningún reloj en marcha: se duerme hasta que empieza o acaba, y casi ninguna tarjeta tiene hora.
        .task(id: card.airing) {
            for wait in Self.changes(of: card.airing, after: .now) {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                revision += 1
            }
        }
    }

    private func study(_ image: NSImage, of artwork: ArtworkSpec) async {
        if let backdrop = await CardBackdrops.prepare(image, for: artwork) { drawn = Drawn(artwork: artwork, backdrop: backdrop) }
    }

    /// Cuánto hay que esperar hasta que empiece, y desde ahí hasta que acabe. Un segundo de más, para no despertar un
    /// instante antes y encontrarlo todo igual.
    static func changes(of airing: DateInterval?, after now: Date) -> [TimeInterval] {
        guard let airing else { return [] }
        var from = now
        return [airing.start, airing.end].filter { $0 >= now }.map { moment in
            let next = moment.addingTimeInterval(1)
            defer { from = next }
            return next.timeIntervalSince(from)
        }
    }

    private var title: String? { card.showsTitle && !card.title.isEmpty ? card.title : nil }

    /// En el orden en que se lee, con el nombre siempre.
    private func spoken(isLive: Bool) -> String {
        [isLive ? L10n.live.text : nil, card.badge, card.title, card.isExplicit ? L10n.explicit.text : nil, card.subtitle].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func text(_ ink: CardInk, isLive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if isLive { CardLiveBadge().padding(.bottom, 2).layoutPriority(1) }
            if let badge = card.badge, !badge.isEmpty {
                Text(verbatim: badge).prestoFont(.subheadline).prestoLineLimit(1).foregroundStyle(ink.badge).layoutPriority(1)
            }
            if title != nil || card.isExplicit {
                HStack(spacing: 4) {
                    if let title { Text(verbatim: title).prestoFont(.headline).prestoLineLimit(2) }
                    if card.isExplicit { ExplicitBadge() }
                }
                // Lo que se acorta si no cabe todo es el subtítulo.
                .layoutPriority(1)
            }
            if let subtitle = card.subtitle, !subtitle.isEmpty {
                Text(verbatim: subtitle).prestoFont(.subheadline).prestoLineLimit(3)
            }
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Self.margin)
        .padding(.bottom, Self.bottomMargin)
    }

    /// Con vídeo no se sabe qué va a pasar por detrás del texto: se cuenta con lo más claro de toda la imagen.
    private func ink(over tone: CardTone, isLive: Bool) -> CardInk {
        let part = min(Self.textRoom, ((Self.textHeight + (isLive ? CardLiveBadge.height : 0)) * textScale + Self.bottomMargin) / size.height)
        return CardInk(behind: tone.behind(card.motion == nil ? part : 1), contrast: contrast)
    }

    /// Lo que se ve hasta que llega la imagen.
    private var ground: HexColor { HexColor(card.artwork?.backgroundHex) ?? HexColor(red: 0.25, green: 0.25, blue: 0.25) }

    private var isTall: Bool { card.artwork?.isTall == true }

    private var loadSize: CGSize {
        let width = ArtworkStep.size(size.width)
        return CGSize(width: width, height: isTall ? (width * PageLayout.largeRatio).rounded() : width)
    }

    private var motion: MotionSource? { card.motion.map { MotionSource(kind: $0.kind, id: $0.id, isTall: true) } }

    @ViewBuilder private func artwork(reflection: CGImage?) -> some View {
        if card.artwork?.urlTemplate.isEmpty != false {
            ground.color.overlay { Image(systemName: "music.note").font(.system(size: 80, weight: .light)).foregroundStyle(.white.opacity(0.25)) }
        } else {
            let square = size.width
            ZStack(alignment: .top) {
                ground.color
                ArtworkView(card.artwork, size: isTall ? size : CGSize(width: square, height: square), cornerRadius: 0, hasBorder: false, loadSize: loadSize) { image in
                    if let artwork = card.artwork { await study(image, of: artwork) }
                }
            }
            .overlay(alignment: .bottom) { if let reflection { CardReflection(image: reflection, size: size) } }
            .animatedArtwork(motion, size: size, reflection: reflection)
        }
    }
}

/// La chapa azul de lo que se está emitiendo, como en Música. VoiceOver lo dice con la tarjeta.
private struct CardLiveBadge: View {
    static let height: CGFloat = 26

    @Environment(\.self) private var environment

    var body: some View {
        let blue = HexColor(.blue, in: environment)
        Text(verbatim: L10n.live.text)
            .textCase(.uppercase)
            .prestoFont(.subheadline.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            // El azul del sistema se queda en 4:1 con letra blanca.
            .background(blue.veiled(blue.veil(contrast: environment.colorSchemeContrast == .increased ? 7 : 4.5)).color, in: .capsule)
            .fixedSize()
            // La cápsula, no la letra, es la que se alinea con el texto de debajo.
            .padding(.leading, -2)
    }
}

/// La prolongación de una carátula cuadrada hasta el final de la tarjeta.
struct CardReflection: View {
    let image: CGImage
    /// La de la tarjeta.
    let size: CGSize

    var body: some View {
        let _ = BodyCount.add("CardReflection")
        Image(decorative: image, scale: 1).resizable().interpolation(.high)
            .frame(width: size.width, height: size.height - size.width + size.width * CardBackdrop.overlap)
    }
}
