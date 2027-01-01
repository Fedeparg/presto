import Foundation
import SwiftUI
import Testing
@testable import PrestoUI

struct MiniPlayerLayoutTests {
    @Test func theLargeSizeHasEverythingOnTheArtwork() {
        let contents = MiniPlayerContents(layout: MiniPlayerLayout(hidesArtwork: false), hasContent: true, hasOutput: true)
        #expect(contents.controls == Set(MiniPlayerControl.allCases))
        #expect(contents.menuControls.isEmpty)
    }

    @Test func theSmallSizeMovesTheRestToTheMenu() {
        let contents = MiniPlayerContents(layout: MiniPlayerLayout(hidesArtwork: true), hasContent: true, hasOutput: true)
        #expect(contents.controls == [.mainWindow, .previous, .playPause, .next, .progress, .more])
        #expect(contents.menuControls == [.lyrics, .queue, .output, .volume, .favorite, .shuffle, .repeatMode])
    }

    @Test(arguments: MiniPlayerLayout.allCases) func nothingIsLost(_ layout: MiniPlayerLayout) {
        let contents = MiniPlayerContents(layout: layout, hasContent: true, hasOutput: true)
        #expect(contents.controls.union(contents.menuControls) == Set(MiniPlayerControl.allCases))
        #expect(contents.controls.isDisjoint(with: contents.menuControls))
    }

    @Test(arguments: MiniPlayerLayout.allCases) func whatDoesNotApplyIsNotShown(_ layout: MiniPlayerLayout) {
        let station = MiniPlayerContents(layout: layout, hasContent: true, isStation: true).controls
        #expect(station.isSuperset(of: [.previous, .next, .progress]) && station.isDisjoint(with: [.shuffle, .repeatMode]), "emisora de canciones")
        let live = MiniPlayerContents(layout: layout, hasContent: true, isLive: true).controls
        #expect(live.isDisjoint(with: [.progress, .shuffle, .repeatMode, .favorite]), "en directo no hay progreso, ni orden que cambiar, ni canción que marcar")
        let empty = MiniPlayerContents(layout: layout, hasContent: false, hasVolume: false)
        #expect(!empty.controls.contains(.progress) && empty.controls.isSuperset(of: [.previous, .playPause, .next, .more]))
        #expect(!empty.controls.union(empty.menuControls).contains(.volume))
    }

    @Test("Arriba van en el orden de Música, y AirPlay solo si hay quien lo atienda")
    func theCornerIsInOrder() {
        func corner(hasVolume: Bool = true, hasOutput: Bool, isVolumeExpanded: Bool = false) -> [MiniPlayerControl] {
            MiniPlayerContents(layout: .artwork, hasContent: true, hasVolume: hasVolume, hasOutput: hasOutput).corner(isVolumeExpanded: isVolumeExpanded)
        }
        #expect(corner(hasOutput: true) == [.mainWindow, .lyrics, .queue, .output, .volume])
        #expect(corner(hasOutput: false) == [.mainWindow, .lyrics, .queue, .volume])
        #expect(corner(hasVolume: false, hasOutput: false) == [.mainWindow, .lyrics, .queue])
        #expect(corner(hasOutput: false, isVolumeExpanded: true) == [.mainWindow, .lyrics, .queue, .volume])
        #expect(corner(hasOutput: true, isVolumeExpanded: true) == [.lyrics, .queue, .output, .volume], "los cinco no caben con el deslizador")
    }

    @Test func controlsAppearForWhoeverNeedsThem() {
        #expect(!MiniPlayerReveal().showsControls)
        #expect(MiniPlayerReveal(isHovering: true).showsControls)
        #expect(MiniPlayerReveal(hasFocus: true).showsControls)
        #expect(MiniPlayerReveal(usesAssistiveControl: true).showsControls)
        #expect(MiniPlayerReveal(hasContent: false).showsControls, "sin canción, la ventana no puede quedar muda")
    }

    @Test func theWindowGrowsWithTheText() {
        let sizes = TextSize.steps.map { MiniPlayerMetrics(textScale: TextSize.scale($0)) }
        #expect(sizes.first?.width == 320 && sizes.last?.width == 480)
        #expect(sizes.map(\.width) == sizes.map(\.width).sorted())
        #expect(sizes.first?.stacksControls == false && sizes.last?.stacksControls == true)
        // La cola mide un ancho fijo: tiene que caber siempre.
        #expect(sizes.allSatisfy { $0.width >= QueuePanel.width && $0.panelMinHeight < $0.panelIdealHeight && $0.panelIdealHeight < MiniPlayerMetrics.panelMaxHeight })
    }
}

@MainActor
@Suite(.alone) struct MiniPlayerCommandTests {
    @Test func shortcutsAreTheOnesInMusic() {
        #expect(MiniPlayerCommand.toggle.key == "m" && MiniPlayerCommand.toggle.modifiers == [.command, .option])
        #expect(MiniPlayerCommand.swap.key == "m" && MiniPlayerCommand.swap.modifiers == [.command, .shift])
    }

    @Test func theTitleSaysWhereItGoes() {
        #expect(MiniPlayerCommand.swap.title(isOpen: false) == .switchToMiniPlayer)
        #expect(MiniPlayerCommand.swap.title(isOpen: true) == .switchFromMiniPlayer)
        #expect(MiniPlayerCommand.toggle.title(isOpen: true) == .miniPlayer && MiniPlayerCommand.toggle.title(isOpen: false) == .miniPlayer)
    }

    @Test func swappingNeverLeavesTheAppWithoutWindows() {
        #expect(MiniPlayerCommand.swap.steps(isOpen: false) == [.openMini, .closeMain])
        #expect(MiniPlayerCommand.swap.steps(isOpen: true) == [.openMain, .closeMini])
        #expect(MiniPlayerCommand.toggle.steps(isOpen: false) == [.openMini])
        #expect(MiniPlayerCommand.toggle.steps(isOpen: true) == [.closeMini])
        #expect(MiniPlayerCommand.fullScreen.steps(isOpen: true) == [.openMain, .showFullScreen, .closeMini])
    }

    /// Cerrarlo es volver, como en Música. Con la principal abierta, aunque esté minimizada, no hay adónde volver.
    @Test(arguments: [true, false]) func closingItBringsTheMainWindowBack(isMainOpen: Bool) {
        let player = PlayerBarModel(), presence = MiniPlayerPresence(), main = RootModel(source: RecordingSource(), initialRoute: .home, player: player, isDebugPanelVisible: false)
        main.start()
        if !isMainOpen { main.stop() }
        var opened = 0
        presence.open(player: player) { opened += 1 }
        presence.windowClosed(main: main)
        #expect(opened == (isMainOpen ? 0 : 1) && !presence.isOpen)
        presence.windowClosed(main: nil)
        #expect(opened == (isMainOpen ? 0 : 1), "ya cerrado, no abre nada")
        main.stop()
    }

    @Test func closingEverythingOpensNothing() async {
        let player = PlayerBarModel(), presence = MiniPlayerPresence()
        var opened = 0
        presence.open(player: player) { opened += 1 }
        presence.mainWindowClosed()
        presence.windowClosed(main: nil)
        #expect(opened == 0, "las dos a la vez")

        presence.open(player: player) { opened += 1 }
        for _ in 0..<50 { await Task.yield() }
        presence.windowClosed(main: nil)
        #expect(opened == 1, "la principal se cerró antes")
    }

    enum Song: CaseIterable { case withLyrics, withoutLyrics, none }

    /// El botón verde. Cerrada, la principal lo enseña al abrirse, y una sola vez.
    @Test(arguments: [true, false], Song.allCases) func theGreenButtonOpensTheFullScreenPlayer(isMainOpen: Bool, song: Song) {
        let player = PlayerBarModel(
            nowPlaying: song == .none ? nil : NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: true, duration: 100, hasLyrics: song == .withLyrics), volume: 0.5
        )
        let presence = MiniPlayerPresence.shared, main = RootModel(source: RecordingSource(), initialRoute: .home, player: player, isDebugPanelVisible: false)
        if isMainOpen { main.start() }
        presence.showFullScreenPlayer(in: main)
        if !isMainOpen {
            #expect(!main.isLyricsFullScreen)
            main.start()
        }
        #expect(main.isLyricsFullScreen == (song != .none))
        if song != .none { #expect(main.fullScreenPanel == (song == .withLyrics ? .lyrics : .queue)) }
        main.stop()
        main.start()
        #expect(!main.isLyricsFullScreen, "abrirla otra vez no la vuelve a enseñar")
        main.stop()
    }

    @Test func theGreenButtonIsOnOnlyWithSomethingToShow() throws {
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let button = try #require(window.standardWindowButton(.zoomButton))
        let setter = FullScreenButton.Setter()
        var presses = 0
        window.contentView?.addSubview(setter)
        #expect(!button.isEnabled)
        setter.action = { presses += 1 }
        #expect(button.isEnabled)
        button.performClick(nil)
        #expect(presses == 1)
        window.styleMask.remove(.resizable)
        #expect(button.isEnabled, "SwiftUI le quita el estilo al cambiar de medidas, y se vuelve a encender")
        setter.action = nil
        #expect(!button.isEnabled)
    }

    /// Con una vista centrada en una ventana más alta que ella, como la deja SwiftUI mientras la ajusta.
    @Test func theTitleBarIsMeasuredFromTheWindowAndNotFromTheView() async throws {
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 320, height: 372), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let reader = TitleBarReader.Reader()
        var heights: [CGFloat] = []
        reader.action = { heights.append($0) }
        reader.frame = CGRect(x: 0, y: 26, width: 320, height: 320)
        window.contentView?.addSubview(reader)
        for _ in 0..<1000 where heights.isEmpty { await Task.yield() }
        let plain = try #require(heights.first)
        #expect(plain == window.frame.height - window.contentLayoutRect.height && plain > 0)

        window.toolbarStyle = .unified
        window.toolbar = NSToolbar(identifier: "prueba")
        for _ in 0..<1000 where heights.count < 2 { await Task.yield() }
        #expect(heights.count == 2 && heights.last! > plain, "con barra de herramientas es más alta (\(heights))")

        reader.frame.origin.y = 0
        window.setContentSize(CGSize(width: 320, height: 320))
        for _ in 0..<100 { await Task.yield() }
        #expect(heights.count == 2, "ni moverse ni cambiar de tamaño cuentan (\(heights))")
    }

    @Test func theWindowLevelFollowsThePreference() {
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let setter = WindowLevelSetter.Setter()
        setter.staysOnTop = true
        window.contentView?.addSubview(setter)
        #expect(window.level == .floating, "al abrir la ventana, lo guardado")
        setter.staysOnTop = false
        #expect(window.level == .normal)
        setter.staysOnTop = true
        #expect(window.level == .floating, "y en el acto con ella abierta")
    }
}

@MainActor
@Suite(.alone) struct MiniPlayerModelTests {
    private final class Lyrics { var shown = 0, hidden = 0 }

    private func player(_ lyrics: Lyrics = Lyrics(), hasContent: Bool = true) -> PlayerBarModel {
        PlayerBarModel(
            nowPlaying: hasContent ? NowPlaying(id: "1", title: "Uno", artist: "Alguien", album: "Disco", isPlaying: true, duration: 100) : nil, volume: 0.5,
            actions: PlayerBarActions(showLyrics: { lyrics.shown += 1 }, hideLyrics: { lyrics.hidden += 1 })
        )
    }

    @Test func onePanelAtATime() {
        let model = MiniPlayerModel(player: player(), isLyricsShownElsewhere: { false })
        #expect(model.panel == nil)
        model.toggle(.queue)
        #expect(model.panel == .queue)
        model.toggle(.lyrics)
        #expect(model.panel == .lyrics && model.player.lyrics.isPresented)
        model.toggle(.lyrics)
        #expect(model.panel == nil && !model.player.lyrics.isPresented)
    }

    @Test func nothingToOpenWithoutASong() {
        let player = player(hasContent: false)
        let model = MiniPlayerModel(player: player, isLyricsShownElsewhere: { false })
        for panel in MiniPlayerPanel.allCases {
            #expect(!model.canToggle(panel))
            model.toggle(panel)
            #expect(model.panel == nil)
        }
    }

    @Test func anOpenPanelCanAlwaysBeClosed() {
        let model = MiniPlayerModel(player: player(), isLyricsShownElsewhere: { false })
        model.toggle(.queue)
        model.player.nowPlaying = nil
        #expect(model.canToggle(.queue) && !model.canToggle(.lyrics))
        model.toggle(.queue)
        #expect(model.panel == nil)
    }

    /// También la segunda vez que se cierra la sesión, y no cuando solo se acaba la música.
    @Test(arguments: MiniPlayerPanel.allCases) func signingOutClosesThePanel(panel: MiniPlayerPanel) async {
        let model = MiniPlayerModel(player: player(), isLyricsShownElsewhere: { false }), song = model.player.nowPlaying
        for _ in 0..<2 {
            model.player.nowPlaying = song
            model.toggle(panel)
            model.player.nowPlaying = nil
            for _ in 0..<50 { await Task.yield() }
            #expect(model.panel == panel)
            model.player.accountForgotten()
            for _ in 0..<50 where model.panel != nil { await Task.yield() }
            #expect(model.panel == nil && !model.player.lyrics.isPresented)
        }
    }

    @Test func lyricsNeedSomeoneToProvideThem() {
        let player = player()
        player.actions.showLyrics = nil
        let model = MiniPlayerModel(player: player, isLyricsShownElsewhere: { false })
        #expect(!model.canToggle(.lyrics) && model.canToggle(.queue))
    }

    @Test func closingHereKeepsTheLyricsOfTheMainWindow() {
        let lyrics = Lyrics()
        let model = MiniPlayerModel(player: player(lyrics), isLyricsShownElsewhere: { true })
        model.player.setLyricsPresented(true)
        model.toggle(.lyrics)
        #expect(lyrics.shown == 1, "ya estaba pedida")
        model.close()
        #expect(model.player.lyrics.isPresented && lyrics.hidden == 0)
    }

    @Test func closingTheMainWindowKeepsTheLyricsHere() async {
        let lyrics = Lyrics()
        let model = MiniPlayerModel(player: player(lyrics), isLyricsShownElsewhere: { false })
        // Dos veces, para que quede una vigilancia antigua sin gastar.
        for _ in 0..<3 { model.toggle(.lyrics) }
        let before = lyrics.shown
        model.player.setLyricsPresented(false)
        for _ in 0..<50 where !model.player.lyrics.isPresented { await Task.yield() }
        #expect(model.player.lyrics.isPresented && lyrics.shown == before + 1)
        model.close()
        for _ in 0..<50 { await Task.yield() }
        #expect(!model.player.lyrics.isPresented, "cerrada, no la vuelve a pedir")
    }

    @Test func closedItIsReleased() {
        weak var released: MiniPlayerModel?
        do {
            let model = MiniPlayerModel(player: player(), isLyricsShownElsewhere: { false })
            released = model
            model.toggle(.lyrics)
            model.close()
        }
        #expect(released == nil)
    }

    enum MainWindow: CaseIterable { case closed, hidden, visible }

    /// Las órdenes de «…» se dan casi siempre con la ventana principal cerrada, que es la que enseñaba los avisos.
    @Test(arguments: MainWindow.allCases) func whatHappensIsToldWhereItCanBeSeen(main: MainWindow) async {
        let source = RecordingSource(), root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false)
        root.isWindowVisible = main != .hidden
        let model = MiniPlayerModel(player: player(), isLyricsShownElsewhere: { false }, songs: { root })
        var saidHere: [String] = [], saidThere: [String] = []
        model.notices.say = { saidHere.append($0) }
        root.editing.say = { saidThere.append($0) }
        // Estuvo abierta: al cerrarla deja de seguirlos.
        let following = Task { await root.editing.follow(source.libraryNotices()) }
        for _ in 0..<50 where !root.editing.isFollowing { await Task.yield() }
        #expect(root.editing.isFollowing)
        if main == .closed {
            following.cancel()
            await following.value
            #expect(!root.editing.isFollowing)
        }
        let view = Mounted(MiniPlayerView(model: model), size: CGSize(width: 300, height: 500), isAccessible: true)
        defer { view.close() }
        #expect(await view.until { source.listeners.count == 2 })
        source.tell(.favoriteChanged(true))
        source.tell(LibraryNotice(message: "No se ha podido"))
        #expect(await view.until { (saidHere + saidThere).count == 2 })
        #expect((main == .closed ? saidHere : saidThere) == [LibraryNotice.favoriteChanged(true).message, "No se ha podido"], "una vez y por una sola")
        if main == .visible {
            await view.settle()
            #expect(view.element("No se ha podido") == nil, "ya se ve en la otra")
        } else {
            #expect(await view.until { view.element("No se ha podido") != nil })
        }
        following.cancel()
    }

    @Test func theSecondLineIsTheArtistAndTheAlbum() {
        #expect(MiniPlayerText.byline(NowPlaying(id: "1", title: "Uno", artist: "Alguien", album: "Disco", isPlaying: true)) == "Alguien — Disco")
        #expect(MiniPlayerText.byline(NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: true)) == "Alguien")
        #expect(MiniPlayerText.byline(NowPlaying(id: "r", title: "Radio", artist: "Emisora", isPlaying: true, isLive: true)) == "Emisora — \(L10n.live.text)")
    }

    @Test func voiceOverHearsTheAlbumToo() {
        #expect(MiniPlayerText.spoken(player().nowPlaying) == "Uno, Alguien, Disco")
        #expect(MiniPlayerText.spoken(nil) == L10n.notPlaying.text)
        #expect(MiniPlayerText.spoken(NowPlaying(id: "r", title: "Radio", artist: "", isPlaying: true, isLive: true)) == "Radio, \(L10n.live.text)")
    }
}

extension MountedTests {
    /// La ventana, montada. Los controles no existen mientras no se ven.
    @MainActor
    struct MiniPlayerMountedTests {
        private let player = PlayerBarModel(
            nowPlaying: NowPlaying(id: "1", trackIDs: ["1"], title: "Uno", artist: "Alguien", isPlaying: false, position: 60, duration: 200), volume: 0.5
        )

        private func mounted() -> Mounted {
            let model = MiniPlayerModel(player: player, isLyricsShownElsewhere: { false })
            return Mounted(MiniPlayerView(model: model), size: CGSize(width: 320, height: 320), styleMask: [.titled], isAccessible: true)
        }

        private func press(_ characters: String, code: UInt16, in window: NSWindow) throws {
            window.sendEvent(try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            )))
        }

        @Test("El tabulador saca los controles, y que el sistema dé el foco al abrir la ventana, no", .enabled(if: NSApplication.shared.isFullKeyboardAccessEnabled))
        func tabRevealsTheControls() async throws {
            player.actions.togglePlayPause = {}
            let mounted = mounted()
            defer { mounted.close() }
            func hasControls() -> Bool { mounted.element(L10n.play.text) != nil }
            await mounted.settle()
            mounted.window.selectKeyView(following: try #require(mounted.window.contentView))
            #expect(await mounted.until { mounted.window.firstResponder !== mounted.window })
            await mounted.settle()
            #expect(!hasControls())
            try press("\t", code: 48, in: mounted.window)
            #expect(await mounted.until { hasControls() })
            // El foco ya está en el primero, y no en la ilustración ni en ninguna parte. De ahí a los demás lo sigue la
            // autoprueba: en una ventana que no se enseña, el tabulador no pasa de uno a otro.
            let first = [L10n.isFavorite, .more].map(\.text)
            #expect(await mounted.until { first.contains(focused(in: mounted) ?? "") }, "\(focused(in: mounted) ?? "-")")
            try press("\t", code: 48, in: mounted.window)
            await mounted.settle()
            #expect(hasControls(), "al ir de uno a otro no se esconden")
        }

        /// El control que tiene el foco del teclado, por su nombre.
        private func focused(in mounted: Mounted) -> String? { mounted.elements.first { $0.isFocused && !$0.label.isEmpty }?.label }

        /// Cambia el tamaño con la ventana puesta. Los ajustes de las pruebas no avisan de sus cambios; los del sistema, sí.
        private func resize(_ mounted: Mounted, hidesArtwork: Bool, in defaults: UserDefaults) async {
            set(hidesArtwork, in: defaults)
            await mounted.settle(20)
        }

        private func set(_ hidesArtwork: Bool, in defaults: UserDefaults) {
            let key = MiniPlayerSettings.hidesArtworkKey
            defaults.willChangeValue(forKey: key)
            defaults.set(hidesArtwork, forKey: key)
            defaults.didChangeValue(forKey: key)
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        }

        /// Los colores ya resueltos, y pasando de un tamaño a otro: la apariencia de la ventana puede estar bien y lo de
        /// dentro haberse quedado con los de antes.
        @Test("Con la ilustración grande es oscura con cualquier apariencia, y pequeña tiene los colores del sistema", arguments: [ColorScheme.light, .dark])
        func theLargeWindowIsDark(scheme: ColorScheme) async throws {
            let defaults = UserDefaults.temporary(), model = MiniPlayerModel(player: player, isLyricsShownElsewhere: { false })
            let mounted = Mounted(MiniPlayerView(model: model, system: SystemAppearance(scheme)).background(.background).defaultAppStorage(defaults), size: CGSize(width: 320, height: 320))
            defer { mounted.close() }
            for hidesArtwork in [true, false, true, false, true] {
                await resize(mounted, hidesArtwork: hidesArtwork, in: defaults)
                let isDark = mounted.window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                #expect(isDark == (scheme == .dark || !hidesArtwork))
                guard hidesArtwork else { continue }
                // El título y los botones, y el fondo que tienen detrás.
                let height = try #require(mounted.window.contentView).bounds.height
                let lights = try mounted.lights(in: CGRect(x: 84, y: 0, width: 200, height: height)).sorted()
                let background = lights[lights.count / 2], ink = isDark ? try #require(lights.last) : try #require(lights.first)
                #expect(isDark ? background < 0.3 && ink > 0.7 : background > 0.9 && ink < 0.3, "fondo \(background), tinta \(ink)")
            }
        }

        @Test("Si la canción cambia con la fila pequeña, al volver a la ilustración no se ve la de antes")
        func theOldCoverIsGoneWhenTheArtworkComesBack() async throws {
            let defaults = UserDefaults.temporary(), images = MiniPlayerCoverTests.Images(), cover = MiniPlayerCover(load: images.load)
            player.nowPlaying?.artwork = MiniPlayerCoverTests.spec("a", "ff0000")
            let model = MiniPlayerModel(player: player, isLyricsShownElsewhere: { false }, cover: cover)
            let mounted = Mounted(MiniPlayerView(model: model).defaultAppStorage(defaults), size: CGSize(width: 320, height: 320))
            defer { mounted.close() }
            #expect(await mounted.until { images.count == 1 })
            images.answer(.red)
            #expect(await mounted.until { cover.shown != nil })

            await resize(mounted, hidesArtwork: true, in: defaults)
            await resize(mounted, hidesArtwork: false, in: defaults)
            #expect(cover.shown != nil, "la misma canción: no se pierde lo que ya había")

            await resize(mounted, hidesArtwork: true, in: defaults)
            player.nowPlaying?.artwork = MiniPlayerCoverTests.spec("b", "0000ff")
            await mounted.settle()
            await resize(mounted, hidesArtwork: false, in: defaults)
            // La nueva aún no ha llegado: se ve el color que manda Apple para ella, que es lo que pinta mientras.
            let color = try mounted.color(x: 20, y: 90)
            #expect(color.blue > 0.8 && color.red < 0.2, "\(color)")
            while images.count > 0 { images.answer(.blue) }
        }

        private func large(_ cover: MiniPlayerCover, _ look: @MainActor (Mounted) async throws -> Void) async throws {
            UIAutomation.simulatesHover = true
            defer { UIAutomation.simulatesHover = false }
            let model = MiniPlayerModel(player: player, isLyricsShownElsewhere: { false }, cover: cover)
            let mounted = Mounted(MiniPlayerView(model: model), size: CGSize(width: 320, height: 320), isAccessible: true)
            defer { mounted.close() }
            #expect(await mounted.until { mounted.element(L10n.play.text) != nil })
            try await look(mounted)
        }

        @Test("La carátula no cambia hasta que está su fondo, y entonces cambian los dos")
        func theCoverAndWhatIsBehindTheControlsChangeTogether() async throws {
            let images = MiniPlayerCoverTests.Images()
            player.nowPlaying?.artwork = MiniPlayerCoverTests.spec("a", "ff0000")
            try await large(MiniPlayerCover(load: images.load)) { mounted in
                // Arriba, la carátula, que aquí no llega y es el color liso; abajo, lo que hay detrás de los controles.
                @MainActor func top() throws -> HexColor { try mounted.color(x: 20, y: 90) }
                @MainActor func bottom() throws -> HexColor { try mounted.color(x: 4, y: 240) }
                #expect(await mounted.until { images.count == 1 })
                images.answer(.green)
                #expect(await mounted.until { (try? bottom()).map { $0.green > $0.red + 0.05 } == true }, "es el de la imagen, y no el color liso")
                var seen = try top()
                #expect(seen.red > 0.8)
                player.nowPlaying?.artwork = MiniPlayerCoverTests.spec("b", "0000ff")
                #expect(await mounted.until { images.count == 1 })
                await mounted.settle()
                seen = try top()
                let behind = try bottom()
                #expect(seen.red > 0.8 && behind.green > behind.blue, "la nueva aún no ha llegado")
                images.answer(.blue)
                #expect(await mounted.until { (try? top()).map { $0.blue > 0.8 } == true && (try? bottom()).map { $0.blue > $0.green } == true })
            }
        }

        @Test("Una carátula blanca se oscurece detrás de la cápsula de arriba, y el resto sigue blanca")
        func theShadeIsOnlyBehindTheCapsule() async throws {
            player.nowPlaying?.artwork = MiniPlayerCoverTests.spec("a", "ffffff")
            try await large(MiniPlayerCover(load: { _ in MiniPlayerCoverTests.plain(.white) })) { mounted in
                #expect(await mounted.until { ((try? mounted.color(x: 300, y: 4))?.red ?? 1) < 0.65 })
                let left = try mounted.color(x: 10, y: 4).red, below = try mounted.color(x: 300, y: 115).red
                #expect(left > 0.95 && below > 0.95)
            }
        }

        @Test("Aleatorio y repetir están a los lados del transporte, y dicen cómo están")
        func playbackOrder() async throws {
            var calls: [String] = []
            player.actions.toggleShuffle = { calls.append("shuffle") }
            player.actions.cycleRepeat = { calls.append("repeat") }
            player.nowPlaying?.repeatMode = .one
            UIAutomation.simulatesHover = true
            defer { UIAutomation.simulatesHover = false }
            let mounted = mounted()
            defer { mounted.close() }
            #expect(await mounted.until { mounted.element(L10n.shuffle.text) != nil })
            let shuffle = try #require(mounted.element(L10n.shuffle.text)), repeatMode = try #require(mounted.element(L10n.repeatMode.text))
            #expect(shuffle.value == PlayerSpeech.toggle(false) && repeatMode.value == PlayerSpeech.repeatMode(.one))
            shuffle.press()
            repeatMode.press()
            #expect(calls == ["shuffle", "repeat"])
        }
    }
}
