import Accelerate
import AppKit
import SwiftUI

/// Lo que una tarjeta grande necesita saber de su imagen además de la imagen: cómo sigue por debajo y lo clara que
/// es donde va el texto. Se saca una vez, al llegar la imagen, y ocupa unos pocos kilobytes.
///
/// Las tarjetas miden 3:4 y casi todas las carátulas son cuadradas. Para esas, Apple prepara en su servidor una
/// imagen vertical con la carátula arriba y, debajo, su reflejo cada vez más borroso; aquí se hace lo mismo con la
/// cuadrada que ya hay. La prolongación es una imagen diminuta que se estira: lo borroso no pierde nada, y no hay
/// ningún desenfoque en marcha al desplazar la página.
struct CardBackdrop: Sendable {
    /// La prolongación, con su fundido sobre el final de la carátula. `nil` si la imagen ya es vertical.
    let reflection: CGImage?
    let tone: CardTone

    /// Cuánto sube la prolongación por encima del borde de abajo de la carátula, en partes de su lado: lo que
    /// tarda en pasar de nítida a borrosa.
    static let overlap = CGFloat(above) / CGFloat(width)
    /// En píxeles: el ancho de la prolongación, lo que baja de la carátula y lo que sube sobre ella. Enteros, para que
    /// el borde de la carátula caiga entre dos.
    private static let width = 63, below = width / 3, above = 14

    init(tone: CardTone) { (reflection, self.tone) = (nil, tone) }

    /// - Parameter isTall: la imagen llena la tarjeta y no hay nada que prolongar.
    /// - Returns: `nil` si no se puede dibujar.
    init?(_ image: CGImage, isTall: Bool) {
        let strip = isTall ? nil : Self.strip(of: image)
        if !isTall, strip == nil { return nil }
        guard let tone = CardTone(image, extendedBy: strip) else { return nil }
        (reflection, self.tone) = (strip, tone)
    }

    /// El reflejo de la parte de abajo, y transparente hacia arriba. Junto al borde de la carátula casi no está
    /// borroso, y cada vez lo está más: de golpe, en un dibujo de líneas nítidas se veía dónde acababa la carátula.
    private static func strip(of image: CGImage) -> CGImage? {
        let side = CGFloat(width), height = below + above, below = CGFloat(below), above = CGFloat(above)
        guard let context = bitmap(width: width, height: height) else { return nil }
        context.interpolationQuality = .medium
        // La carátula, recortada a un cuadrado, con su borde de abajo a `below` del suelo.
        let (wide, high) = (CGFloat(image.width), CGFloat(image.height)), scale = side / min(wide, high)
        let square = CGRect(x: (side - wide * scale) / 2, y: (side - high * scale) / 2, width: wide * scale, height: high * scale)
        context.draw(image, in: square.offsetBy(dx: 0, dy: below))
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: side, height: below))
        context.translateBy(x: 0, y: below)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: square)
        context.restoreGState()
        guard let sharp = context.makeImage(), let far = bitmap(width: width, height: height) else { return nil }
        far.draw(sharp, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard blur(context, 3), blur(far, 9) else { return nil }
        // Lo muy borroso va encima, desde la mitad de la prolongación hacia abajo.
        fade(far, from: below * 0.4, to: below)
        guard let blurred = far.makeImage() else { return nil }
        context.draw(blurred, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Opaca hasta el borde de la carátula y un píxel más, que al estirarla se mezcla con el siguiente; desde ahí se va.
        fade(context, from: below + 1, to: below + above)
        return context.makeImage()
    }

    /// Dos pasadas de un filtro triangular se parecen lo bastante a un desenfoque gaussiano.
    /// - Parameter size: impar.
    private static func blur(_ context: CGContext, _ size: UInt32) -> Bool {
        guard let data = context.data, let copy = malloc(context.bytesPerRow * context.height) else { return false }
        defer { free(copy) }
        var source = vImage_Buffer(data: data, height: vImagePixelCount(context.height), width: vImagePixelCount(context.width), rowBytes: context.bytesPerRow)
        var target = vImage_Buffer(data: copy, height: source.height, width: source.width, rowBytes: source.rowBytes)
        for _ in 0..<2 {
            guard vImageTentConvolve_ARGB8888(&source, &target, nil, 0, 0, size, size, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError else { return false }
            memcpy(data, copy, context.bytesPerRow * context.height)
        }
        return true
    }

    /// Deja lo de debajo de `start` como está, y desde ahí hasta `end` lo vuelve transparente. Empieza y acaba
    /// despacio: un degradado recto que se para en seco también se ve. Fila a fila, porque el degradado de Core
    /// Graphics da un salto a la mitad cuando se dibuja en tan pocos píxeles.
    private static func fade(_ context: CGContext, from start: CGFloat, to end: CGFloat) {
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return }
        for row in 0..<context.height {
            let y = CGFloat(context.height - row) - 0.5, way = min(1, max(0, (y - start) / (end - start)))
            let strength = 1 - way * way * (3 - 2 * way)
            guard strength < 1 else { continue }
            for index in 0..<context.width * 4 {
                let place = row * context.bytesPerRow + index
                pixels[place] = UInt8((CGFloat(pixels[place]) * strength).rounded())
            }
        }
    }

    fileprivate static func bitmap(width: Int, height: Int) -> CGContext? {
        CGColorSpace(name: CGColorSpace.sRGB).flatMap {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: $0, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
    }
}

/// Los colores de una tarjeta de arriba abajo, en franjas: con ellos se decide cuánto hay que oscurecer detrás del
/// texto, y de qué color va el antetítulo.
struct CardTone: Equatable, Sendable {
    /// Lo más claro de cada franja, mirando trozos del tamaño de una letra.
    private(set) var lightest: [HexColor]
    private(set) var average: [HexColor]

    private static let columns = 18
    private static let rows = 24

    /// Una tarjeta lisa, mientras no llega su imagen.
    init(plain color: HexColor) { (lightest, average) = ([color], [color]) }

    /// La imagen tal como queda en la tarjeta, con su prolongación si la lleva.
    init?(_ image: CGImage, extendedBy strip: CGImage?) {
        guard let context = CardBackdrop.bitmap(width: Self.columns, height: Self.rows) else { return nil }
        context.interpolationQuality = .medium
        let (wide, high) = (CGFloat(Self.columns), CGFloat(Self.rows))
        let scale = max(wide / CGFloat(image.width), (strip == nil ? high : wide) / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.draw(image, in: CGRect(x: (wide - size.width) / 2, y: high - (strip == nil ? high : wide) / 2 - size.height / 2, width: size.width, height: size.height))
        if let strip { context.draw(strip, in: CGRect(x: 0, y: 0, width: wide, height: high - wide + wide * CardBackdrop.overlap)) }
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let rows = (0..<Self.rows).map { row in
            (0..<Self.columns).map { column in
                let pixel = data + (row * Self.columns + column) * 4
                return HexColor(red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
            }
        }
        lightest = rows.map(Self.lightest)
        average = rows.map(Self.average)
    }

    private static func lightest(_ colors: [HexColor]) -> HexColor { colors.max { $0.luminance < $1.luminance } ?? HexColor(red: 1, green: 1, blue: 1) }

    private static func average(_ colors: [HexColor]) -> HexColor {
        let count = Double(max(1, colors.count))
        return HexColor(red: colors.reduce(0) { $0 + $1.red } / count, green: colors.reduce(0) { $0 + $1.green } / count, blue: colors.reduce(0) { $0 + $1.blue } / count)
    }

    /// Lo que hay detrás del texto cuando ocupa esa parte de abajo de la tarjeta.
    func behind(_ fraction: Double) -> (lightest: HexColor, average: HexColor) {
        let first = min(lightest.count - 1, max(0, Int((Double(lightest.count) * (1 - fraction)).rounded(.down))))
        return (Self.lightest(Array(lightest[first...])), Self.average(Array(average[first...])))
    }
}

/// Con qué se escribe en una tarjeta grande: siempre en blanco, sobre la imagen o sobre un velo que la oscurece.
///
/// Música no pone ninguno, y en una imagen clara apenas se lee. Aquí el de siempre es suave y del color de la propia
/// imagen: una naranja sigue siendo naranja. Lo que falta de contraste lo ayuda a salvar una sombra de la letra. Con
/// «Aumentar contraste» es negro y llega a 7:1, sea cual sea la imagen.
struct CardInk: Equatable {
    /// Cuánto velo se pone detrás, y de qué color.
    let veil: Double
    let veilColor: HexColor
    /// El del antetítulo: el color de la tarjeta, aclarado, como en Música.
    let badge: Color
    let hasShadow: Bool

    /// Lo que suma al color de debajo la letra translúcida de Música.
    private static let glow = 0.6
    /// El contraste del texto con una imagen gris o blanca, y con una de color vivo, donde la letra destaca también
    /// por el tono. Sin contar la sombra.
    static let plainContrast = 3.2, vividContrast = 2.4
    /// El antetítulo, que va teñido, llega a esta parte del contraste del blanco.
    static let badgeShare = 0.88

    init(behind: (lightest: HexColor, average: HexColor), contrast: ColorSchemeContrast) {
        guard contrast != .increased else {
            (veil, veilColor, badge, hasShadow) = (behind.lightest.veil(contrast: 7), .black, .white, false)
            return
        }
        let vividness = behind.average.vividness, shade = behind.average.shade
        veil = behind.lightest.veil(contrast: Self.plainContrast + (Self.vividContrast - Self.plainContrast) * vividness, color: shade)
        (veilColor, hasShadow) = (shade, veil > 0)
        let ground = behind.lightest.mixed(with: shade, by: veil), base = behind.average.mixed(with: shade, by: veil)
        let least = min(4.5, HexColor.white.contrast(with: ground) * Self.badgeShare)
        var ink = HexColor(red: min(1, base.red + Self.glow), green: min(1, base.green + Self.glow), blue: min(1, base.blue + Self.glow)), white = 0.0
        let tint = ink
        while white < 1, ink.contrast(with: ground) < least {
            white = min(1, white + 0.05)
            ink = tint.mixed(with: .white, by: white)
        }
        badge = ink.color
    }
}

private extension HexColor {
    /// De 0, gris, a 1, un color puro. Uno casi negro no cuenta: su tono es ruido.
    var vividness: Double {
        let most = max(red, green, blue)
        return most > 0 ? chroma / most * min(1, most * 2) : 0
    }

    /// El mismo tono, oscuro y algo más vivo. Mezclado con él, un color claro se oscurece sin ensuciarse, que es lo que
    /// hace el negro: de naranja a marrón. El de un gris es negro.
    var shade: HexColor {
        let most = max(red, green, blue), depth = vividness / 2
        guard most > 0 else { return .black }
        func deep(_ value: Double) -> Double { max(0, 1 - (1 - value / most) * 1.25) * depth }
        return HexColor(red: deep(red), green: deep(green), blue: deep(blue))
    }
}

/// Las que ya se han sacado. No dependen del tamaño de la tarjeta, así que redimensionar no las repite.
@MainActor
enum CardBackdrops {
    private static var known: [ArtworkSpec: CardBackdrop] = [:]
    private static var order: [ArtworkSpec] = []
    /// Unos ocho kilobytes cada una.
    static let limit = 200

    /// La de una imagen, si se sabe. Si la imagen ya está en memoria, se saca en el momento: la tarjeta sale
    /// entera desde el primer fotograma.
    static func backdrop(of artwork: ArtworkSpec, request: ArtworkRequest?) -> CardBackdrop? {
        if let known = known[artwork] { return known }
        guard let image = request?.cachedImage?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let new = CardBackdrop(image, isTall: artwork.isTall)
        store(new, for: artwork)
        return new
    }

    /// Fuera del hilo principal: descomprime la imagen.
    static func prepare(_ image: NSImage, for artwork: ArtworkSpec) async {
        guard known[artwork] == nil, let image = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        store(await make(image, isTall: artwork.isTall), for: artwork)
    }

    @concurrent private static func make(_ image: CGImage, isTall: Bool) async -> CardBackdrop? { CardBackdrop(image, isTall: isTall) }

    private static func store(_ backdrop: CardBackdrop?, for artwork: ArtworkSpec) {
        guard let backdrop else { return }
        if known.updateValue(backdrop, forKey: artwork) == nil { order.append(artwork) }
        while order.count > limit { known[order.removeFirst()] = nil }
    }
}

extension ArtworkSpec {
    /// Hecha para una tarjeta vertical: la llena sin más.
    var isTall: Bool {
        guard let width, let height else { return false }
        return Double(height) > Double(width) * 1.15
    }
}
