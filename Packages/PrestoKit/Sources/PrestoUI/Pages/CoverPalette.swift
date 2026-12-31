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

extension EnvironmentValues {
    /// El texto secundario de una página teñida. `nil`: el del sistema.
    @Entry var tintedSecondary: Color?
    /// El modo de la ventana, para lo que se abre desde una página teñida y no va sobre su color.
    @Entry var windowColorScheme = ColorScheme.light
}
