import AppKit
import AVFoundation
import SwiftUI
import Testing
@testable import PrestoUI

/// Que los ajustes del sistema lleguen de verdad a la decisión: se monta la vista en una ventana que
/// nunca se enseña y se mira si llega a preguntar por el vídeo, que es lo primero que hace.
@MainActor
@Suite("Ajustes del sistema en una carátula montada", .serialized)
struct AnimatedArtworkWiringTests {
    private final class Source: PageSource {
        var asked = 0
        var sources: [MotionSource] = []
        var video: URL?
        func cachedState(for route: Route) -> PageState? { nil }
        var page: PageContent?
        func states(for route: Route) -> AsyncStream<PageState> {
            AsyncStream { [page] in
                if let page { $0.yield(PageState(content: page)) }
                $0.finish()
            }
        }
        func prefetch(_ route: Route) {}
        func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
        func play(_ track: TrackRow, in route: Route) {}
        func motionVideo(for source: MotionSource) async -> URL? {
            asked += 1
            sources.append(source)
            return video
        }
    }

    /// Cuántas veces pregunta por el vídeo con ese entorno.
    private func asked(settings: MotionSettings? = nil, video: URL? = nil, isActive: Bool = true, isWindowVisible: Bool = true, after change: (() async -> Void)? = nil, environment: @escaping (inout EnvironmentValues) -> Void = { _ in }) async -> Int {
        let source = Source()
        source.video = video
        let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false)
        root.isWindowVisible = isWindowVisible
        let content = ScrollView {
            Color.gray.frame(width: 200, height: 200)
                .animatedArtwork(MotionSource(kind: .album, id: "1"), size: CGSize(width: 200, height: 200), settings: settings ?? MotionSettings(environment: [:], readLowPower: { false }))
        }
        .environment(root)
        .transformEnvironment(\.self) { values in
            // Lo que tenga puesto el Mac en el que se prueba no debe contar.
            values.motionAccessibilityOverride = MotionAccessibility()
            values.appearsActive = isActive
            environment(&values)
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content)
        window.layoutIfNeeded()
        for _ in 0..<60 where source.asked == 0 { try? await Task.sleep(for: .milliseconds(10)) }
        if let change {
            source.asked = 0
            await change()
            for _ in 0..<60 where source.asked == 0 { try? await Task.sleep(for: .milliseconds(10)) }
        }
        window.contentView = nil
        return source.asked
    }

    @Test("Sin impedimentos, la pide")
    func plays() async { #expect(await asked() == 1) }

    @Test("«Reducir movimiento», del entorno de SwiftUI a la decisión")
    func reduceMotion() async {
        #expect(await asked(environment: {
            $0.motionAccessibilityOverride = nil
            $0._accessibilityReduceMotion = true
        }) == 0)
    }

    @Test("Los otros dos ajustes de accesibilidad")
    func otherAccessibilitySettings() async {
        #expect(await asked(environment: { $0.motionAccessibilityOverride?.autoplaysAnimatedImages = false }) == 0)
        #expect(await asked(environment: { $0.motionAccessibilityOverride?.dimsFlashingLights = true }) == 0)
    }

    /// SwiftUI no deja cambiar dos de ellos: se comprueba que se mira el que toca y que lo que diga
    /// llega a su sitio, poniendo en su lugar uno que sí se puede cambiar.
    @Test("Se leen los valores del sistema")
    func systemValues() {
        let keys = MotionAccessibility.Keys()
        #expect(keys.reducesMotion == \.accessibilityReduceMotion)
        #expect(keys.autoplaysAnimatedImages == \.accessibilityPlayAnimatedImages)
        #expect(keys.dimsFlashingLights == \.accessibilityDimFlashingLights)
        var values = EnvironmentValues()
        for isOn in [true, false] {
            values._accessibilityReduceMotion = isOn
            let still = MotionAccessibility.Keys(reducesMotion: \.isEnabled, autoplaysAnimatedImages: \.isEnabled, dimsFlashingLights: \.isEnabled)
            var one = still
            one.autoplaysAnimatedImages = \.accessibilityReduceMotion
            #expect(MotionAccessibility(values, keys: one).autoplaysAnimatedImages == isOn)
            one = still
            one.dimsFlashingLights = \.accessibilityReduceMotion
            #expect(MotionAccessibility(values, keys: one).dimsFlashingLights == isOn)
        }
        for isOn in [true, false] {
            values._accessibilityReduceMotion = isOn
            #expect(values.motionAccessibility.reducesMotion == isOn)
        }
    }

    @Test("Con otra app delante no la pide, y con la app activa sí")
    func appInactive() async { #expect(await asked(isActive: false) == 0) }

    @Test("Con la ventana tapada no la pide")
    func windowHidden() async { #expect(await asked(isWindowVisible: false) == 0) }

    @Test("El bajo consumo, con el aviso del sistema, para una carátula que ya está puesta")
    func lowPower() async {
        let center = NotificationCenter()
        let settings = MotionSettings(environment: [:], notifications: center, readLowPower: { true })
        #expect(await asked(settings: settings) == 0)
        #expect(await asked(settings: settings, after: {
            settings.readLowPower = { false }
            center.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        }) == 1)
    }

    @Test("El interruptor y la falta de memoria")
    func switchAndMemory() async {
        #expect(await asked(settings: MotionSettings(environment: ["PRESTO_ANIMATED_ARTWORK": "0"], readLowPower: { false })) == 0)
        let short = MotionSettings(environment: [:], readLowPower: { false })
        short.relieveMemory()
        #expect(await asked(settings: short) == 0)
    }

    @Test("Cuando le toca el sitio que esperaba, lo vuelve a intentar")
    func gotPlace() async {
        let settings = MotionSettings(environment: [:], readLowPower: { false })
        let others = (0..<MotionSettings.maximumVideos).map { _ in MotionPlayer() }
        #expect(others.allSatisfy { settings.claim($0) })
        #expect(await asked(settings: settings, video: URL(filePath: "/nada.mp4"), after: { settings.leave(others[0]) }) == 1)
    }

    /// Qué vídeos piden unas tarjetas.
    private func asked(by cards: some View) async -> [MotionSource] {
        let source = Source()
        let content = ScrollView { cards }
            .environment(RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false))
            .transformEnvironment(\.self) { values in
                values.motionAccessibilityOverride = MotionAccessibility()
                values.appearsActive = true
            }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content)
        window.layoutIfNeeded()
        for _ in 0..<60 where source.sources.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        window.contentView = nil
        return source.sources
    }

    @Test("Una mezcla se mueve en una fila normal, en una grande y con imagen vertical; lo demás ni pregunta")
    func cards() async {
        let mix = MotionSource(kind: .playlist, id: "pl.pm-1")
        let square = ArtworkSpec(urlTemplate: "https://example.invalid/{w}x{h}.{f}", width: 600, height: 600)
        let tall = ArtworkSpec(urlTemplate: "https://example.invalid/{w}x{h}.{f}", width: 600, height: 800)
        let size = CGSize(width: 200, height: 270)
        #expect(await asked(by: MediaCardView(card: MediaCard(id: "1", title: "Mezcla", artwork: square, motion: mix), side: 160)) == [mix])
        #expect(await asked(by: LargeCardView(card: MediaCard(id: "1", title: "Mezcla", artwork: square, motion: mix), size: size)) == [mix])
        #expect(await asked(by: LargeCardView(card: MediaCard(id: "1", title: "Mezcla", artwork: tall, motion: mix), size: size)) == [MotionSource(kind: .playlist, id: "pl.pm-1", isTall: true)])
        #expect(await asked(by: MediaCardView(card: MediaCard(id: "1", title: "Disco", artwork: square), side: 160)).isEmpty)
    }

    @Test("Si llega otro reproductor antes de repintar, la capa pasa a enseñar el nuevo")
    func layerFollowsThePlayer() {
        func layers(in view: NSView) -> [AVPlayerLayer] { ((view.layer as? AVPlayerLayer).map { [$0] } ?? []) + view.subviews.flatMap(layers) }
        let first = AVPlayer(), second = AVPlayer()
        let host = NSHostingView(rootView: PlayerLayer(player: first) {})
        host.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        host.layoutSubtreeIfNeeded()
        let layer = layers(in: host).first
        #expect(layer != nil && layer?.player === first)
        host.rootView = PlayerLayer(player: second) {}
        host.layoutSubtreeIfNeeded()
        #expect(layers(in: host).first === layer && layer?.player === second)
    }

    /// Una ventana que dice que se ve, o que no, sin enseñarla.
    private final class FakeWindow: NSWindow {
        var isCovered = false { didSet { NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self) } }
        override var occlusionState: NSWindow.OcclusionState { isCovered ? [] : .visible }
    }

    /// La cadena entera, con la ventana de verdad de la app: aviso del sistema, `RootView`, página, vídeo.
    @Test("Cuando el sistema avisa de que la ventana está tapada, el vídeo se para, y al destaparla sigue")
    func occlusionStopsTheVideo() async throws {
        let file = try await MotionPlayerTests.movie(seconds: 4)
        defer { try? FileManager.default.removeItem(at: file) }
        let settings = MotionSettings.shared, readLowPower = settings.readLowPower
        settings.treatsAppAsActive = true
        settings.readLowPower = { false }
        NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        defer {
            settings.treatsAppAsActive = false
            settings.readLowPower = readLowPower
            NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        }
        let source = Source()
        source.video = file
        source.page = .detail(DetailHeader(title: "Disco", motion: MotionSource(kind: .album, id: "1")), tracks: [], more: [])
        let window = FakeWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: RootView(source: source, initialRoute: .album(id: "1", library: false)).environment(\.motionAccessibilityOverride, MotionAccessibility()))
        defer { window.contentView = nil }
        window.layoutIfNeeded()
        func wait(_ condition: () -> Bool) async { for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) } }
        await wait { settings.videos.first?.rate == 1 }
        #expect(settings.videos.map(\.rate) == [1])
        window.isCovered = true
        await wait { settings.videos.first?.rate == 0 }
        #expect(settings.videos.map(\.rate) == [0])
        window.isCovered = false
        await wait { settings.videos.first?.rate == 1 }
        #expect(settings.videos.map(\.rate) == [1])
    }
}
