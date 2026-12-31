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
    case volume, lyrics, queue, more, progress, shuffle, previous, playPause, next, repeatMode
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
    var hasVolume = true

    init(layout: MiniPlayerLayout, hasContent: Bool, isLive: Bool = false, hasVolume: Bool = true) {
        self.layout = layout
        self.hasContent = hasContent
        self.isLive = isLive
        self.hasVolume = hasVolume
    }

    @MainActor
    init(layout: MiniPlayerLayout, player: PlayerBarModel) {
        self.init(layout: layout, hasContent: player.summary.hasContent, isLive: player.summary.isLive, hasVolume: player.canChangeVolume)
    }

    /// En el tamaño pequeño, lo que no cabe está en el botón Más.
    var controls: Set<MiniPlayerControl> {
        var controls: Set<MiniPlayerControl> = [.previous, .playPause, .next, .more]
        if hasContent, !isLive { controls.insert(.progress) }
        if layout == .artwork {
            controls.formUnion([.lyrics, .queue])
            if hasVolume { controls.insert(.volume) }
            if !isLive { controls.formUnion([.shuffle, .repeatMode]) }
        }
        return controls
    }

    /// Los que van dentro del menú Más, que siempre lleva además los ajustes de la ventana.
    var menuControls: Set<MiniPlayerControl> {
        guard layout == .compact else { return [] }
        var controls: Set<MiniPlayerControl> = [.lyrics, .queue, .shuffle, .repeatMode]
        if hasVolume { controls.insert(.volume) }
        return controls
    }
}

/// Cuándo se ven los controles encima de la ilustración.
struct MiniPlayerReveal: Equatable {
    var isHovering = false
    /// El foco del teclado está en uno de ellos, o en la ilustración, que es por donde se llega.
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

    private func grown(_ base: CGFloat) -> CGFloat { (base * (1 + (textScale - 1) / 2) / 10).rounded() * 10 }

    /// La ilustración grande ocupa todo el ancho.
    var width: CGFloat { grown(300) }
    var thumbnailSide: CGFloat { grown(60) }
    /// La fila de controles no cabe junto al título con el texto grande.
    var stacksControls: Bool { textScale > 1.3 }

    var panelMinHeight: CGFloat { grown(260) }
    var panelIdealHeight: CGFloat { grown(320) }
    static let panelMaxHeight: CGFloat = 900
}
