import AppKit
import AVFoundation
import PreferencesTestSupport
import SwiftUI
import Testing
@testable import PrestoUI

/// Que los ajustes del sistema lleguen de verdad a la decisión: se monta la vista en una ventana que
/// nunca se enseña y se mira si llega a preguntar por el vídeo, que es lo primero que hace.
@MainActor
@Suite("Ajustes del sistema en una carátula montada", .alone)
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
    private func asked(settings: MotionSettings? = nil, video: URL? = nil, root given: RootModel? = nil, isActive: Bool = true, isWindowVisible: Bool = true, after change: (() async -> Void)? = nil, environment: @escaping (inout EnvironmentValues) -> Void = { _ in }) async -> Int {
        let source = given?.source as? Source ?? Source()
        source.video = video
        let root = given ?? RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false)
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
        let mac = PretendMac(isLowPower: true)
        let settings = MotionSettings(environment: [:], notifications: center, readLowPower: { mac.isLowPower })
        #expect(await asked(settings: settings) == 0)
        #expect(await asked(settings: settings, after: {
            mac.isLowPower = false
            center.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        }) == 1)
    }

    @Test("El interruptor y la falta de memoria")
    func switchAndMemory() async {
#if !PRESTO_PUBLICA
        #expect(await asked(settings: MotionSettings(environment: ["PRESTO_ANIMATED_ARTWORK": "0"], readLowPower: { false })) == 0)
#endif
        let short = MotionSettings(environment: [:], readLowPower: { false })
        short.relieveMemory()
        #expect(await asked(settings: short) == 0)
    }

    @Test("El interruptor de Ajustes vale para una carátula que ya está puesta, y se recuerda")
    func settingsSwitch() async throws {
        let name = ScratchPreferences.name(), defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        func opened(_ environment: [String: String] = [:]) -> MotionSettings { MotionSettings(environment: environment, defaults: defaults, readLowPower: { false }) }
        let settings = opened()
        settings.animated.isOn = false
        #expect(await asked(settings: settings) == 0)
        #expect(!opened().isEnabled)
#if !PRESTO_PUBLICA
        #expect(opened(["PRESTO_ANIMATED_ARTWORK": "1"]).isEnabled)
#endif
        #expect(await asked(settings: settings, after: { settings.animated.isOn = true }) == 1)
        #expect(opened().isEnabled)
    }

    @Test("Cuando le toca el sitio que esperaba, lo vuelve a intentar")
    func gotPlace() async {
        let settings = MotionSettings(environment: [:], readLowPower: { false })
        let root = RootModel(source: Source(), initialRoute: .home, isDebugPanelVisible: false)
        let others = (0..<settings.maximumVideos).map { _ in MotionPlayer(spot: MotionSpot(window: ObjectIdentifier(root))) }
        #expect(others.allSatisfy { settings.claim($0) })
        #expect(await asked(settings: settings, video: URL(filePath: "/nada.mp4"), root: root, after: { settings.leave(others[0]) }) == 1)
    }

    /// Qué vídeos piden unas tarjetas. `count`: cuántos se esperan.
    private func asked(by cards: some View, count: Int = 1) async -> [MotionSource] {
        // Las tarjetas usan los ajustes de toda la app.
        MotionSettings.shared.lowPowerOverride = false
        defer { MotionSettings.shared.lowPowerOverride = nil }
        let source = Source()
        let content = ScrollView { cards }
            .contentMargins(.bottom, PageLayout.playerClearance, for: .scrollContent)
            .environment(RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false))
            .transformEnvironment(\.self) { values in
                values.motionAccessibilityOverride = MotionAccessibility()
                values.appearsActive = true
            }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content)
        window.layoutIfNeeded()
        for _ in 0..<200 where source.sources.count < count { try? await Task.sleep(for: .milliseconds(10)) }
        // Por si llegan de más.
        if count > 1 { try? await Task.sleep(for: .milliseconds(300)) }
        window.contentView = nil
        return source.sources
    }

    /// En una ventana de 400×600: caben dos columnas de 160 y se ven tres filas y parte de la cuarta.
    @Test("It only asks for the covers that show at least half, also in the margin of the player bar")
    func onlyWhatIsVisible() async {
        let cards = (0..<60).map { MediaCard(id: "\($0)", title: "Disco", motion: MotionSource(kind: .album, id: "\($0)")) }
        let columns = Array(repeating: GridItem(.fixed(160)), count: 2)
        let grid = LazyVGrid(columns: columns, spacing: 0) { ForEach(cards, id: \.id) { MediaCardView(card: $0, side: 130) } }
        // Filas de 170: la cuarta empieza en 510 y enseña 90 puntos de carátula, de 130.
        #expect(Set(await asked(by: grid, count: 8).map(\.id)) == Set((0..<8).map(String.init)))
        // También si la página las construye todas, se vean o no.
        let all = VStack(spacing: 0) { ForEach(cards.prefix(12), id: \.id) { MediaCardView(card: $0, side: 130) } }
        #expect(Set(await asked(by: all, count: 4).map(\.id)) == Set((0..<4).map(String.init)))
        // With 20 points more above, the fourth row still shows 70 of 130; with 40, 50, which is less than half.
        #expect(Set(await asked(by: all.padding(.top, 20), count: 4).map(\.id)) == Set((0..<4).map(String.init)))
        #expect(Set(await asked(by: all.padding(.top, 40), count: 3).map(\.id)) == Set((0..<3).map(String.init)))
        // In a horizontal row inside the page: two whole ones and 40 points of the third, which stays still. With narrower gaps it shows 100, and moves.
        func row(spacing: CGFloat, leading: CGFloat) -> some View {
            ScrollView(.horizontal) { LazyHStack(spacing: spacing) { ForEach(cards, id: \.id) { MediaCardView(card: $0, side: 130) } }.padding(.leading, leading) }.frame(height: 200)
        }
        #expect(Set(await asked(by: row(spacing: 50, leading: 0), count: 2).map(\.id)) == ["0", "1"])
        #expect(Set(await asked(by: row(spacing: 20, leading: 0), count: 3).map(\.id)) == ["0", "1", "2"])
    }

    @Test("Una tarjeta se mueve en una fila normal, en una grande y con imagen vertical; sin vídeo posible ni pregunta")
    func cards() async {
        let mix = MotionSource(kind: .playlist, id: "pl.pm-1")
        let square = ArtworkSpec(urlTemplate: "https://example.invalid/{w}x{h}.{f}", width: 600, height: 600)
        let tall = ArtworkSpec(urlTemplate: "https://example.invalid/{w}x{h}.{f}", width: 600, height: 800)
        let size = CGSize(width: 200, height: 270)
        #expect(await asked(by: MediaCardView(card: MediaCard(id: "1", title: "Mezcla", artwork: square, motion: mix), side: 160)) == [mix])
        // También con la carátula cuadrada: la tarjeta es vertical.
        #expect(await asked(by: LargeCardView(card: MediaCard(id: "1", title: "Mezcla", artwork: square, motion: mix), size: size)) == [MotionSource(kind: .playlist, id: "pl.pm-1", isTall: true)])
        #expect(await asked(by: LargeCardView(card: MediaCard(id: "1", title: "Mezcla", artwork: tall, motion: mix), size: size)) == [MotionSource(kind: .playlist, id: "pl.pm-1", isTall: true)])
        #expect(await asked(by: MediaCardView(card: MediaCard(id: "1", title: "Emisora", artwork: square), side: 160)).isEmpty)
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

    /// La tarjeta es vertical y se ha pedido un vídeo vertical, pero de algunas mezclas solo hay el cuadrado.
    @Test("Un vídeo cuadrado va arriba, como la carátula, con su reflejo debajo")
    func aSquareVideoIsExtended() async throws {
        let file = try await MotionPlayerTests.movie(seconds: 2)
        defer { try? FileManager.default.removeItem(at: file) }
        let source = Source(), size = CGSize(width: 150, height: 200)
        source.video = file
        let strip = try #require(CGContext(data: nil, width: 6, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        func heights(_ reflection: CGImage?) async -> Set<CGFloat> {
            let content = ScrollView {
                Color.gray.frame(width: size.width, height: size.height)
                    .animatedArtwork(MotionSource(kind: .playlist, id: "1", isTall: true), size: size, reflection: reflection, settings: MotionSettings(environment: [:], readLowPower: { false }))
            }
            .environment(RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false))
            .transformEnvironment(\.self) { values in
                values.motionAccessibilityOverride = MotionAccessibility()
                values.appearsActive = true
            }
            let mounted = Mounted(content, size: CGSize(width: 300, height: 300))
            defer { mounted.close() }
            func layers() -> [NSView] { mounted.views(NSView.self).filter { $0.layer is AVPlayerLayer } }
            #expect(await mounted.until { layers().contains { ($0.layer as? AVPlayerLayer)?.isReadyForDisplay == true } })
            _ = await mounted.until { layers().first?.frame.height == (reflection == nil ? size.height : size.width) }
            return Set(layers().map(\.frame.height))
        }
        #expect(await heights(strip) == [size.width])
        #expect(await heights(nil) == [size.height], "sin reflejo, llena la tarjeta")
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
        let settings = MotionSettings.shared
        settings.lowPowerOverride = false
        settings.treatsAppAsActive = true
        defer {
            settings.treatsAppAsActive = false
            settings.lowPowerOverride = nil
        }
        let source = Source()
        source.video = file
        source.page = .detail(DetailHeader(title: "Disco", motion: MotionSource(kind: .album, id: "1")), tracks: [], more: [])
        let window = FakeWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: RootView(source: source, initialRoute: .album(id: "1", library: false)).environment(\.motionAccessibilityOverride, MotionAccessibility()))
        defer { window.contentView = nil }
        window.layoutIfNeeded()
        func wait(_ condition: () -> Bool) async { await eventually(condition) }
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
