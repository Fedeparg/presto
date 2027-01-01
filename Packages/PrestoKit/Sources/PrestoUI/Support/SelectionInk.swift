import AppKit
import SwiftUI

/// Los colores de una fila elegida: los del sistema para sus listas.
///
/// Con el teclado en la lista y la ventana activa, los de énfasis; si no, los apagados, que es como se ve en
/// cualquier lista del Mac dónde van a parar las teclas. SwiftUI solo los da dentro de `List`, y estas filas no
/// lo son (ver `TrackRowView`): se piden por su nombre a AppKit, que los cambia con el color de énfasis, el modo
/// oscuro y «Aumentar contraste». `Color.accentColor` con texto blanco no llegaba a 4,5:1 con casi ninguno.
///
/// Sobre el color de una carátula, el de énfasis, como en Música, que solo allí deja el del sistema; oscurecido lo justo
/// para que el texto blanco llegue a 4,5:1.
enum SelectionInk: ShapeStyle {
    /// El fondo.
    case fill
    /// El fondo de las filas impares de una tabla.
    case stripe
    /// El título y los botones.
    case main
    /// El artista, el álbum, el número y la duración.
    case detail

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        let isEmphasized = environment.isSelectionEmphasized
        switch self {
        case .fill where isEmphasized && environment.coverPalette != nil: return AnyShapeStyle(Self.onCover(HexColor(.accentColor, in: environment)).color)
        case .fill: return AnyShapeStyle(Color(nsColor: isEmphasized ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor))
        case .stripe: return AnyShapeStyle(Color(nsColor: .alternatingContentBackgroundColors[1]))
        case .main: return isEmphasized ? AnyShapeStyle(Self.text) : AnyShapeStyle(.primary)
        case .detail: return isEmphasized ? AnyShapeStyle(Self.text.opacity(environment.colorSchemeContrast == .increased || environment.coverPalette != nil ? 1 : 0.85)) : AnyShapeStyle(.secondary)
        }
    }

    private static let text = Color(nsColor: .alternateSelectedControlTextColor)
    /// El fondo sobre el color de una carátula: el de énfasis, con la luminancia con la que el blanco llega a 4,5:1.
    static func onCover(_ accent: HexColor) -> HexColor { accent.dimmed(to: 1.05 / 4.5 - 0.05) }
}

/// El texto de la página. Sobre el color de una carátula, el de `CoverPalette`.
enum PageInk: ShapeStyle {
    case primary, secondary

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        guard let palette = environment.coverPalette else { return self == .primary ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary) }
        return AnyShapeStyle((self == .primary ? palette.primary : palette.secondary).color)
    }
}

/// Las marcas de una fila que llevan su propio color. Sobre el de una carátula puede no verse, y entonces van como el
/// texto: el amarillo y el azul del sistema se perdían en un coral.
enum PageMark: ShapeStyle {
    /// La estrella de una favorita. Sobre el color de una carátula, gris como el número, igual que en Música, que en las
    /// demás listas y en la cápsula la deja amarilla.
    case favorite
    /// Las barritas de la que suena.
    case playing

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle { AnyShapeStyle(color(in: environment)) }

    func color(in environment: EnvironmentValues) -> Color {
        guard let palette = environment.coverPalette else { return self == .favorite ? FavoriteStarColor().resolve(in: environment) : .accentColor }
        if self == .favorite { return palette.secondary.color }
        let own = Color.accentColor
        let wanted = HexColor(own, in: environment), shown = palette.mark(wanted)
        return shown == wanted ? own : shown.color
    }
}

/// El color de lo que hay en una fila, según esté elegida o no.
enum RowInk: ShapeStyle {
    /// El título y los botones.
    case main
    /// El artista, el álbum, el número y la duración.
    case detail

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        switch self {
        case .main: environment.isRowSelected ? AnyShapeStyle(SelectionInk.main) : AnyShapeStyle(PageInk.primary)
        case .detail: environment.isRowSelected ? AnyShapeStyle(SelectionInk.detail) : AnyShapeStyle(PageInk.secondary)
        }
    }
}

extension EnvironmentValues {
    /// Lo elegido se pinta con el color de énfasis: las teclas van a esa lista. Lo pone cada lista
    /// (`emphasizesSelection`); fuera de una, sí.
    @Entry var isSelectionEmphasized = true
}

extension View {
    /// - Parameter isFocused: la lista tiene el teclado.
    func emphasizesSelection(_ isFocused: Bool) -> some View { modifier(SelectionEmphasis(isFocused: isFocused)) }
}

private struct SelectionEmphasis: ViewModifier {
    let isFocused: Bool

    @Environment(RootModel.self) private var root: RootModel?
    @Environment(\.appearsActive) private var appearsActive

    func body(content: Content) -> some View {
        content.environment(\.isSelectionEmphasized, isFocused && (root?.simulatedActivity ?? appearsActive))
    }
}
