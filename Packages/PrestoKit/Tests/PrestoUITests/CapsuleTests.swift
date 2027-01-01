import SwiftUI
import Testing
@testable import PrestoUI

/// En una ventana estrecha no caben a la vez la barra lateral y un panel.
@MainActor
@Suite("Sitio para la página con un panel abierto")
struct PanelRoomTests {
    private func window(_ width: CGFloat) -> RootModel {
        let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: true, duration: 200))
        player.actions.showLyrics = {}
        let root = RootModel(source: RecordingSource(), initialRoute: .home, player: player, isDebugPanelVisible: false, defaults: .temporary())
        root.sidebarWidth = 237
        root.windowWidth = width
        return root
    }

    @Test("Al abrir un panel la barra lateral se pliega solo si no caben los dos, y vuelve cuando se ha ido", arguments: [(760, false), (900, false), (986, false), (987, true), (1326, true)] as [(CGFloat, Bool)])
    func folds(width: CGFloat, fits: Bool) {
        let root = window(width)
        root.toggleQueue()
        #expect(root.isSidebarShown == fits)
        // De un panel al otro, sin que la barra vaya y venga.
        root.toggleLyrics()
        #expect(root.isSidebarShown == fits && root.isLyricsVisible)
        root.closePanel()
        #expect(root.isSidebarShown == fits, "las dos columnas a la vez no caben: primero se va una")
        root.panelColumnClosed()
        #expect(root.isSidebarShown)
    }

    @Test("Volver a abrir el panel antes de que acabe de cerrarse la deja plegada")
    func reopening() {
        let root = window(800)
        root.toggleQueue()
        root.toggleQueue()
        root.toggleQueue()
        #expect(!root.isSidebarShown)
        root.toggleQueue()
        root.panelColumnClosed()
        #expect(root.isSidebarShown)
    }

    @Test("Cambiar el tamaño de la ventana con el panel abierto")
    func resizing() {
        let root = window(1326)
        root.toggleQueue()
        root.windowWidth = 800
        #expect(!root.isSidebarShown)
        // Plegada ya no mide nada: hay que acordarse de lo que medía.
        root.sidebarWidth = 0
        root.windowWidth = 900
        #expect(!root.isSidebarShown)
        root.windowWidth = 1000
        #expect(root.isSidebarShown)
    }

    @Test("La que ya estaba oculta no sale sola")
    func hiddenByTheUser() {
        let root = window(800)
        root.sidebarReported(.detailOnly)
        #expect(!root.isSidebarShown)
        root.toggleQueue()
        root.closePanel()
        root.panelColumnClosed()
        #expect(!root.isSidebarShown)
    }

    @Test("Una respuesta atrasada del sistema no se toma por una orden; pasado un rato, sí lo es")
    func lateReports() {
        let start = ContinuousClock.now
        var room = PanelRoom()
        func ask(_ isShown: Bool, panel: CGFloat?, isGone: Bool = false) -> Bool? {
            room.showsSidebar(isShown: isShown, window: 800, sidebar: 237, panel: panel, isPanelGone: isGone, now: start)
        }
        #expect(room.report(isShown: false, now: start) == .chosen)
        #expect(ask(true, panel: 270) == false)
        #expect(room.report(isShown: true, now: start + .milliseconds(300)) == .outdated)
        #expect(room.report(isShown: true, now: start + .seconds(5)) == .takesPanelPlace, "han sacado la barra: el panel le deja el sitio")
        #expect(ask(true, panel: nil, isGone: true) == nil, "ya no está plegada por eso")
    }

    @Test("En cuanto el sistema contesta, lo siguiente es una orden; si se han cruzado dos peticiones, no se sabe a cuál contesta")
    func answered() {
        let start = ContinuousClock.now
        var room = PanelRoom()
        func ask(_ isShown: Bool, panel: CGFloat?, at time: Duration) -> Bool? {
            room.showsSidebar(isShown: isShown, window: 800, sidebar: 237, panel: panel, isPanelGone: panel == nil, now: start + time)
        }
        #expect(ask(true, panel: 270, at: .zero) == false)
        room.confirm()
        #expect(ask(false, panel: nil, at: .milliseconds(500)) == true)
        room.confirm()
        #expect(room.report(isShown: false, now: start + .milliseconds(600)) == .chosen)
        #expect(ask(true, panel: 270, at: .milliseconds(700)) == false)
        #expect(ask(false, panel: nil, at: .milliseconds(800)) == true)
        room.confirm()
        #expect(room.report(isShown: false, now: start + .milliseconds(900)) == .outdated)
    }
}

extension MountedTests {
    /// Del movimiento se encarga `PanelMotion`. Animada por SwiftUI, la página se recolocaría en cada fotograma.
    @MainActor struct SidebarFoldMotionTests {
        private final class Log { var animated: [Bool] = [] }

        private struct Probe: View {
            let root: RootModel
            let log: Log

            var body: some View {
                Text(verbatim: "\(root.isSidebarShown)").transaction(value: root.isSidebarShown) { log.animated.append($0.animation != nil) }
            }
        }

        @Test("La barra lateral se pliega de una vez, sin que SwiftUI la anime", arguments: [false, true])
        func folds(reducesMotion: Bool) async {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, duration: 200))
            let root = RootModel(source: RecordingSource(), initialRoute: .home, player: player, isDebugPanelVisible: false, defaults: .temporary())
            (root.sidebarWidth, root.windowWidth, root.reducesMotion) = (237, 800, reducesMotion)
            let log = Log(), mounted = Mounted(Probe(root: root, log: log))
            defer { mounted.close() }
            await mounted.settle()
            log.animated = []
            root.toggleQueue()
            #expect(!root.isSidebarShown)
            #expect(await mounted.until { !log.animated.isEmpty })
            #expect(!log.animated.contains(true), "\(log.animated)")
        }
    }
}

extension MountedTests {
    /// La cápsula se centra en la página y no pasa por encima del panel.
    @MainActor struct CapsulePlaceTests {
        private func mount(width: CGFloat, height: CGFloat) async throws -> (Mounted, RootModel) {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", trackIDs: ["1"], title: "Uno", artist: "Alguien", isPlaying: false, duration: 200))
            player.queue = QueueDisplay(upcoming: (1...30).map { QueueEntry(id: "e\($0)", title: "Canción \($0)", artist: "Alguien") })
            let mounted = Mounted(
                RootView(source: RecordingSource(), player: player).defaultAppStorage(.temporary()), size: CGSize(width: width, height: height), isAccessible: true
            )
            #expect(await mounted.until { UIAutomation.root?.player === player })
            return (mounted, try #require(UIAutomation.root))
        }

        /// Los extremos de la cápsula, por sus botones, contados desde la izquierda de la ventana.
        private func capsule(in mounted: Mounted) -> ClosedRange<CGFloat>? {
            guard let first = mounted.element(L10n.shuffle.text)?.frame, let last = mounted.element(L10n.volume.text)?.frame, last.maxX > first.minX else { return nil }
            return (first.minX - 12 - mounted.window.frame.minX)...(last.maxX + 12 - mounted.window.frame.minX)
        }

        private func isCentered(in mounted: Mounted, between left: CGFloat, and right: CGFloat) -> Bool {
            capsule(in: mounted).map { $0.lowerBound >= left && $0.upperBound <= right && abs(($0.lowerBound - left) - (right - $0.upperBound)) <= 2 } ?? false
        }

        /// Nada más volver la barra lateral, ocultarla con el menú es una orden, no una respuesta atrasada del sistema.
        @Test func theSidebarCanBeHiddenAsSoonAsItIsBack() async throws {
            let (mounted, root) = try await mount(width: 760, height: 480)
            defer { mounted.close() }
            func isPlaced(sidebar: Bool) -> Bool { root.isSidebarShown == sidebar && isCentered(in: mounted, between: sidebar ? root.sidebarWidth : 0, and: 760) }
            #expect(await mounted.until { root.sidebarWidth > 0 && isPlaced(sidebar: true) })
            let sidebar = try #require(mounted.views(NSSplitView.self).lazy.compactMap { $0.delegate as? NSSplitViewController }.first { $0.splitViewItems.first?.behavior == .sidebar })
            root.toggleQueue()
            // Hasta que el sistema contesta que la ha ocultado, y después que ha vuelto: antes, no es una orden. Con un
            // plazo fijo, a veces aún no había contestado.
            #expect(await mounted.until { isCentered(in: mounted, between: 0, and: 760 - QueuePanel.width) && !root.panelRoom.isUnanswered })
            root.toggleQueue()
            #expect(await mounted.until { isPlaced(sidebar: true) && !root.panelRoom.isUnanswered })
            // Sin la animación del sistema, que con la pantalla bloqueada no avanza y no llega a avisar de que la ha ocultado.
            sidebar.splitViewItems[0].isCollapsed = true
            #expect(await mounted.until { isPlaced(sidebar: false) }, "\(String(describing: capsule(in: mounted)))")
        }

        @Test(arguments: [(1326, 826), (900, 600), (760, 480)] as [(CGFloat, CGFloat)])
        func staysOverThePage(width: CGFloat, height: CGFloat) async throws {
            let (mounted, root) = try await mount(width: width, height: height)
            defer { mounted.close() }
            func capsule() -> ClosedRange<CGFloat>? { self.capsule(in: mounted) }
            func isCentered(between left: CGFloat, and right: CGFloat) -> Bool { self.isCentered(in: mounted, between: left, and: right) }
            #expect(await mounted.until { root.sidebarWidth > 0 && isCentered(between: root.sidebarWidth, and: width) }, "\(String(describing: capsule()))")
            root.toggleQueue()
            let left = root.isSidebarShown ? root.sidebarWidth : 0
            #expect(await mounted.until { isCentered(between: left, and: width - QueuePanel.width) }, "\(String(describing: capsule()))")
            root.toggleQueue()
            #expect(await mounted.until { root.isSidebarShown && isCentered(between: root.sidebarWidth, and: width) }, "\(String(describing: capsule()))")
            // Al devolver la barra, el sistema ensancharía la ventana.
            try? await Task.sleep(for: .milliseconds(600))
            #expect(mounted.window.frame.width == width)
        }
    }
}

@Suite("Línea de progreso de la cápsula")
struct ThinProgressLineTests {
    @Test("Mide lo reproducido, y al empezar es un punto", arguments: [(0, 2), (0.001, 2), (0.5, 100), (1, 200), (1.2, 200)] as [(Double, CGFloat)])
    func fills(progress: Double, width: CGFloat) {
        let drawn = ThinProgressLine.Filled(progress: progress).path(in: CGRect(x: 0, y: 0, width: 200, height: ProgressLineStyle.thin.height)).boundingRect
        #expect(abs(drawn.width - width) < 0.01 && drawn.minX == 0 && drawn.height == 2, "\(drawn)")
    }
}

extension MountedTests {
    @MainActor struct CapsuleContentsTests {
        private func mount(_ player: PlayerBarModel, _ source: RecordingSource = RecordingSource()) -> Mounted {
            let root = RootModel(source: source, initialRoute: .home, player: player, isDebugPanelVisible: false, defaults: .temporary())
            return Mounted(PlayerBarView(player: player, root: root).environment(root), size: CGSize(width: 700, height: 60), isAccessible: true)
        }

        @Test("Sin nada sonando, en medio está el símbolo de Presto; con una canción, no")
        func theMarkIsThere() async throws {
            let player = PlayerBarModel(), mounted = mount(player)
            defer { mounted.close() }
            /// Cuántos puntos destacan del fondo en el sitio del símbolo.
            func drawn() -> Int {
                guard let view = mounted.window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return -1 }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width, middle = mounted.element(L10n.notPlaying.text)?.frame ?? .zero
                let center = CGPoint(x: middle.midX - mounted.window.frame.minX, y: view.bounds.height / 2)
                let colors = stride(from: -11, through: 11, by: 1).flatMap { y in stride(from: -10, through: 10, by: 1).map { x in
                    bitmap.colorAt(x: Int((center.x + CGFloat(x)) * scale), y: Int((center.y + CGFloat(y)) * scale))?.alphaComponent ?? 0
                } }
                return colors.count { $0 > 0.2 }
            }
            #expect(await mounted.until { drawn() > 40 }, "\(drawn())")
        }

        /// Como en Música, junto al título. No se pulsa: lo dice la propia canción.
        @Test func laFavoritaLlevaSuEstrella() async throws {
            let source = RecordingSource(), player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", trackIDs: ["1"], title: "Uno", artist: "Alguien", isPlaying: false, duration: 200))
            let mounted = mount(player, source)
            defer { mounted.close() }
            func isSaid() -> Bool { mounted.elements.contains { $0.label == PlayerSpeech.song(title: "Uno", artist: "Alguien", album: nil) && $0.value.contains(L10n.isFavorite.text) } }
            #expect(await mounted.until { !mounted.elements.isEmpty } && !isSaid())
            source.favorites?.set(track: "1", true)
            #expect(await mounted.until { isSaid() })
            player.nowPlaying = NowPlaying(id: "2", trackIDs: ["2"], title: "Dos", artist: "Alguien", isPlaying: false, duration: 200)
            #expect(await mounted.until { !isSaid() })
        }

        /// Un cuadrado gris y un «…» apagado parecían algo que no se había cargado.
        @Test func withNothingPlayingItOnlySaysSo() async {
            let player = PlayerBarModel()
            let mounted = mount(player)
            defer { mounted.close() }
            func isThere(_ label: L10n) -> Bool { mounted.element(label.text) != nil }
            #expect(await mounted.until { isThere(.notPlaying) })
            #expect(!isThere(.nowPlaying) && !isThere(.more), "ni la carátula ni el «…»")
            #expect(isThere(.play) && isThere(.queue), "el transporte y los paneles, sí")
            player.nowPlaying = NowPlaying(id: "1", trackIDs: ["1"], title: "Uno", artist: "Alguien", isPlaying: true, duration: 200)
            #expect(await mounted.until { isThere(.nowPlaying) && isThere(.more) && !isThere(.notPlaying) })
        }

        /// Lo que se ve es una línea, pero lo que se usa es el deslizador del sistema, que está debajo.
        @Test func theLineIsStillASlider() async throws {
            var seeks: [Double] = []
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", trackIDs: ["1"], title: "Uno", artist: "Alguien", isPlaying: false, position: 50, duration: 200))
            player.actions.seek = { seeks.append($0) }
            let mounted = mount(player)
            defer { mounted.close() }
            #expect(await mounted.until { mounted.element(L10n.playbackPosition.text) != nil })
            let line = try #require(mounted.element(L10n.playbackPosition.text))
            #expect(line.role == "AXSlider" && line.isEnabled)
            line.increment()
            #expect(await mounted.until { seeks == [0.275] }, "\(seeks)")
        }

        /// Decía «activado» o «desactivado», que era si el deslizador estaba abierto.
        @Test func theSpeakerSaysTheVolume() async throws {
            let player = PlayerBarModel(volume: 0.6)
            player.actions.setVolume = { _ in }
            let mounted = mount(player)
            defer { mounted.close() }
            func speaker() -> Mounted.Element? { mounted.elements.first { $0.label == L10n.volume.text && $0.role != "AXSlider" } }
            #expect(await mounted.until { speaker()?.value == PlayerSpeech.volume(0.6) }, "\(speaker()?.value ?? "no está")")
            #expect(speaker()?.role == "AXButton")
            player.setVolume(0.25)
            #expect(await mounted.until { speaker()?.value == PlayerSpeech.volume(0.25) })
        }
    }
}

@MainActor
@Suite("Foco del volumen")
struct VolumeFocusTests {
    @Test("Al abrir el deslizador pasa a él, al cerrarlo vuelve al altavoz, y con el ratón no se mueve")
    func moves() {
        #expect(VolumeControl.focus(from: .button, isExpanded: true) == .slider)
        #expect(VolumeControl.focus(from: .slider, isExpanded: false) == .button)
        #expect(VolumeControl.focus(from: nil, isExpanded: true) == nil && VolumeControl.focus(from: nil, isExpanded: false) == nil)
    }
}
