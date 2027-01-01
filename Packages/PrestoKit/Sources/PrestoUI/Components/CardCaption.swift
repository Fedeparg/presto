import Accelerate
import AppKit
import SwiftUI

/// Los dos textos de debajo de una carátula. Ya pintados, en una sola imagen: dos `Text` cuestan de montar tanto como el
/// resto de lo que se ve de la tarjeta, y al desplazarse entran de seis en seis. Cuando pintarlos podría no quedar igual
/// (letra ampliada, explícito, otra escritura, de derecha a izquierda), son `Text`.
struct CardCaption: View {
    let card: MediaCard
    let size: CGSize

    @Environment(\.textScale) private var textScale
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.coverPalette) private var palette
    @Environment(\.layoutDirection) private var direction

    private var isCentered: Bool { card.shape == .circle }

    var body: some View {
        // Sin nada que pulsar, VoiceOver lee los textos mismos.
        if textScale == 1, direction == .leftToRight, card.opensSomething, let image = CaptionPainter.shared.image(of: card, width: size.width, scale: displayScale, ink: ink) {
            Image(decorative: image, scale: displayScale).renderingMode(.template).foregroundStyle(CaptionInk.tint(scheme, palette))
                .frame(width: size.width, height: size.height, alignment: isCentered ? .top : .topLeading)
        } else {
            texts
        }
    }

    private var ink: CaptionInk { CaptionInk(scheme, contrast, palette) }

    private var texts: some View {
        VStack(alignment: isCentered ? .center : .leading, spacing: 0) {
            title.foregroundStyle(PageInk.primary)
            if let subtitle = card.subtitle {
                Text(verbatim: subtitle).foregroundStyle(PageInk.secondary)
            }
        }
        .prestoFont(.callout)
        .lineLimit(MediaCardView.lines(textScale: textScale))
        .multilineTextAlignment(isCentered ? .center : .leading)
        // Fijo: con un mínimo, los textos de todas las tarjetas a la vista se medían otra vez en cada cambio de la página.
        .frame(width: size.width, height: size.height, alignment: isCentered ? .top : .topLeading)
    }

    /// Si no cabe todo, lo que se acorta es el subtítulo.
    @ViewBuilder private var title: some View {
        if card.isExplicit {
            HStack(spacing: 5) {
                Text(verbatim: card.title)
                ExplicitBadge()
            }
            .layoutPriority(1)
        } else {
            Text(verbatim: card.title).layoutPriority(1)
        }
    }
}

/// De qué depende el color de los textos.
struct CaptionInk: Hashable, Sendable {
    let isDark: Bool
    let isContrasted: Bool
    /// Sobre el color de una carátula: lo que cubre el subtítulo. El título, entero.
    var onCover: Double?

    init(isDark: Bool, isContrasted: Bool, onCover: Double? = nil) { (self.isDark, self.isContrasted, self.onCover) = (isDark, isContrasted, onCover) }
    init(_ scheme: ColorScheme, _ contrast: ColorSchemeContrast, _ palette: CoverPalette?) { self.init(isDark: scheme == .dark, isContrasted: contrast == .increased, onCover: palette?.captionOpacity) }

    /// De qué color se ve lo pintado, del que solo se guarda la opacidad.
    static func tint(_ scheme: ColorScheme, _ palette: CoverPalette?) -> Color { palette?.primary.color ?? (scheme == .dark ? .white : .black) }

    struct Colors: @unchecked Sendable { let title: CGColor, subtitle: CGColor }

    /// Los mismos que `PageInk.primary` y `PageInk.secondary`.
    var colors: Colors {
        let name: NSAppearance.Name = switch (isDark, isContrasted) {
        case (false, false): .aqua
        case (true, false): .darkAqua
        case (false, true): .accessibilityHighContrastAqua
        case (true, true): .accessibilityHighContrastDarkAqua
        }
        var title = CGColor(gray: isDark ? 1 : 0, alpha: 1), subtitle = title
        if let onCover { return Colors(title: title, subtitle: title.copy(alpha: onCover) ?? title) }
        NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
            title = NSColor.labelColor.cgColor
            subtitle = NSColor.secondaryLabelColor.cgColor
        }
        return Colors(title: title, subtitle: subtitle)
    }
}

/// Pinta los textos de las tarjetas y guarda los últimos. Los de la fila siguiente se pintan antes de que entre, fuera del
/// hilo principal; si aun así falta alguno, se pinta en el momento, que cuesta menos que montar dos `Text`.
///
/// De cada uno se guarda solo la opacidad, un byte por píxel: el título y el subtítulo son del mismo blanco o del mismo
/// negro, uno más transparente que el otro, y el color lo pone la vista. En color eran cuatro, y otros cuatro de la copia
/// que hace CoreAnimation de cada imagen: 28 MB tras recorrer los álbumes.
@MainActor
final class CaptionPainter {
    static let shared = CaptionPainter()

    struct Key: Hashable, Sendable {
        let title: String
        let subtitle: String?
        let isCentered: Bool
        let width: CGFloat
        let scale: CGFloat
        let ink: CaptionInk
    }

    /// Lo que ya se ha mirado. Sin imagen: hay que usar `Text`.
    private struct Entry {
        let image: CGImage?
        let cost: Int
        var lastUse: Int
    }

    private struct Painted: @unchecked Sendable { let key: Key, image: CGImage? }

    /// Un `NSCache` no vale: tras un aviso de memoria del sistema deja de guardar, también lo nuevo, y cada tarjeta se
    /// pintaba otra vez en el hilo principal. Ante esos avisos ya lo vacía `purge()`.
    private var cache: [Key: Entry] = [:]
    private var cost = 0
    private var uses = 0
    private let limit: Int
    private var colors: [CaptionInk: CaptionInk.Colors] = [:]
    /// Cómo se ha pedido el último: así se pintan los que vienen.
    private var style: (width: CGFloat, scale: CGFloat, ink: CaptionInk)?
    private var underway: Set<Key> = []

    /// Los mismos que cabían en color, que necesitaban cuatro veces más.
    init(limit: Int = 4 << 20) { self.limit = limit }

    func image(of card: MediaCard, width: CGFloat, scale: CGFloat, ink: CaptionInk) -> CGImage? {
        style = (width, scale, ink)
        guard !card.isExplicit else { return nil }
        let key = Key(title: card.title, subtitle: card.subtitle, isCentered: card.shape == .circle, width: width, scale: scale, ink: ink)
        if let entry = cache[key] {
            uses += 1
            cache[key]?.lastUse = uses
            return entry.image
        }
        let image = Self.paint(key, colors(of: ink))
        keep(image, for: key)
        return image
    }

    /// Suelta los que no se están viendo. Si hacen falta, se vuelven a pintar.
    func purge() { (cache, cost) = ([:], 0) }

    /// Las que van a entrar.
    func prepare(_ cards: some Sequence<MediaCard>) {
        guard let style else { return }
        let keys = cards.filter { !$0.isExplicit && $0.opensSomething }
            .map { Key(title: $0.title, subtitle: $0.subtitle, isCentered: $0.shape == .circle, width: style.width, scale: style.scale, ink: style.ink) }
            .filter { !underway.contains($0) && cache[$0] == nil }
        guard !keys.isEmpty else { return }
        underway.formUnion(keys)
        let colors = colors(of: style.ink)
        Task.detached(priority: .userInitiated) {
            let painted = keys.map { Painted(key: $0, image: Self.paint($0, colors)) }
            await self.finish(painted)
        }
    }

    func isReady(_ card: MediaCard, width: CGFloat, scale: CGFloat, ink: CaptionInk) -> Bool {
        cache[Key(title: card.title, subtitle: card.subtitle, isCentered: card.shape == .circle, width: width, scale: scale, ink: ink)] != nil
    }

    private func finish(_ painted: [Painted]) {
        for one in painted {
            underway.remove(one.key)
            keep(one.image, for: one.key)
        }
    }

    private func keep(_ image: CGImage?, for key: Key) {
        uses += 1
        let new = Entry(image: image, cost: image.map { $0.bytesPerRow * $0.height } ?? 64, lastUse: uses)
        cost += new.cost - (cache.updateValue(new, forKey: key)?.cost ?? 0)
        guard cost > limit else { return }
        // Los que hace más que no se usan. Un cuarto de una vez, para no ordenarlos con cada tarjeta nueva.
        for (key, entry) in cache.sorted(by: { $0.value.lastUse < $1.value.lastUse }) where cost > limit / 4 * 3 {
            cache[key] = nil
            cost -= entry.cost
        }
    }

    private func colors(of ink: CaptionInk) -> CaptionInk.Colors {
        if let known = colors[ink] { return known }
        let new = ink.colors
        colors[ink] = new
        return new
    }

    /// `nil` si alguna letra no está en la fuente del sistema: otra escritura o un emoji cambian el alto de la línea.
    nonisolated static func paint(_ key: Key, _ colors: CaptionInk.Colors) -> CGImage? {
        let font = NSFont.preferredFont(forTextStyle: .callout) as CTFont
        func line(_ text: String, _ color: CGColor) -> CTLine? {
            func make(_ text: String) -> CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color])) }
            guard !text.contains(where: \.isNewline) else { return nil }
            let whole = make(text)
            for run in CTLineGetGlyphRuns(whole) as? [CTRun] ?? [] {
                let used = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
                guard CTFontCopyPostScriptName(used) == CTFontCopyPostScriptName(font), !CTRunGetStatus(run).contains(.rightToLeft) else { return nil }
            }
            return CTLineGetTypographicBounds(whole, nil, nil, nil) <= key.width ? whole : CTLineCreateTruncatedLine(whole, key.width, .end, make("…"))
        }
        guard let title = line(key.title, colors.title) else { return nil }
        var lines = [title]
        if let subtitle = key.subtitle {
            guard let second = line(subtitle, colors.subtitle) else { return nil }
            lines.append(second)
        }
        let scale = key.scale, height = (CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)).rounded(.up)
        let widths = lines.map { min(key.width, CTLineGetTypographicBounds($0, nil, nil, nil)) }
        // Lo justo, que es lo que ocupa: solo el ancho del texto más largo.
        let width = key.isCentered ? key.width : min(key.width, (widths.max() ?? 0).rounded(.up) + 2)
        let pixels = (wide: Int((width * scale).rounded(.up)), high: Int((height * CGFloat(lines.count) * scale).rounded(.up)))
        guard pixels.wide > 0, let context = CGContext(
            data: nil, width: pixels.wide, height: pixels.high, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        for (index, line) in lines.enumerated() {
            let baseline = height * CGFloat(index) + CTFontGetAscent(font).rounded(.up)
            let x = key.isCentered ? ((key.width - widths[index]) / 2 * scale).rounded() / scale : 0
            context.textPosition = CGPoint(x: x, y: CGFloat(pixels.high) / scale - baseline)
            CTLineDraw(line, context)
        }
        return opacity(of: context)
    }

    /// Se pinta en color y luego se queda solo con esto: el sistema dibuja más gruesas las letras claras, y pintando
    /// directamente la opacidad no sabe de qué color van a ser.
    nonisolated private static func opacity(of context: CGContext) -> CGImage? {
        guard let mask = CGContext(
            data: nil, width: context.width, height: context.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
        ) else { return nil }
        context.flush()
        var source = vImage_Buffer(data: context.data, height: vImagePixelCount(context.height), width: vImagePixelCount(context.width), rowBytes: context.bytesPerRow)
        var target = vImage_Buffer(data: mask.data, height: source.height, width: source.width, rowBytes: mask.bytesPerRow)
        // Azul, verde, rojo y opacidad.
        guard source.data != nil, target.data != nil, vImageExtractChannel_ARGB8888(&source, &target, 3, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return nil }
        return mask.makeImage()
    }
}

extension View {
    /// Al entrar una estantería, los textos de las tarjetas que se verán de la siguiente.
    func preparesNext(after index: Int, in shelves: [Shelf]) -> some View {
        onAppear { if shelves.indices.contains(index + 1), shelves[index + 1].style == .cards { CaptionPainter.shared.prepare(shelves[index + 1].items.prefix(10)) } }
    }
}
