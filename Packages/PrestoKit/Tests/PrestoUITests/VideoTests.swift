import PreferencesTestSupport
import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
@Suite("Ventana de vídeo", .serialized)
struct VideoTests {
    private final class Orders { var all: [String] = [] }
    private let orders = Orders()

    private func model(duration: Double? = 200, phase: VideoPhase = .playing, position: Double = 50) -> VideoPlayerModel {
        let model = VideoPlayerModel()
        let orders = orders
        model.actions.play = { orders.all.append("play") }
        model.actions.pause = { orders.all.append("pause") }
        model.actions.seek = { orders.all.append("seek \(Int($0.rounded()))") }
        model.actions.setVolume = { orders.all.append("volume \($0)") }
        model.present(VideoItem(id: "1", title: "Vídeo"), volume: 0.5)
        model.update(phase: phase, position: position, duration: duration)
        return model
    }

    @Test("Pausar cambia el botón en el acto y congela la posición")
    func pauses() {
        let model = model()
        model.togglePlayPause()
        #expect(model.phase == .paused)
        #expect(!model.clock.isRunning && abs(model.position - 50) < 0.5)
        model.togglePlayPause()
        #expect(model.phase == .playing)
        #expect(orders.all == ["pause", "play"])
    }

    @Test("Al acabar, reproducir empieza desde el principio")
    func replays() {
        let model = model(phase: .ended, position: 200)
        model.togglePlayPause()
        #expect(orders.all == ["seek 0", "play"])
        #expect(model.position < 0.5)
    }

    @Test("Los saltos no se salen del vídeo", arguments: [(5.0, -10.0, 0), (195, 10, 200), (50, 10, 60)])
    func skips(from: Double, by: Double, to: Int) {
        let model = model(phase: .paused, position: from)
        model.skip(by)
        #expect(orders.all == ["seek \(to)"])
    }

    @Test("Sin duración o con un fallo no se puede saltar ni pausar")
    func disabled() {
        let loading = model(duration: nil, phase: .loading, position: 0)
        loading.skip(10)
        #expect(!loading.canSeek && loading.canControl)
        let failed = model(phase: .failed(message: "No"))
        failed.togglePlayPause()
        failed.skip(10)
        #expect(!failed.canControl && !failed.canSeek)
        #expect(orders.all.isEmpty)
    }

    @Test("Los avisos seguidos no mueven el reloj si ya iba bien")
    func clockStaysPut() {
        let model = model()
        let before = model.clock
        model.update(phase: .playing, position: 51.2, duration: 200, at: before.date.addingTimeInterval(1))
        #expect(model.clock == before)
        model.update(phase: .playing, position: 90, duration: 200, at: before.date.addingTimeInterval(2))
        #expect(model.clock.position == 90)
    }

    @Test("El volumen se queda entre cero y uno")
    func volume() {
        let model = model()
        model.setVolume(3)
        model.changeVolume(steps: 1)
        #expect(model.volume == 1)
        #expect(orders.all == ["volume 1.0"])
    }

    @Test("«Abrir en Música» abre la dirección que da la app, si la hay")
    func opensInMusic() {
        let model = model()
        var opened: [URL] = []
        let open = OpenURLAction { opened.append($0); return .handled }
        model.openInMusic(with: open)
        #expect(opened.isEmpty)
        model.actions.openInMusic = { URL(string: "music://music.apple.com/es/music-video/1") }
        model.openInMusic(with: open)
        #expect(opened.map(\.absoluteString) == ["music://music.apple.com/es/music-video/1"])
    }

    @Test("Cada vídeo pedido abre la ventana, aunque sea el mismo")
    func presents() {
        let model = model()
        let first = model.presentation
        model.present(VideoItem(id: "1", title: "Vídeo"), volume: 1)
        #expect(model.presentation == first + 1 && model.phase == .loading)
        model.dismiss()
        #expect(model.item == nil && model.surface == nil)
    }

    /// La ventana de vídeo montada fuera de la pantalla, con sus propias preferencias.
    private func mounted(_ model: VideoPlayerModel, _ defaults: UserDefaults) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 960, height: 540), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: VideoWindow(video: model).defaultAppStorage(defaults))
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    private func wait(_ what: Comment, in window: NSWindow, until condition: () -> Bool) async {
        let isMet = await eventually {
            window.contentView?.layoutSubtreeIfNeeded()
            return condition()
        }
        #expect(isMet, what)
    }

    /// En dos ventanas y no cambiándolo en una: VoiceOver anuncia el cambio, y lo oirían las pruebas que escuchan.
    /// Con la ventana abierta lo mira el autotest.
    @Test("Los controles siguen el tamaño de texto de la app")
    func textSize() async {
        /// El botón más pequeño y el más grande.
        func buttons(at percent: Int) async -> (small: CGFloat, large: CGFloat) {
            let defaults = UserDefaults.temporary()
            defaults.set(percent, forKey: TextSize.key)
            let window = mounted(model(), defaults)
            defer { window.contentView = nil }
            func heights() -> [CGFloat] {
                func all(_ view: NSView) -> [CGFloat] { (view is NSButton ? [view.frame.height] : []) + view.subviews.flatMap(all) }
                return all(window.contentView!)
            }
            await wait("están los botones", in: window) { (heights().min() ?? 0) > 0 }
            return (heights().min() ?? 0, heights().max() ?? 0)
        }
        let normal = await buttons(at: 100), double = await buttons(at: 200)
        #expect(double.small > normal.small * 1.6 && double.large > normal.large * 1.6, "\(normal), \(double)")
    }

    /// Una ventana que no se ha enseñado nunca es una que no se ve.
    @Test("La línea de tiempo solo avanza si la ventana se ve")
    func hiddenTimeline() async {
        let model = model()
        #expect(model.isWindowVisible)
        let window = mounted(model, .temporary())
        defer { window.contentView = nil }
        await wait("la ventana dice que no se ve", in: window) { !model.isWindowVisible }
        // Enterarse de que ya no se ve es también un repintado, y con el Mac cargado llega tarde: se deja pasar.
        for _ in 0..<20 {
            BodyCount.reset()
            try? await Task.sleep(for: .milliseconds(400))
            if BodyCount.counts["VideoTimeline"] == nil { break }
        }
        BodyCount.reset()
        try? await Task.sleep(for: .milliseconds(1300))
        let hidden = BodyCount.counts["VideoTimeline"] ?? 0
        #expect(hidden == 0, "tapada no se repinta")
        model.isWindowVisible = true
        // Cada segundo no se puede pedir aquí: SwiftUI deja de contar en una ventana que nunca se ha enseñado. El
        // calendario lo miran las pruebas de `PlaybackSchedule`.
        await wait("a la vista, vuelve a pintarse", in: window) { BodyCount.counts["VideoTimeline"] ?? 0 >= 1 }
    }

    @Test("«Mantener siempre delante» vale en el acto, con la ventana ya abierta")
    func staysOnTop() async throws {
        // De verdad y no en memoria: SwiftUI tiene que enterarse de los cambios.
        let name = ScratchPreferences.name(), defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let window = mounted(model(), defaults)
        defer { window.contentView = nil }
        await wait("normal", in: window) { window.level == .normal }
        defaults.set(true, forKey: VideoScene.staysOnTopKey)
        await wait("encima", in: window) { window.level == .floating }
        defaults.set(false, forKey: VideoScene.staysOnTopKey)
        await wait("y vuelve", in: window) { window.level == .normal }
    }

    @Test("Los controles solo se esconden viendo el vídeo, y nunca con VoiceOver")
    func controls() {
        #expect(VideoControlsPolicy.canHide(phase: .playing, isAssisted: false, isUsingControls: false))
        #expect(!VideoControlsPolicy.canHide(phase: .playing, isAssisted: true, isUsingControls: false))
        #expect(!VideoControlsPolicy.canHide(phase: .playing, isAssisted: false, isUsingControls: true))
        #expect(!VideoControlsPolicy.canHide(phase: .paused, isAssisted: false, isUsingControls: false))
    }
}
