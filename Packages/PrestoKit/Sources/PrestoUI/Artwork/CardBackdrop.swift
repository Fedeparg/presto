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
    private static let width = 63, below = width / 3, above = 8

    init(tone: CardTone) { (reflection, self.tone) = (nil, tone) }

    /// - Parameter isTall: la imagen llena la tarjeta y no hay nada que prolongar.
    /// - Returns: `nil` si no se puede dibujar.
    init?(_ image: CGImage, isTall: Bool) {
        let strip = isTall ? nil : Self.strip(of: image)
        if !isTall, strip == nil { return nil }
        guard let tone = CardTone(image, extendedBy: strip) else { return nil }
        (reflection, self.tone) = (strip, tone)
    }

    /// El reflejo de la parte de abajo, borroso, y transparente hacia arriba.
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
        guard let data = context.data else { return nil }
        // Dos pasadas de un filtro triangular se parecen lo bastante a un desenfoque gaussiano.
        var source = vImage_Buffer(data: data, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: context.bytesPerRow)
        for _ in 0..<2 {
            guard let copy = malloc(context.bytesPerRow * height) else { return nil }
            defer { free(copy) }
            var target = vImage_Buffer(data: copy, height: source.height, width: source.width, rowBytes: source.rowBytes)
            guard vImageTentConvolve_ARGB8888(&source, &target, nil, 0, 0, 7, 7, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError else { return nil }
            memcpy(data, copy, context.bytesPerRow * height)
        }
        // Opaca hasta el borde de la carátula y un píxel más, que al estirarla se mezcla con el siguiente; desde ahí se va.
        context.setBlendMode(.destinationIn)
        guard let fade = CGGradient(colorsSpace: nil, colors: [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 1]) else { return nil }
        context.drawLinearGradient(fade, start: CGPoint(x: 0, y: below + 1), end: CGPoint(x: 0, y: below + above), options: .drawsBeforeStartLocation)
        return context.makeImage()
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

/// Con qué se escribe en una tarjeta grande: siempre en blanco, sobre el negro justo para que se lea.
struct CardInk: Equatable {
    /// Cuánto negro se pone detrás.
    let veil: Double
    /// El del antetítulo: el color de la tarjeta, aclarado, como en Música.
    let badge: Color

    /// Lo que suma al color de debajo la letra translúcida de Música.
    private static let glow = 0.6

    init(behind: (lightest: HexColor, average: HexColor), contrast: ColorSchemeContrast) {
        // Algo por encima del mínimo: si no, con una imagen clara el antetítulo solo podría ser blanco.
        veil = behind.lightest.veil(contrast: contrast == .increased ? 7 : 5)
        guard contrast != .increased else {
            badge = .white
            return
        }
        let ground = behind.lightest.veiled(veil), base = behind.average.veiled(veil)
        var ink = HexColor(red: min(1, base.red + Self.glow), green: min(1, base.green + Self.glow), blue: min(1, base.blue + Self.glow)), white = 0.0
        let tint = ink
        while white < 1, ink.contrast(with: ground) < 4.5 {
            white = min(1, white + 0.05)
            ink = tint.mixed(with: .white, by: white)
        }
        badge = ink.color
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
