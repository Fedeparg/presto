import SwiftUI

/// Un color de una carátula, en sRGB, para poder medir y limitar lo claro que es.
struct BackdropColor: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    /// Luminancia relativa, de 0 a 1: la que usa la fórmula del contraste (WCAG).
    var luminance: Double { 0.2126 * Self.linear(red) + 0.7152 * Self.linear(green) + 0.0722 * Self.linear(blue) }

    /// Sobre negro, dejando ver esta parte.
    func faded(to strength: Double) -> BackdropColor { BackdropColor(red: red * strength, green: green * strength, blue: blue * strength) }

    /// El mismo tono, oscurecido lo justo para no pasar de esa luminancia.
    func limited(to brightest: Double) -> BackdropColor {
        let luminance = luminance
        guard luminance > brightest else { return self }
        let scale = brightest / luminance
        return BackdropColor(red: Self.encoded(Self.linear(red) * scale), green: Self.encoded(Self.linear(green) * scale), blue: Self.encoded(Self.linear(blue) * scale))
    }

    /// Como `limited`, pero sin un tope brusco: lo oscuro apenas cambia y lo claro se acerca a esa luminancia sin
    /// llegar. En una imagen, así no quedan manchas lisas donde estaba lo más claro.
    func softened(to brightest: Double) -> BackdropColor {
        let excess = luminance / brightest
        return limited(to: brightest * excess / (1 + excess * excess).squareRoot())
    }

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    /// Contraste entre dos luminancias, de 1 a 21.
    static func contrast(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }

    /// El medio entre dos.
    static func average(_ a: BackdropColor, _ b: BackdropColor) -> BackdropColor {
        BackdropColor(red: (a.red + b.red) / 2, green: (a.green + b.green) / 2, blue: (a.blue + b.blue) / 2)
    }

    private static func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
    private static func encoded(_ value: Double) -> Double { value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055 }
}

/// Los colores de los cuatro cuartos de una carátula: arriba a la izquierda, arriba a la derecha, abajo a la
/// izquierda y abajo a la derecha. No hace falta ningún filtro de desenfoque, que costaría memoria del tamaño
/// de la ventana.
enum ArtworkColors {
    /// Lo que se sabe sin cargar la imagen: el color de fondo que manda Apple, liso.
    static func placeholder(_ artwork: ArtworkSpec?) -> [BackdropColor] {
        HexColor(artwork?.backgroundHex).map { Array(repeating: BackdropColor(red: $0.red, green: $0.green, blue: $0.blue), count: 4) } ?? []
    }

    /// - Returns: `nil` si se ha cancelado: ya se pide la de otra canción, y esta no puede pisarla. Vacío si no
    ///   hay imagen.
    @MainActor
    static func load(_ artwork: ArtworkSpec?, image: @MainActor (ArtworkRequest) async throws -> NSImage = { try await $0.load() }) async -> [BackdropColor]? {
        guard let request = ArtworkRequest(artwork, size: CGSize(width: 16, height: 16), scale: 2) else { return [] }
        let image = try? await image(request)
        guard !Task.isCancelled else { return nil }
        return image.map(quadrants) ?? []
    }

    static func quadrants(of image: NSImage) -> [BackdropColor] {
        var pixels = [UInt8](repeating: 0, count: 2 * 2 * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let context = CGContext(
                      data: buffer.baseAddress, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.interpolationQuality = .medium
            context.draw(source, in: CGRect(x: 0, y: 0, width: 2, height: 2))
            return true
        }
        guard drawn else { return [] }
        return stride(from: 0, to: pixels.count, by: 4).map {
            BackdropColor(red: Double(pixels[$0]) / 255, green: Double(pixels[$0 + 1]) / 255, blue: Double(pixels[$0 + 2]) / 255)
        }
    }
}

/// Cuánto de la carátula se deja ver detrás de la letra, según los ajustes de accesibilidad.
struct BackdropLook: Equatable {
    /// Parte del color que queda sobre el negro.
    var strength: Double
    /// Luminancia máxima. Con una carátula blanca, sin tope, la letra blanca dejaba de leerse.
    var brightest: Double

    init(contrast: ColorSchemeContrast, reduceTransparency: Bool) {
        let isPlain = contrast == .increased || reduceTransparency
        (strength, brightest) = isPlain ? (0.2, 0.02) : (0.68, 0.05)
    }

    func color(_ color: BackdropColor) -> BackdropColor { color.faded(to: strength).limited(to: brightest) }
}

/// Fondo de la letra a pantalla completa: un degradado entre los colores de la carátula, siempre lo bastante
/// oscuro para que el texto blanco se lea encima.
struct ArtworkBackdrop: View {
    let artwork: ArtworkSpec?

    @State private var colors: [BackdropColor] = []
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let look = BackdropLook(contrast: contrast, reduceTransparency: reduceTransparency)
        let shown = (colors.count == 4 ? colors : ArtworkColors.placeholder(artwork)).map { look.color($0).color }
        ZStack {
            Color.black
            if shown.count == 4 {
                // En diagonal. Un degradado de malla costaba 22 MB más.
                LinearGradient(colors: [shown[0], shown[1], shown[3], shown[2]], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .animation(Motion.replace, value: colors)
        .ignoresSafeArea()
        .task(id: artwork) { if let new = await ArtworkColors.load(artwork) { colors = new } }
    }
}

/// Lo que se tiñe el panel lateral de la letra con el color de la carátula, como en Música: muy poco, para que
/// siga siendo el panel del sistema. Debajo va el fondo de la ventana casi opaco: la columna del sistema deja ver
/// la página, y con carátulas detrás la letra atenuada no se leía. Con «Aumentar contraste» no hay tinte, y con
/// «Reducir transparencia» el fondo es opaco del todo.
struct ArtworkTint: View {
    let artwork: ArtworkSpec?

    @State private var colors: [BackdropColor] = []
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// Lo opaco que es el fondo de debajo.
    static let backing = 0.8
    /// Parte del panel que tapa. En claro, con una carátula negra, más oscurecería el fondo y la letra atenuada
    /// bajaría de 3:1.
    static func strength(_ colorScheme: ColorScheme) -> Double { colorScheme == .dark ? 0.55 : 0.15 }
    /// En oscuro, el color no pasa de aquí: el fondo tiene que seguir siéndolo.
    static let brightestInDark = 0.025

    static func color(_ color: BackdropColor, in colorScheme: ColorScheme) -> BackdropColor {
        colorScheme == .dark ? color.limited(to: brightestInDark) : color
    }

    var body: some View {
        let source = colors.count == 4 ? colors : ArtworkColors.placeholder(artwork)
        ZStack {
            Rectangle().fill(.background).opacity(reduceTransparency || contrast == .increased ? 1 : Self.backing)
            if contrast == .standard, source.count == 4 {
                LinearGradient(
                    colors: [(0, 1), (2, 3)].map { Self.color(.average(source[$0.0], source[$0.1]), in: colorScheme).color },
                    startPoint: .top, endPoint: .bottom
                )
                .opacity(Self.strength(colorScheme))
            }
        }
        .animation(Motion.replace, value: colors)
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .task(id: artwork) { if let new = await ArtworkColors.load(artwork) { colors = new } }
    }
}
