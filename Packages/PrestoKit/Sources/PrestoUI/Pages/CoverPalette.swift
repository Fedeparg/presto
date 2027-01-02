import SwiftUI

/// El color de una página de álbum o de playlist y con qué texto se lee encima.
///
/// En modo oscuro, el que pinta Música: el que Apple da con la carátula, con su tono y su viveza, llevado a una
/// claridad oscura; si ya es más oscuro, tal cual. Comparado con tres álbumes suyos, de color claro, medio y casi negro, sale
/// el mismo.
///
/// En modo claro no hay con qué comparar y se queda como estaba: el color de la carátula casi entero, con el texto
/// claro u oscuro según lo que pida. Si aun así no se leería, el color se acerca al negro o al blanco lo justo.
struct CoverPalette: Equatable {
    let background: HexColor
    let scheme: ColorScheme
    /// Con qué se escribe encima. Música no usa los `textColor` que manda Apple (un cian, donde ella pinta casi blanco):
    /// suma lo mismo a los tres canales del color de la página o, si es clara, lo resta.
    let primary: HexColor, secondary: HexColor

    /// `nil`: Apple no manda color con esa carátula, y va el fondo de siempre. Los casi negros sí cuentan, como en
    /// Música; de los grises del todo no hay captura, y van igual.
    /// - Parameter window: el modo de la ventana.
    init?(_ cover: HexColor?, in window: ColorScheme) {
        guard let cover else { return nil }
        guard window == .light else {
            self.init(background: cover.darkened(to: Self.darkLightness), scheme: .dark)
            return
        }
        let candidates = [ColorScheme.dark, .light].map { scheme in (scheme: scheme, mix: Self.mix(for: scheme, over: cover)) }
        // El que menos obligue a cambiar el color; a igualdad, texto blanco, como Música.
        let best = candidates[1].mix < candidates[0].mix ? candidates[1] : candidates[0]
        self.init(background: cover.mixed(with: best.scheme == .dark ? .black : .white, by: best.mix), scheme: best.scheme)
    }

    private init(background: HexColor, scheme: ColorScheme) {
        (self.background, self.scheme) = (background, scheme)
        func text(from offset: Double) -> (color: HexColor, offset: Double) {
            let steps = stride(from: offset, through: 1, by: 0.005).lazy.map { (color: background.shifted(by: scheme == .dark ? $0 : -$0), offset: $0) }
            return steps.first { $0.color.contrast(with: background) >= Self.minimumContrast } ?? (scheme == .dark ? .white : .black, 1)
        }
        let quiet = text(from: Self.secondaryOffset)
        secondary = quiet.color
        primary = text(from: max(quiet.offset, scheme == .dark ? Self.offsetOnDark : Self.offsetOnLight)).color
        let main = primary, least = secondary.contrast(with: background)
        captionOpacity = stride(from: 0.5, through: 1, by: 0.01).first { background.mixed(with: main, by: $0).contrast(with: background) >= least } ?? 1
    }

    /// Lo que suma o resta Música, medido en sus capturas: 234, 185 y 128 de 255. El secundario, en una página blanca, se
    /// le queda en 3,95:1; ahí va un poco más fuerte.
    private static let offsetOnDark = 234.0 / 255, offsetOnLight = 185.0 / 255, secondaryOffset = 128.0 / 255

    /// La claridad de la página en modo oscuro, en OKLab. La carátula que ya es más oscura no se aclara.
    static let darkLightness = 0.3
    /// Lo que se lee el texto secundario sobre el color: el mínimo de la WCAG para texto normal.
    static let minimumContrast = 4.5
    /// Lo que cubriría un texto secundario blanco o negro para el que se busca el fondo. El del sistema (la mitad) está
    /// pensado para blanco o negro: sobre un color medio obligaría a oscurecerlo tanto que ya no sería el de la carátula.
    static let secondaryOpacity = 0.75

    /// El secundario como parte del principal: las tarjetas pintan los dos en una sola imagen de un color.
    let captionOpacity: Double

    /// Lo que tiene que destacar un dibujo sobre el color, según la WCAG.
    static let minimumMarkContrast = 3.0
    /// Con qué se pinta una marca que lleva su propio color: ese, si se ve sobre el de la página, o el del texto.
    func mark(_ color: HexColor) -> HexColor {
        color.contrast(with: background) >= Self.minimumMarkContrast ? color : scheme == .dark ? .white : .black
    }

    /// Cuánto hay que acercar el color al negro (o al blanco) para que se lea el texto de ese modo.
    private static func mix(for scheme: ColorScheme, over cover: HexColor) -> Double {
        let end = scheme == .dark ? HexColor.black : .white
        return stride(from: 0, through: 1, by: 0.02).first { secondaryContrast(scheme, over: cover.mixed(with: end, by: $0)) >= minimumContrast } ?? 1
    }

    /// La luminancia de un texto que se lee a 4,5:1 en el cristal claro de las columnas. El cristal tapa algo más de la
    /// mitad del color y nunca pasa de ededed: medido en capturas, con algo de margen.
    var brightestOnLightGlass: Double { min(0.145, (background.mixed(with: .white, by: 0.52).luminance + 0.05) / 4.75 - 0.05) }

    static func secondaryContrast(_ scheme: ColorScheme, over background: HexColor) -> Double {
        let text = background.mixed(with: scheme == .dark ? .white : .black, by: secondaryOpacity)
        return text.contrast(with: background)
    }
}

extension HexColor {
    static let black = HexColor(red: 0, green: 0, blue: 0), white = HexColor(red: 1, green: 1, blue: 1)

    /// Lo que separa el color más fuerte del más flojo, de 0 a 1.
    var chroma: Double { max(red, green, blue) - min(red, green, blue) }

    /// En OKLab, que separa la claridad del color como los ve el ojo: https://bottosson.github.io/posts/oklab/
    var oklab: (lightness: Double, a: Double, b: Double) {
        let (r, g, b) = (Self.linear(red), Self.linear(green), Self.linear(blue))
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    /// El mismo tono y la misma viveza, con esa claridad como mucho.
    func darkened(to lightness: Double) -> HexColor {
        let lab = oklab
        guard lab.lightness > lightness else { return self }
        let l = pow(lightness + 0.3963377774 * lab.a + 0.2158037573 * lab.b, 3)
        let m = pow(lightness - 0.1055613458 * lab.a - 0.0638541728 * lab.b, 3)
        let s = pow(lightness - 0.0894841775 * lab.a - 1.2914855480 * lab.b, 3)
        func channel(_ value: Double) -> Double { value <= 0.0031308 ? max(0, 12.92 * value) : min(1, 1.055 * pow(value, 1 / 2.4) - 0.055) }
        return HexColor(
            red: channel(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s), green: channel(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
            blue: channel(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
        )
    }

    /// El mismo tono, oscurecido lo justo para no pasar de esa luminancia.
    func dimmed(to brightest: Double) -> HexColor {
        // A una claridad en OKLab, los colores muy vivos se recortan y quedan más luminosos que los demás.
        stride(from: oklab.lightness, to: 0, by: -0.01).lazy.map(darkened).first { $0.luminance <= brightest } ?? .black
    }

    /// Lo mismo a los tres canales, sin salirse.
    func shifted(by amount: Double) -> HexColor {
        func shift(_ channel: Double) -> Double { min(1, max(0, channel + amount)) }
        return HexColor(red: shift(red), green: shift(green), blue: shift(blue))
    }

    func mixed(with other: HexColor, by amount: Double) -> HexColor {
        func mix(_ from: Double, _ to: Double) -> Double { from + (to - from) * amount }
        return HexColor(red: mix(red, other.red), green: mix(green, other.green), blue: mix(blue, other.blue))
    }

    /// Luminancia relativa y contraste, como los define la WCAG.
    var luminance: Double { 0.2126 * Self.linear(red) + 0.7152 * Self.linear(green) + 0.0722 * Self.linear(blue) }
    private static func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
    func contrast(with other: HexColor) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

extension PageModel {
    /// El color de la página, si es de un álbum o de una playlist que lo tiene.
    /// - Parameter window: el modo de la ventana.
    func coverPalette(in window: ColorScheme) -> CoverPalette? {
        guard case .detail(let header, _, _) = shown else { return nil }
        return CoverPalette(HexColor(header.artwork?.backgroundHex), in: window)
    }

    /// La página lleva color, que se ve también bajo la barra lateral y el panel, que son de cristal, como en Música.
    func isColored(in window: ColorScheme, contrast: ColorSchemeContrast) -> Bool { contrast == .standard && coverPalette(in: window) != nil }

    /// El modo de la cápsula. Sobre una página sin color, el de la ventana.
    func capsuleScheme(in window: ColorScheme, contrast: ColorSchemeContrast) -> ColorScheme {
        contrast == .standard ? coverPalette(in: window)?.scheme ?? window : window
    }

    /// A dark capsule: what is lit on it is added to what is behind (`GlassInk`).
    func isOnDarkCapsule(in window: ColorScheme, contrast: ColorSchemeContrast) -> Bool {
        contrast == .standard && capsuleScheme(in: window, contrast: contrast) == .dark
    }
}

extension View {
    /// Lo que va en un cristal sobre la página que se ve: las columnas y la cápsula.
    func overCurrentPage(of root: RootModel) -> some View { modifier(OverCurrentPage(root: root)) }
    /// La cápsula.
    func matchesCurrentPage(of root: RootModel) -> some View { modifier(MatchesCurrentPage(root: root)) }
    /// Lo que flota sobre la página y lleva texto en el color de énfasis.
    func floats(over page: PageModel) -> some View { modifier(FloatsOverPage(page: page)) }
}

/// Aparte, para que al cambiar de página no se vuelva a evaluar más que esto.
private struct OverCurrentPage: ViewModifier {
    let root: RootModel

    func body(content: Content) -> some View { content.floats(over: root.page(for: root.navigation.current)) }
}

/// La cápsula es clara u oscura como la página que tiene debajo, y no como la ventana. Así va en Música: en claro, sobre
/// un álbum oscuro, es oscura y su texto blanco.
private struct MatchesCurrentPage: ViewModifier {
    let root: RootModel

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let page = root.page(for: root.navigation.current)
        content.floats(over: page).environment(\.colorScheme, page.capsuleScheme(in: scheme, contrast: contrast))
            .environment(\.isOnDarkCapsule, page.isOnDarkCapsule(in: scheme, contrast: contrast))
    }
}

/// Un color vivo en un cristal claro con el de la página debajo. Sobre un álbum oscuro el cristal se queda en un tono
/// medio, y ahí Música oscurece el azul hasta 0055d1; sobre uno claro lo deja como es.
///
/// On the dark capsule Music does not paint a color: it adds one to what is behind. Over a dark page that is its blue
/// (69ace7), and over a light or colorful cover it turns pale and bright, where a solid blue of any shade is lost.
struct GlassInk: ShapeStyle {
    var color = Color.accentColor
    /// Un texto se oscurece lo justo para llegar a 4,5:1. Los iconos llevan su nombre al lado o su sitio fijo.
    var isText = false

    /// La luminancia que no pasan los iconos: la de 0055d1.
    private static let icon = 0.11
    /// How light a lit icon of Music is on its dark capsule over a dark page (69ace7).
    private static let litLuminance = 0.37
    /// The most the accent is whitened to get there: that of the palest lit icon of Music (97b9f6).
    private static let palest = 0.55
    /// The glass of the dark capsule over the window (3e3d40), which is there before anything is added.
    private static let darkGlass = HexColor(red: 62 / 255, green: 61 / 255, blue: 64 / 255)

    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        ink(in: environment).blendMode(environment.isOnDarkCapsule ? .plusLighter : .normal)
    }

    /// The color painted; on the dark capsule, the one added to what is behind.
    func ink(in environment: EnvironmentValues) -> Color {
        if environment.isOnDarkCapsule {
            let own = HexColor(color, in: environment), steps = stride(from: 0, through: Self.palest, by: 0.05).lazy.map { own.mixed(with: .white, by: $0) }
            let seen = steps.first { $0.luminance >= Self.litLuminance } ?? own.mixed(with: .white, by: Self.palest)
            let glass = Self.darkGlass
            return HexColor(red: max(0, seen.red - glass.red), green: max(0, seen.green - glass.green), blue: max(0, seen.blue - glass.blue)).color
        }
        guard let page = environment.pageUnderGlass else { return color }
        if isText { return HexColor(color, in: environment).dimmed(to: page.brightestOnLightGlass).color }
        return page.scheme == .dark ? HexColor(color, in: environment).dimmed(to: Self.icon).color : color
    }
}

private struct FloatsOverPage: ViewModifier {
    let page: PageModel

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let palette = scheme == .light && contrast == .standard ? page.coverPalette(in: scheme) : nil
        content.environment(\.isOnTintedGlass, palette != nil).environment(\.pageUnderGlass, palette)
    }
}

extension EnvironmentValues {
    /// El color de la página sobre la que está la vista. `nil`: el fondo de siempre.
    @Entry var coverPalette: CoverPalette?
    /// Va en un cristal claro con el color de la página debajo, que queda en un tono medio: un texto en el
    /// color de énfasis no se lee.
    @Entry var isOnTintedGlass = false
    /// Y ese color.
    @Entry var pageUnderGlass: CoverPalette?
    /// It is on the dark capsule.
    @Entry var isOnDarkCapsule = false
    /// El modo de la ventana, para lo que se abre desde una página teñida y no va sobre su color.
    @Entry var windowColorScheme = ColorScheme.light
}
