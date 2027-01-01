import SwiftUI

/// Los dos tamaños del minirreproductor de Música: con la ilustración grande o sin ella.
enum MiniPlayerLayout: CaseIterable {
    case artwork, compact

    init(hidesArtwork: Bool) { self = hidesArtwork ? .compact : .artwork }
}

/// Lo que se despliega debajo. Uno a la vez, como en la ventana principal.
enum MiniPlayerPanel: String, CaseIterable, Sendable {
    case queue, lyrics

    var title: L10n { self == .queue ? .queue : .lyrics }
}

enum MiniPlayerControl: Hashable, CaseIterable {
    case mainWindow, lyrics, queue, output, volume, favorite, more, progress, shuffle, previous, playPause, next, repeatMode
}

/// Lo que se guarda entre sesiones.
enum MiniPlayerSettings {
    /// Por encima de las demás ventanas. Apagado de fábrica, como en Música.
    static let staysOnTopKey = "miniPlayer.staysOnTop"
    static let hidesArtworkKey = "miniPlayer.hidesArtwork"
}

/// Qué controles hay en cada tamaño, sin contar con si se pueden usar en ese momento.
struct MiniPlayerContents: Equatable {
    var layout: MiniPlayerLayout
    var hasContent: Bool
    var isLive = false
    /// Una emisora, también las de canciones: ni aleatorio ni repetir.
    var isStation = false
    var hasVolume = true
    /// Hay quien elija por dónde suena (AirPlay). Sin él no se enseña un botón que no haría nada.
    var hasOutput = false

    init(layout: MiniPlayerLayout, hasContent: Bool, isLive: Bool = false, isStation: Bool = false, hasVolume: Bool = true, hasOutput: Bool = false) {
        self.layout = layout
        self.hasContent = hasContent
        self.isLive = isLive
        self.isStation = isStation || isLive
        self.hasVolume = hasVolume
        self.hasOutput = hasOutput
    }

    @MainActor
    init(layout: MiniPlayerLayout, player: PlayerBarModel) {
        self.init(layout: layout, hasContent: player.summary.hasContent, isLive: player.summary.isLive, isStation: player.summary.isStation, hasVolume: player.canChangeVolume, hasOutput: player.actions.showOutput != nil)
    }

    /// En el tamaño pequeño, lo que no cabe está en el botón Más.
    var controls: Set<MiniPlayerControl> {
        var controls: Set<MiniPlayerControl> = [.mainWindow, .previous, .playPause, .next, .more]
        if hasContent, !isLive { controls.insert(.progress) }
        if layout == .artwork {
            controls.formUnion([.lyrics, .queue])
            if hasVolume { controls.insert(.volume) }
            if hasOutput { controls.insert(.output) }
            // Una emisora en directo no se marca.
            if hasContent, !isLive { controls.insert(.favorite) }
            if !isStation { controls.formUnion([.shuffle, .repeatMode]) }
        }
        return controls
    }

    /// Los de la cápsula de arriba, en el orden de Música, y delante el de volver. Con AirPlay, al desplegar el volumen no
    /// caben todos junto a los botones de la ventana: volver, que sigue en el menú Más, deja el sitio.
    func corner(isVolumeExpanded: Bool) -> [MiniPlayerControl] {
        let all: [MiniPlayerControl] = [.mainWindow, .lyrics, .queue, .output, .volume]
        return all.filter { controls.contains($0) && !($0 == .mainWindow && hasOutput && isVolumeExpanded) }
    }

    /// Los que van dentro del menú Más, que siempre lleva además los ajustes de la ventana.
    var menuControls: Set<MiniPlayerControl> {
        guard layout == .compact else { return [] }
        var controls: Set<MiniPlayerControl> = [.lyrics, .queue, .shuffle, .repeatMode]
        if hasVolume { controls.insert(.volume) }
        if hasOutput { controls.insert(.output) }
        if hasContent, !isLive { controls.insert(.favorite) }
        return controls
    }
}

/// Cuándo se ven los controles encima de la ilustración.
struct MiniPlayerReveal: Equatable {
    var isHovering = false
    /// El foco del teclado está en uno de ellos, o se está yendo de uno a otro.
    var hasFocus = false
    /// VoiceOver o Control por botón: no hay ratón que ponga encima.
    var usesAssistiveControl = false
    /// Sin canción no hay ilustración que tapar, y la ventana vacía no diría nada.
    var hasContent = true

    var showsControls: Bool { isHovering || hasFocus || usesAssistiveControl || !hasContent }

    /// Lo que escribe el tabulador con las mayúsculas.
    static let backTab = KeyEquivalent("\u{19}")

    static func isTab(_ event: NSEvent?) -> Bool { event?.type == .keyDown && event?.keyCode == 48 }
}

/// Medidas de la ventana. Crecen con el texto, pero la mitad: los controles se recolocan.
struct MiniPlayerMetrics: Equatable {
    let textScale: CGFloat

    var growth: CGFloat { 1 + (textScale - 1) / 2 }
    /// Lo de encima de la ilustración, en la misma proporción a cualquier tamaño.
    func grown(_ base: CGFloat) -> CGFloat { (base * growth).rounded() }
    private func inTens(_ base: CGFloat) -> CGFloat { (base * growth / 10).rounded() * 10 }

    /// La ilustración grande ocupa todo el ancho. 320, como en Música.
    var width: CGFloat { inTens(320) }
    var thumbnailSide: CGFloat { inTens(60) }
    /// La fila de controles no cabe junto al título con el texto grande.
    var stacksControls: Bool { textScale > 1.3 }

    var panelMinHeight: CGFloat { inTens(260) }
    var panelIdealHeight: CGFloat { inTens(320) }
    static let panelMaxHeight: CGFloat = 900
}
