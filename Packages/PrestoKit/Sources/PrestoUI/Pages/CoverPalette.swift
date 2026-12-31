import AppKit
import SwiftUI

/// El color de una página de álbum o de playlist y con qué texto se lee encima.
///
/// Es el color que Apple da con cada carátula, casi entero y no diluido, que en claro se quedaba en un gris
/// sucio. El texto pasa a claro u oscuro según lo que pida el color, y no según el modo del sistema. Si aun así
/// no se leería, el color se acerca al negro o al blanco lo justo.
struct CoverPalette: Equatable {
    let background: HexColor
    let scheme: ColorScheme

    /// `nil`: sin color, el fondo de siempre. Es lo que toca con las carátulas en blanco y negro: teñir de gris no
    /// dice nada del disco y parece un fallo.
    init?(_ cover: HexColor?) {
        guard let cover, cover.chroma >= Self.minimumChroma else { return nil }
        let candidates = [ColorScheme.dark, .light].map { scheme in (scheme: scheme, mix: Self.mix(for: scheme, over: cover)) }
        // El que menos obligue a cambiar el color; a igualdad, texto blanco, como Música.
        let best = candidates[1].mix < candidates[0].mix ? candidates[1] : candidates[0]
        scheme = best.scheme
        background = cover.mixed(with: best.scheme == .dark ? .black : .white, by: best.mix)
    }

    /// Lo que separa el color más fuerte del más flojo, de 0 a 1.
    static let minimumChroma = 0.1
    /// Lo que se lee el texto secundario sobre el color: el mínimo de la WCAG para texto normal.
    static let minimumContrast = 4.5
    /// Lo que cubre el texto secundario. El del sistema (la mitad) está pensado para blanco o negro: sobre un color
    /// medio obligaría a oscurecerlo tanto que ya no sería el de la carátula.
    static let secondaryOpacity = 0.75
    /// Ese texto: el principal del sistema ya cubre un 85 %.
    static let secondary = Color.primary.opacity(secondaryOpacity / 0.85)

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

    static func secondaryContrast(_ scheme: ColorScheme, over background: HexColor) -> Double {
        let text = background.mixed(with: scheme == .dark ? .white : .black, by: secondaryOpacity)
        return text.contrast(with: background)
    }
}

extension HexColor {
    static let black = HexColor(red: 0, green: 0, blue: 0), white = HexColor(red: 1, green: 1, blue: 1)

    /// Lo lejos que está del gris.
    var chroma: Double { max(red, green, blue) - min(red, green, blue) }

    func mixed(with other: HexColor, by amount: Double) -> HexColor {
        func mix(_ from: Double, _ to: Double) -> Double { from + (to - from) * amount }
        return HexColor(red: mix(red, other.red), green: mix(green, other.green), blue: mix(blue, other.blue))
    }

    /// Luminancia relativa y contraste, como los define la WCAG.
    var luminance: Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
    func contrast(with other: HexColor) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

extension PageModel {
    /// El color de la página, si es de un álbum o de una playlist que lo tiene.
    var coverPalette: CoverPalette? {
        guard case .detail(let header, _, _) = shown else { return nil }
        return CoverPalette(HexColor(header.artwork?.backgroundHex))
    }
}

/// Con qué modo se pinta lo que flota sobre la página: la cápsula, la barra de herramientas y los avisos.
///
/// El cristal claro se lee encima de cualquier color, porque lo aclara. El oscuro casi no lo cambia: sobre una
/// página clara, sus iconos blancos desaparecían. Así que en modo oscuro, sobre una de esas, va en claro.
enum FloatingScheme {
    /// `nil`: el de la ventana.
    static func over(_ palette: CoverPalette?, window: ColorScheme, contrast: ColorSchemeContrast) -> ColorScheme? {
        window == .dark && contrast == .standard && palette?.scheme == .light ? .light : nil
    }
}

extension View {
    /// La cápsula del reproductor, que flota sobre la página que se ve.
    func floatsOverPage(of root: RootModel) -> some View {
        BodyCount.add("PlayerOverPage")
        return modifier(FloatsOverPage(page: root.page(for: root.navigation.current)))
    }
    func floats(over page: PageModel) -> some View { modifier(FloatsOverPage(page: page)) }
    /// La barra de herramientas de la ventana, que no hereda el modo de lo que tiene debajo.
    func toolbarFloatsOverPage(of root: RootModel) -> some View { modifier(ToolbarOverPage(root: root)) }
}

private struct FloatsOverPage: ViewModifier {
    let page: PageModel

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let palette = page.coverPalette, floating = FloatingScheme.over(palette, window: scheme, contrast: contrast) ?? scheme
        content
            .environment(\.colorScheme, floating)
            .environment(\.isOnTintedGlass, floating == .light && contrast == .standard && palette != nil)
    }
}

private struct ToolbarOverPage: ViewModifier {
    let root: RootModel

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        // Con la letra a pantalla completa, la página está debajo.
        let palette = root.isLyricsFullScreen ? nil : root.page(for: root.navigation.current).coverPalette
        let floating = FloatingScheme.over(palette, window: scheme, contrast: contrast)
        content
            .toolbarColorScheme(floating, for: .windowToolbar)
            .background { TitlebarAppearance(scheme: floating) }
    }
}

/// El modo de la barra de título, con la de herramientas dentro. `nil`: el de la ventana.
///
/// Con AppKit: `toolbarColorScheme` solo cambia los iconos. El cristal en el que van y el campo de buscar seguían
/// en oscuro, y con un panel abierto el campo cae mitad sobre la página y mitad sobre él.
struct TitlebarAppearance: NSViewRepresentable {
    let scheme: ColorScheme?

    func makeNSView(context: Context) -> Holder { Holder() }
    func updateNSView(_ view: Holder, context: Context) { view.scheme = scheme }
    static func dismantleNSView(_ view: Holder, coordinator: ()) { view.scheme = nil }

    final class Holder: NSView {
        var scheme: ColorScheme? { didSet { if scheme != oldValue { apply() } } }

        override func viewDidMoveToWindow() { apply() }

        private func apply() {
            // Los semáforos van en la barra, y la barra, en lo que ocupa todo el ancho.
            guard let bar = window?.standardWindowButton(.closeButton)?.superview?.superview, bar !== window?.contentView else { return }
            bar.appearance = scheme.flatMap { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) }
        }
    }
}

extension EnvironmentValues {
    /// El color de la página sobre la que está la vista. `nil`: el fondo de siempre.
    @Entry var coverPalette: CoverPalette?
    /// Va en un cristal claro con el color de la página debajo, que queda en un tono medio: el color de énfasis no se
    /// distingue de él.
    @Entry var isOnTintedGlass = false
    /// El modo de la ventana, para lo que se abre desde una página teñida y no va sobre su color.
    @Entry var windowColorScheme = ColorScheme.light
}
