import Accelerate
import AppKit
import SwiftUI

/// La carátula, desenfocada y oscurecida una sola vez por canción, para ponerla detrás de los controles.
///
/// Es una imagen y no un filtro: un material o un `blur` los rehace el sistema cada vez que se pinta algo encima, y
/// el progreso se pinta cada segundo. Así, quieta, no cuesta nada. Va a pocos píxeles porque desenfocada no se nota.
struct ArtworkVeil: Sendable {
    /// Apenas desenfocada y con su luz: el paso de la carátula nítida al fondo.
    let soft: CGImage
    /// Desenfocada del todo y oscurecida: encima se lee texto blanco, sea cual sea la carátula.
    let deep: CGImage
    /// El color medio de `deep`, para «Reducir transparencia».
    let average: BackdropColor

    /// Píxeles por lado.
    static let side = 160
    /// Radios del desenfoque, en partes del lado. El de Música, medido sobre una captura, es de unos 20 puntos en 320.
    static let softRadius = 0.01, deepRadius = 0.06

    /// Luminancia que no pasa ningún punto del fondo. Las manchas claras de la carátula se ven detrás de los controles,
    /// como en Música; con «Aumentar contraste», casi nada. Con ella, `MiniPlayerInk` da el contraste mínimo.
    static func brightest(_ contrast: ColorSchemeContrast) -> Double { contrast == .increased ? 0.02 : 0.17 }

    /// `nil` si no se puede leer la imagen.
    init?(_ image: CGImage, brightest: Double) {
        guard var pixels = Self.pixels(of: image) else { return nil }
        Self.blur(&pixels, radius: Self.softRadius)
        guard let soft = Self.image(of: pixels) else { return nil }
        Self.blur(&pixels, radius: Self.deepRadius)
        var sum = BackdropColor(red: 0, green: 0, blue: 0)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let color = BackdropColor(red: Double(pixels[index]) / 255, green: Double(pixels[index + 1]) / 255, blue: Double(pixels[index + 2]) / 255).softened(to: brightest)
            for (channel, value) in [color.red, color.green, color.blue].enumerated() { pixels[index + channel] = UInt8((value * 255).rounded(.down)) }
            sum = BackdropColor(red: sum.red + color.red, green: sum.green + color.green, blue: sum.blue + color.blue)
        }
        guard let deep = Self.image(of: pixels) else { return nil }
        let count = Double(Self.side * Self.side)
        (self.soft, self.deep, average) = (soft, deep, BackdropColor(red: sum.red / count, green: sum.green / count, blue: sum.blue / count))
    }

    @concurrent static func render(_ image: CGImage, brightest: Double) async -> ArtworkVeil? { ArtworkVeil(image, brightest: brightest) }

    // MARK: Píxeles

    private static func context(_ data: UnsafeMutableRawPointer?) -> CGContext? {
        CGContext(
            data: data, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
    }

    /// Recortada al cuadrado, como la pinta `ArtworkView`.
    private static func pixels(of image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let scale = CGFloat(side) / CGFloat(min(image.width, image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = context(buffer.baseAddress) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2, width: size.width, height: size.height))
            return true
        }
        return isDrawn ? pixels : nil
    }

    private static func image(of pixels: [UInt8]) -> CGImage? {
        var pixels = pixels
        return pixels.withUnsafeMutableBytes { context($0.baseAddress)?.makeImage() }
    }

    /// Tres pasadas de media, que se parecen a un desenfoque gaussiano.
    private static func blur(_ pixels: inout [UInt8], radius: Double) {
        let kernel = UInt32(max(1, (Double(side) * radius).rounded())) * 2 + 1
        var other = [UInt8](repeating: 0, count: pixels.count)
        for _ in 0..<3 {
            pixels.withUnsafeMutableBytes { from in
                other.withUnsafeMutableBytes { to in
                    var source = vImage_Buffer(data: from.baseAddress, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: side * 4)
                    var target = vImage_Buffer(data: to.baseAddress, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: side * 4)
                    _ = vImageBoxConvolve_ARGB8888(&source, &target, nil, 0, 0, kernel, kernel, nil, vImage_Flags(kvImageEdgeExtend))
                }
            }
            swap(&pixels, &other)
        }
    }
}

/// Lo claro que es cada texto sobre el fondo, en blanco. El título y el artista pasan de 4,5:1 con cualquier carátula.
/// Los tiempos, la línea y los símbolos apagados son el gris de Música, medido en una captura: 5:1 sobre negro, y nunca
/// menos de 3:1. Con «Aumentar contraste», todo el texto pasa de 4,5:1.
struct MiniPlayerInk: Equatable {
    var artist = 0.78
    var times = 0.49
    /// Aleatorio y repetir, apagados.
    var quietSymbol = 0.49
    var disabled = 0.3
    /// El círculo de la estrella y del «…».
    var circle = 0.14
    /// Lo reproducido va encima de la línea entera: entre las dos dan el mismo gris que los tiempos.
    var played = 0.39
    var unplayed = 0.16
    var playedOverLine: Double { 1 - (1 - unplayed) * (1 - played) }
    /// Lo que se oscurece la carátula detrás de la cápsula de arriba.
    var shade = 0.64
    /// Y por todo lo ancho.
    var wideShade = 0.0

    init(_ contrast: ColorSchemeContrast) {
        guard contrast == .increased else { return }
        (artist, times, quietSymbol, disabled, circle, played, unplayed, shade, wideShade) = (1, 1, 0.85, 0.5, 0.3, 1, 0.35, 0.8, 0.8)
    }
}

/// Oscurece la carátula detrás de la cápsula de arriba. El cristal toma el color de lo que tiene debajo: sobre una
/// carátula blanca, sus símbolos se quedaban en 2:1. El resto se deja como es, salvo con «Aumentar contraste».
struct MiniPlayerTopShade: View {
    /// Bastante más que la barra de herramientas: que no se vea dónde acaba.
    private static let height: CGFloat = 84

    let model: MiniPlayerModel

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let ink = MiniPlayerInk(contrast)
        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
            // Empieza antes de la cápsula, que llega a la mitad, y con el volumen abierto hasta los botones de la ventana.
            .mask { LinearGradient(stops: [.init(color: .black.opacity(ink.wideShade), location: start), .init(color: .black.opacity(ink.shade), location: start + 0.3)], startPoint: .leading, endPoint: .trailing) }
            .frame(height: Self.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var start: CGFloat { model.isVolumeExpanded ? 0.02 : 0.22 }
}

/// Por encima del panel de la cola o de la letra, lo que acaba justo encima: el fondo de los controles, del revés, que se va
/// fundiendo con el del panel. Sin él se veía una línea entre los dos.
struct MiniPlayerSeam: View {
    let veil: ArtworkVeil?
    let side: CGFloat

    private static let height: CGFloat = 90

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if let veil, !reduceTransparency {
            Image(decorative: veil.deep, scale: 1).resizable().interpolation(.high).frame(width: side, height: side)
                .overlay { Color.black.opacity(MiniPlayerBackdrop.darkening) }
                .scaleEffect(y: -1)
                .frame(height: Self.height, alignment: .top)
                .mask { LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Lo que hay detrás de los controles, de borde a borde: la carátula se va desenfocando y oscureciendo hacia abajo.
struct MiniPlayerBackdrop: View {
    let veil: ArtworkVeil?
    let artwork: ArtworkSpec?
    let side: CGFloat
    /// Lo que ocupan los controles, y lo que tarda en fundirse por encima de ellos.
    let height: CGFloat
    let fade: CGFloat

    /// Lo que se oscurece de arriba abajo, además de la carátula: abajo es casi negra, como en Música.
    static let darkening = 0.8

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack(alignment: .bottom) {
            if let veil, !reduceTransparency {
                image(veil.soft).mask { ramp(from: fade, over: fade * 0.4) }
                image(veil.deep).mask { ramp(from: fade * 0.75, over: fade * 0.75) }
                LinearGradient(colors: [.clear, .black.opacity(Self.darkening)], startPoint: .top, endPoint: .bottom).frame(height: height)
            } else {
                Rectangle().fill(flat.color).mask { if reduceTransparency { ramp(from: 0, over: 0) } else { ramp(from: fade, over: fade) } }
            }
        }
        .frame(width: side, height: side, alignment: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Un color liso: mientras llega la imagen, sin carátula, y con «Reducir transparencia».
    private var flat: BackdropColor {
        veil?.average ?? ArtworkColors.placeholder(artwork).first?.softened(to: ArtworkVeil.brightest(contrast)) ?? BackdropColor(red: 0.1, green: 0.1, blue: 0.11)
    }

    private func image(_ image: CGImage) -> some View {
        Image(decorative: image, scale: 1).resizable().interpolation(.high).frame(width: side, height: side)
    }

    /// Opaco desde `start` puntos por encima de los controles menos `length`, y transparente más arriba.
    private func ramp(from start: CGFloat, over length: CGFloat) -> some View {
        VStack(spacing: 0) {
            Color.clear
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: length)
            Color.black.frame(height: height + start - length)
        }
    }
}
