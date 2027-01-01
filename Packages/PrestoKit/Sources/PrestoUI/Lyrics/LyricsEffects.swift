import SwiftUI

/// Todo lo que se ajusta a ojo en la letra, en un solo sitio. De dónde sale cada valor, en
/// `docs/fases/fase-8-letra-relleno.md`.
enum LyricsTuning {
    // MARK: Desplazamiento

    /// Muelle con el que la letra pasa a la línea siguiente: arranca deprisa y frena despacio. Más
    /// corto, más brusco; con `bounce` por encima de 0, se pasa y vuelve.
    static let scrollDuration = 0.5
    static let scrollBounce = 0.0
    /// Las líneas de debajo de la actual salen una detrás de otra, con este retraso en segundos.
    static let cascadeStep = 0.04
    /// A partir de esta línea ya no se retrasan más.
    static let cascadeLimit = 8

    // MARK: Desenfoque

    /// Radio que se añade por cada línea de distancia, y su tope. En partes del tamaño de la letra.
    static let blurPerLine: CGFloat = 0.03
    static let blurLimit: CGFloat = 0.13
    /// Parte de ese desenfoque que se queda en el minirreproductor: con la letra más pequeña y en una columna
    /// estrecha, entero no dejaba leer lo que viene.
    static let miniBlur: CGFloat = 0.4
    /// En el panel, nada: en Música lo que se ve es el desvanecido. Arriba del todo desenfoca el sistema.
    static let panelBlur: CGFloat = 0
    /// Líneas de distancia a partir de las cuales el desenfoque ya no crece.
    static let farthest = Int((blurLimit / blurPerLine).rounded(.up))
    /// Lo que tarda en quitarse al desplazar a mano.
    static let sharpenDuration = 0.25

    // MARK: Desvanecido

    /// Altura, de 0 a 1, a la que empieza a apagarse, y lo que queda en el borde de abajo. Medido en Música.
    static let fadeStart = 0.5
    static let fadeEnd = 0.06

    /// Lo que se ve el verso que suena en el panel. En claro, el negro de Música no llega a serlo.
    static func brightest(_ scheme: ColorScheme) -> Double { scheme == .light ? 0.75 : 1 }

    /// `nil`, sin desvanecido.
    static func fade(from brightest: Double?) -> [Gradient.Stop] {
        let top = Color.black.opacity(brightest ?? 1)
        return [.init(color: top, location: 0), .init(color: top, location: fadeStart), .init(color: brightest.map { .black.opacity($0 * fadeEnd) } ?? top, location: 1)]
    }

    // MARK: Brillo

    /// Radio del resplandor, en partes del tamaño de la letra.
    static let glowRadius: CGFloat = 0.22
    /// Fuerza junto al corte, y la que queda en lo ya cantado.
    static let glowAtCut = 0.75
    static let glowBehind = 0.25
    /// Cuánto tarda en pasar de una a otra, en partes del tamaño de la letra.
    static let glowTrail: CGFloat = 3

    // MARK: Traducción y pronunciación

    /// Su tamaño, en partes del de la línea que acompañan.
    static let extraSize: CGFloat = 0.62

    // MARK: Desplazar a mano

    /// Lo que hay que estar quieto para que la letra vuelva sola, en el siguiente cambio de línea.
    static let quietTime: TimeInterval = 2
}

/// Qué efectos tocan según los ajustes de accesibilidad.
struct LyricsEffects: Equatable {
    /// El desplazamiento y el desenfoque se animan, y las líneas salen en cascada.
    var isAnimated: Bool
    var isBlurred: Bool
    var isGlowing: Bool
    /// Se apaga hacia el borde de abajo.
    var isFaded: Bool { isBlurred }
    /// Cuánto se ven las líneas que no suenan.
    var dimmed: Double
    /// Y los puntos de una pausa antes de encenderse.
    var unlit: Double

    init(reduceMotion: Bool, reduceTransparency: Bool, contrast: ColorSchemeContrast, colorScheme: ColorScheme, isPanel: Bool = false) {
        isAnimated = !reduceMotion
        isBlurred = !reduceTransparency && contrast == .standard
        // En claro la letra es negra: un halo oscuro no brilla, ensucia.
        isGlowing = isBlurred && colorScheme == .dark
        dimmed = LyricsStyle.dimmed(contrast, reduceTransparency: reduceTransparency, colorScheme: colorScheme, isPanel: isPanel)
        // En Música casi no se ven.
        unlit = isPanel && isBlurred ? 0.09 / LyricsTuning.brightest(colorScheme) : dimmed
    }

    @MainActor var scroll: Animation? { isAnimated && !UIAutomation.disablesAnimations ? Self.spring : nil }

    static var spring: Animation { .spring(duration: LyricsTuning.scrollDuration, bounce: LyricsTuning.scrollBounce) }

    /// Radio del desenfoque a `distance` líneas de la actual.
    func blur(distance: Int, style: LyricsStyle) -> CGFloat {
        isBlurred ? min(CGFloat(distance) * LyricsTuning.blurPerLine, LyricsTuning.blurLimit) * style.fontSize * style.blur : 0
    }
}

/// Los efectos que tocan donde está la vista: `@LyricsEffectsReader private var effects`.
@propertyWrapper
struct LyricsEffectsReader: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isLyricsPanel) private var isPanel

    var wrappedValue: LyricsEffects {
        LyricsEffects(reduceMotion: reduceMotion, reduceTransparency: reduceTransparency, contrast: contrast, colorScheme: colorScheme, isPanel: isPanel)
    }
}

extension EnvironmentValues {
    /// La letra va en la columna lateral de la ventana.
    @Entry var isLyricsPanel = false
}

/// Cómo está una línea. La escribe `LyricsFollower` y solo la mira su fila: al avanzar se evalúan las
/// que están cerca de la actual, y no la letra entera.
@MainActor
@Observable
final class LyricLineState {
    struct Look: Equatable {
        var isHighlighted = false
        /// Líneas que la separan de la actual, hasta `LyricsTuning.farthest`. 0 también mientras el usuario
        /// desplaza: todas nítidas.
        var distance = 0
        /// Si `distance` ha cambiado porque el usuario desplaza, y no porque la canción avance.
        var isManual = false
    }

    fileprivate(set) var look = Look()

    func set(_ look: Look) {
        if look != self.look { self.look = look }
    }
}

/// El recorrido de una fila al cambiar de línea.
///
/// No se anima el desplazamiento de la lista: en macOS, si llega otro antes de que acabe, SwiftUI pierde
/// el segundo y la letra se queda donde no toca (medido con `ScrollViewReader` y con `ScrollPosition`).
/// En su lugar la lista va de golpe a su sitio, y cada fila que se ve se dibuja donde estaba, corrida lo
/// mismo, y recorre esa distancia con el muelle. Los recorridos encadenados se suman.
///
/// Van por filas y no con la lista entera: las que no se ven no gastan, y las de debajo de la actual
/// pueden salir una detrás de otra.
@MainActor
@Observable
final class LyricsGlide {
    struct Travel: Equatable {
        /// Todo lo recorrido desde el principio.
        var distance: CGFloat = 0
        /// En qué puesto sale.
        var rank = 0
    }

    private(set) var travel = Travel()

    func move(by distance: CGFloat, rank: Int) {
        travel = Travel(distance: travel.distance + distance, rank: rank)
    }
}

/// El aspecto de una fila según lo lejos que está de la actual, y su recorrido al cambiar de línea. Los dos los anima el
/// servidor. Va aparte para no volver a evaluar la fila cuando solo se mueve.
struct RowMotion: ViewModifier {
    let glide: LyricsGlide
    var look = LyricLineState.Look()
    var blur: CGFloat = 0
    @LyricsEffectsReader private var effects

    func body(content: Content) -> some View {
        content
            .blur(radius: blur)
            // Un grupo dentro de otro: se funde el de dentro y se mueve el de fuera. Con uno solo, lo que se va se queda quieto
            // donde estaba mientras la fila se mueve, y se ve doble.
            .compositingGroup()
            .background { LyricsRowMotion(travel: glide.travel, look: look, isAnimated: effects.scroll != nil) }
            .compositingGroup()
    }
}
