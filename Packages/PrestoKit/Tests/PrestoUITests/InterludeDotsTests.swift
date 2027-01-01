import AppKit
import QuartzCore
import Testing

@testable import PrestoUI

private let epoch = Date(timeIntervalSinceReferenceDate: 0)

@MainActor
@Suite("Los tres puntos de una pausa")
struct InterludeDotsTests {
    private let look = InterludeDotsView.Look(size: 8, isDark: true, dimmed: 0.3, isScaled: true)

    private func clock(_ position: TimeInterval, running: Bool = true) -> PlaybackClock {
        PlaybackClock(position: position, date: epoch, duration: 200, isRunning: running)
    }

    private func view(_ gap: Range<Int>, at position: TimeInterval, running: Bool = true, look: InterludeDotsView.Look? = nil) -> InterludeDotsView {
        let view = InterludeDotsView()
        view.show(InterludeTimeline(gap), look: look ?? self.look, clock: clock(position, running: running), now: { epoch })
        return view
    }

    /// Lo que enseña una capa en un segundo de la canción: lo que dice su animación, sin curvas.
    private func opacity(_ dot: CALayer, at second: TimeInterval) throws -> Double {
        let animation = try #require(dot.animation(forKey: "opacity") as? CAKeyframeAnimation)
        let values = try #require(animation.values as? [Double])
        let part = min(1, max(0, (second + InterludeDotsView.origin - animation.beginTime) / animation.duration))
        return values[0] + (values[1] - values[0]) * part
    }

    @Test("Cada punto se enciende en un tercio, uno detrás de otro, hasta que empieza el final")
    func thirds() {
        for gap in [0..<9000, 15_000..<30_000, 60_000..<67_000] {
            let timeline = InterludeTimeline(gap), parts = (0..<3).map(timeline.lighting)
            #expect(parts[0].lowerBound == timeline.gap.lowerBound)
            #expect(abs(parts[2].upperBound - timeline.exit) < 1e-9)
            for index in 1..<3 { #expect(abs(parts[index].lowerBound - parts[index - 1].upperBound) < 1e-9) }
            let lengths = parts.map { $0.upperBound - $0.lowerBound }
            #expect(lengths.allSatisfy { abs($0 - lengths[0]) < 1e-9 })
        }
    }

    @Test("El final acaba justo cuando entra el verso, y en una pausa corta es más corto")
    func exit() {
        let long = InterludeTimeline(10_000..<30_000)
        #expect(long.exit == 30 - InterludeTimeline.exitLength)
        #expect(long.exit < long.peak && long.peak < 30)
        let short = InterludeTimeline(10_000..<11_200)
        #expect(abs(short.exit - 10.9) < 1e-9)
        #expect(short.lighting(0).upperBound < short.lighting(2).lowerBound + 1e-9)
    }

    @Test("Antes de la pausa están apagados, durante ella se mueven y después ya no están")
    func phases() {
        let gap = 10_000..<20_000
        let before = view(gap, at: 9)
        #expect(before.group.opacity == 1 && before.group.animationKeys() == nil && before.dots.allSatisfy { $0.animationKeys() == nil && $0.opacity == 0.3 })
        let during = view(gap, at: 10)
        #expect(Set(during.group.animationKeys() ?? []) == ["opacity", "transform.scale"])
        #expect(during.dots.allSatisfy { $0.animationKeys() == ["opacity"] })
        let after = view(gap, at: 20)
        #expect(after.group.opacity == 0 && after.group.animationKeys() == nil)
    }

    @Test("Al entrar a mitad van por donde toca, y en una introducción también")
    func middle() throws {
        // Hasta 19,25: cada tercio dura 3,0833.
        let dots = view(10_000..<20_000, at: 14.625).dots
        #expect(try opacity(dots[0], at: 14.625) == 1)
        #expect(abs(try opacity(dots[1], at: 14.625) - 0.65) < 1e-6)
        #expect(try opacity(dots[2], at: 14.625) == 0.3)
        // Para Core Animation, empezar en el 0 es empezar ahora.
        #expect(view(0..<9000, at: 4).dots[0].animation(forKey: "opacity")?.beginTime == InterludeDotsView.origin)
    }

    @Test("En pausa se quedan quietos donde estaban, y al mover la barra van al sitio nuevo")
    func clocks() {
        let gap = 10_000..<20_000, view = view(gap, at: 12)
        let playing = view.dots[0].animation(forKey: "opacity")
        #expect(view.group.speed == 1 && view.group.timeOffset == InterludeDotsView.origin + 12)
        view.show(InterludeTimeline(gap), look: look, clock: clock(13, running: false), now: { epoch.addingTimeInterval(50) })
        #expect(view.group.speed == 0 && view.group.timeOffset == InterludeDotsView.origin + 13)
        #expect(playing != nil && view.dots[0].animation(forKey: "opacity")?.beginTime == playing?.beginTime)
        view.show(InterludeTimeline(gap), look: look, clock: clock(17), now: { epoch.addingTimeInterval(1) })
        #expect(view.group.speed == 1 && view.group.timeOffset == InterludeDotsView.origin + 18)
        // Al acabar siguen las animaciones, que es lo que los tiene escondidos.
        view.show(InterludeTimeline(gap), look: look, clock: clock(21), now: { epoch })
        #expect(view.group.opacity == 0 && view.group.animation(forKey: "opacity") != nil)
        view.show(InterludeTimeline(gap), look: look, clock: clock(15), now: { epoch })
        #expect(view.dots.allSatisfy { $0.animationKeys() == ["opacity"] } && view.group.timeOffset == InterludeDotsView.origin + 15)
        // Volver atrás, a antes de la pausa, después de que se hayan ido.
        view.show(InterludeTimeline(gap), look: look, clock: clock(25), now: { epoch })
        #expect(view.group.opacity == 0)
        view.show(InterludeTimeline(gap), look: look, clock: clock(5), now: { epoch })
        #expect(view.group.opacity == 1)
    }

    @Test("Si la lista la quita y la vuelve a poner, sigue con sus animaciones")
    func rehosted() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = view(10_000..<20_000, at: 12)
        // Es lo que hace el sistema con las de una capa que sale de la ventana.
        for layer in [view.group] + view.dots { layer.removeAllAnimations() }
        window.contentView?.addSubview(view)
        #expect(Set(view.group.animationKeys() ?? []) == ["opacity", "transform.scale"])
        #expect(view.dots.allSatisfy { $0.animationKeys() == ["opacity"] })
        #expect(view.group.timeOffset == InterludeDotsView.origin + 12)
    }

    @Test("En el panel laten mientras esperan, y llegan al final con su tamaño")
    func breath() throws {
        var breathing = look
        breathing.breath = 1.3
        for gap in [0..<9000, 15_000..<45_000, 60_000..<61_000] {
            let timeline = InterludeTimeline(gap), view = view(gap, at: timeline.gap.lowerBound, look: breathing)
            let beat = try #require(view.group.animation(forKey: "latido") as? CAKeyframeAnimation), values = try #require(beat.values as? [Double])
            #expect(values.first == 1 && values.last == 1 && values.max() == 1.3)
            #expect(beat.duration / Double(timeline.breaths) < InterludeTimeline.breathLength * 1.5)
            let end = try #require(view.group.animation(forKey: "transform.scale"))
            #expect(abs(end.beginTime - beat.beginTime - beat.duration) < 1e-9)
            #expect(end.fillMode == .forwards, "antes de empezar no tapa el latido")
        }
        breathing.isScaled = false
        #expect(view(0..<9000, at: 1, look: breathing).group.animationKeys() == ["opacity"])
    }

    @Test("Con «Reducir movimiento» solo se funden")
    func reducedMotion() {
        var still = look
        still.isScaled = false
        let view = view(10_000..<20_000, at: 12, look: still)
        #expect(view.group.animationKeys() == ["opacity"])
        #expect(view.dots.allSatisfy { $0.animationKeys() == ["opacity"] })
    }
}
