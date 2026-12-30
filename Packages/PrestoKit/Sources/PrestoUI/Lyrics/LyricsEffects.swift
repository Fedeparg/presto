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
    /// Líneas que pueden estar a la vista por encima y por debajo de la actual. Las demás no se tocan.
    static let linesAbove = 7
    static let linesBelow = 16
    /// Lo que tarda en quitarse al desplazar a mano.
    static let sharpenDuration = 0.25

    // MARK: Brillo

    /// Radio del resplandor, en partes del tamaño de la letra.
    static let glowRadius: CGFloat = 0.22
    /// Fuerza junto al corte, y la que queda en lo ya cantado.
    static let glowAtCut = 0.75
    static let glowBehind = 0.25
    /// Cuánto tarda en pasar de una a otra, en partes del tamaño de la letra.
    static let glowTrail: CGFloat = 3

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

    init(reduceMotion: Bool, reduceTransparency: Bool, contrast: ColorSchemeContrast, colorScheme: ColorScheme) {
        isAnimated = !reduceMotion
        isBlurred = !reduceTransparency && contrast == .standard
        // En claro la letra es negra: un halo oscuro no brilla, ensucia.
        isGlowing = isBlurred && colorScheme == .dark
    }

    @MainActor var scroll: Animation? { isAnimated && !UIAutomation.disablesAnimations ? Self.spring : nil }

    static var spring: Animation { .spring(duration: LyricsTuning.scrollDuration, bounce: LyricsTuning.scrollBounce) }

    /// La de una línea que sale `rank` puestos detrás de la actual.
    @MainActor func cascade(_ rank: Int) -> Animation? {
        scroll?.delay(Double(min(rank, LyricsTuning.cascadeLimit)) * LyricsTuning.cascadeStep)
    }

    /// Radio del desenfoque a `distance` líneas de la actual.
    func blur(distance: Int, fontSize: CGFloat) -> CGFloat {
        isBlurred ? min(CGFloat(distance) * LyricsTuning.blurPerLine, LyricsTuning.blurLimit) * fontSize : 0
    }
}

/// Los efectos que tocan donde está la vista: `@LyricsEffectsReader private var effects`.
@propertyWrapper
struct LyricsEffectsReader: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    var wrappedValue: LyricsEffects {
        LyricsEffects(reduceMotion: reduceMotion, reduceTransparency: reduceTransparency, contrast: contrast, colorScheme: colorScheme)
    }
}

/// Cómo está una línea. La escribe `LyricsFollower` y solo la mira su fila: al avanzar se evalúan las
/// que están cerca de la actual, y no la letra entera.
@MainActor
@Observable
final class LyricLineState {
    struct Look: Equatable {
        var isHighlighted = false
        /// Líneas que la separan de la actual. 0 también en las que no están a la vista y mientras el
        /// usuario desplaza: nítidas.
        var distance = 0
        /// Si `distance` ha cambiado porque el usuario desplaza, y no porque la canción avance.
        var isManual = false
        var cascade = Cascade()
    }

    /// Lo que se ha movido la letra desde el principio y en qué puesto sale esta línea.
    struct Cascade: Equatable {
        var shift: CGFloat = 0
        var rank = 0
        var isAnimated = false
    }

    fileprivate(set) var look = Look()

    func set(_ look: Look) {
        if look != self.look { self.look = look }
    }
}

/// El recorrido de la lista al cambiar de línea.
///
/// No se anima el desplazamiento de la lista: en macOS, si llega otro antes de que acabe, SwiftUI pierde
/// el segundo y la letra se queda donde no toca (medido con `ScrollViewReader` y con `ScrollPosition`).
/// En su lugar la lista va de golpe a su sitio y el contenido se dibuja donde estaba, corrido lo mismo, y
/// recorre esa distancia con el muelle. Los recorridos encadenados se suman.
@MainActor
@Observable
final class LyricsGlide {
    /// Todo lo recorrido desde el principio.
    private(set) var distance: CGFloat = 0

    func move(by distance: CGFloat) { self.distance += distance }
}

/// Corre lo que se dibuja. No vale `offset`: dos seguidos con animaciones distintas no se animan (medido).
///
/// En marcha va de cuarto en cuarto de punto, medio píxel. Un muelle tarda más de dos segundos en
/// asentarse del todo; así, en cuanto lo que falta no se ve, SwiftUI deja de mover nada.
struct Shift: GeometryEffect {
    var y: CGFloat

    var animatableData: CGFloat {
        get { y }
        set { y = (newValue * 4).rounded() / 4 }
    }

    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: 0, y: y)) }
}

/// Retrasa una línea respecto a las de encima mientras la letra se desplaza.
///
/// Son dos desplazamientos opuestos hacia el mismo sitio, uno con el muelle de la lista y otro con ese
/// muelle y retraso: quietos se anulan, y en marcha dejan la línea un poco por debajo de donde le
/// tocaría. Los anima el sistema, y si llega otra línea antes de acabar, los encadena.
struct CascadeEffect: ViewModifier {
    let cascade: LyricLineState.Cascade
    let effects: LyricsEffects

    func body(content: Content) -> some View {
        content
            .modifier(Shift(y: cascade.shift).animation(cascade.isAnimated ? effects.scroll : nil))
            .modifier(Shift(y: -cascade.shift).animation(cascade.isAnimated ? effects.cascade(cascade.rank) : nil))
    }
}

/// Difumina una línea según lo lejos que está de la actual.
struct DistanceBlur: ViewModifier {
    let look: LyricLineState.Look
    let effects: LyricsEffects
    let fontSize: CGFloat

    func body(content: Content) -> some View {
        content.animation(animation) { $0.blur(radius: effects.blur(distance: look.distance, fontSize: fontSize)) }
    }

    private var animation: Animation? {
        guard effects.scroll != nil else { return nil }
        return look.isManual ? .smooth(duration: LyricsTuning.sharpenDuration) : effects.scroll
    }
}
