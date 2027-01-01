import AppKit
import SwiftUI

/// Lo que se mueve en una fila de la letra, llevado por el servidor de ventanas.
///
/// Con SwiftUI, cada cambio de línea eran 1,5 s de un envío por fotograma, y el hilo principal los espera uno a uno: con el
/// servidor ocupado, la app se paraba a cada línea. Así es un envío por cambio y el resto lo pone el servidor.
///
/// Es una vista vacía que va detrás de la fila, dentro de un grupo propio (`compositingGroup`), y anima las capas de ese grupo.
/// Si no la encuentra, la fila cambia de golpe, que es lo que pasa con «Reducir movimiento».
struct LyricsRowMotion: NSViewRepresentable {
    /// De dónde viene: ver `LyricsGlide`.
    let travel: LyricsGlide.Travel
    /// Si ha cambiado, se funde con como estaba.
    let look: LyricLineState.Look
    let isAnimated: Bool

    func makeNSView(context: Context) -> RowMotionView { RowMotionView() }

    func updateNSView(_ view: RowMotionView, context: Context) { view.show(travel, look, isAnimated: isAnimated) }
}

final class RowMotionView: NSView {
    private var shown: (travel: LyricsGlide.Travel, look: LyricLineState.Look)?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ travel: LyricsGlide.Travel, _ look: LyricLineState.Look, isAnimated: Bool) {
        let old = shown
        shown = (travel, look)
        guard isAnimated, let old, old.travel != travel || old.look != look, let group else { return }
        glide(group, by: travel.distance - old.travel.distance, rank: travel.rank)
        if old.look != look {
            for layer in group.sublayers ?? [] where layer !== superview?.layer { fade(layer, duration: look.isManual ? LyricsTuning.sharpenDuration : LyricsTuning.scrollDuration) }
        }
    }

    /// La capa de la fila: la de la última vista de encima que mide lo que ella. La primera es la envoltura que pone SwiftUI;
    /// si no hay más, no hay grupo.
    var group: CALayer? {
        guard let wrapper = superview, bounds.height > 0 else { return nil }
        var group: NSView?, next = wrapper.superview
        while let view = next, abs(view.bounds.height - bounds.height) < 1 { (group, next) = (view, view.superview) }
        return group?.layer
    }

    /// Ya está en su sitio: se dibuja donde estaba y recorre la distancia con el muelle. Se suman, así que los recorridos
    /// encadenados no se pisan.
    private func glide(_ layer: CALayer, by distance: CGFloat, rank: Int) {
        guard distance != 0 else { return }
        let spring = Self.spring(rank: rank)
        spring.fromValue = layer.superlayer?.contentsAreFlipped() == true ? distance : -distance
        spring.beginTime += layer.convertTime(CACurrentMediaTime(), from: nil)
        layer.add(spring, forKey: nil)
    }

    /// El muelle de una fila que sale `rank` puestos detrás de la actual. `beginTime` es solo lo que espera.
    static func spring(rank: Int) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: "transform.translation.y")
        // El mismo muelle que `Animation.spring(duration:bounce:)`.
        let pace = 2 * Double.pi / LyricsTuning.scrollDuration
        spring.mass = 1
        spring.stiffness = pace * pace
        spring.damping = 2 * pace * (1 - LyricsTuning.scrollBounce)
        spring.duration = spring.settlingDuration
        spring.isAdditive = true
        spring.toValue = 0
        spring.beginTime = Double(min(rank, LyricsTuning.cascadeLimit)) * LyricsTuning.cascadeStep
        spring.fillMode = .backwards
        return spring
    }

    private func fade(_ layer: CALayer, duration: TimeInterval) {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "presto.línea")
    }
}
