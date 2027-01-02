import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Por dónde va la hoja de «Ahora suena», sin ventana.
struct SheetTravelTests {
    @Test func goesFromOneEndToTheOther() {
        let travel = SheetTravel(from: 1, to: 0, start: 10)
        #expect(travel.position(at: 9) == 1 && travel.position(at: 10) == 1)
        let steps = stride(from: 10, through: 10 + SheetTravel.duration, by: 0.01).map(travel.position)
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 >= $1 }, "sin rebote ni vueltas atrás")
        #expect(travel.position(at: 10.001 + SheetTravel.duration) == 0)
        #expect(travel.position(at: 9.999 + SheetTravel.duration) < 0.5 / 826 * 2, "llega sin un salto que se vea")
    }

    /// Cambiar de idea no la para en seco ni la mueve de donde está.
    @Test func turnsAroundFromWhereItIs() {
        let opening = SheetTravel(from: 1, to: 0, start: 0), turn = 0.08
        let closing = SheetTravel(from: opening.position(at: turn), velocity: opening.velocity(at: turn), to: 1, start: turn)
        #expect(closing.position(at: turn) == opening.position(at: turn) && closing.position(at: turn) > 0.1 && closing.position(at: turn) < 0.9)
        #expect(closing.velocity(at: turn) == opening.velocity(at: turn) && closing.velocity(at: turn) < 0)
        #expect(closing.position(at: turn + 0.005) < closing.position(at: turn), "aún sube un poco: lleva velocidad")
        #expect(closing.position(at: turn + SheetTravel.duration + 0.001) == 1)
        let speed = (opening.position(at: turn + 0.0001) - opening.position(at: turn - 0.0001)) / 0.0002
        #expect(abs(speed - opening.velocity(at: turn)) < 0.01)
    }

    /// The server goes on with the old motion until the new one reaches it. Up to then both say the same.
    @Test(arguments: [0.03, 0.08, 0.15, 0.3]) func aTurnIsSeamlessWheneverItIsPickedUp(turn: TimeInterval) {
        for (from, to) in [(1.0, 0.0), (0, 1)] {
            let old = SheetTravel(from: from, to: to, start: 50), new = old.turned(to: from, at: 50 + turn)
            func shown(_ travel: SheetTravel, at time: TimeInterval) -> Double {
                let animation = travel.animation("transform.translation.y") { $0 * 826 }, values = animation.values as? [Double] ?? []
                // Without a start of its own it begins when it is delivered, at the earliest when it was made.
                let step = (time - (animation.beginTime == 0 ? travel.start : animation.beginTime)) / animation.duration * Double(values.count - 1)
                let index = min(max(Int(step), 0), values.count - 2)
                return values[index] + (values[index + 1] - values[index]) * (step - Double(index))
            }
            for late in stride(from: 0, through: SheetTravel.handover, by: 0.002) {
                let time = 50 + turn + late
                #expect(abs(shown(old, at: time) - shown(new, at: time)) < 2, "\(late * 1000) ms late")
            }
            let after = stride(from: SheetTravel.handover, through: new.duration, by: 0.004).map { new.position(at: 50 + turn + $0) }
            let turns = zip(zip(after, after.dropFirst()), after.dropFirst(2)).filter { ($0.0 - $0.1) * ($0.1 - $1) < 0 }
            #expect(turns.count <= 1, "it turns once")
            #expect(new.position(at: 50 + turn + new.duration + 0.001) == from && new.velocity(at: 50 + turn) == old.velocity(at: 50 + turn))
        }
    }

    @Test func showsWhereItStartsUntilItMoves() {
        let animation = SheetTravel(from: 1, to: 0, start: 0).animation("transform.translation.y") { $0 * 800 }
        #expect(animation.fillMode == .both, "sin esto se ve un fotograma de cómo queda")
        #expect(animation.values?.first as? Double == 800 && animation.values?.last as? Double == 0 && animation.duration == SheetTravel.duration)
    }
}

/// «Ahora suena» entera, en una ventana que no se ve: el reloj y el final de cada movimiento los pone la prueba.
@MainActor
@Suite("Ahora suena sube y baja", .alone)
struct NowPlayingMotionTests {
    @MainActor private final class Stage {
        let mounted: Mounted
        let root: RootModel
        var now: TimeInterval = 100
        var endings: [() -> Void] = []
        var motion: NowPlayingMotion { root.nowPlaying }

        init?(hasLyrics: Bool? = true) async {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, duration: 200, hasLyrics: hasLyrics), volume: 0.5)
            player.actions.showLyrics = {}
            player.actions.setVolume = { _ in }
            let previous = UIAutomation.root
            mounted = Mounted(RootView(source: EmptySource(), player: player), size: CGSize(width: 1000, height: 700), styleMask: [.titled, .closable, .fullSizeContentView], isAccessible: true)
            guard await mounted.until({ UIAutomation.root?.player === player && UIAutomation.root !== previous && UIAutomation.root?.nowPlaying.window != nil }), let root = UIAutomation.root else { return nil }
            self.root = root
            motion.movesUnseen = true
            motion.clock = { [unowned self] in now }
            motion.later = { [unowned self] _, action in endings.append(action) }
        }

        /// Coloca lo que ha cambiado y lo entrega.
        func deliver(until condition: () -> Bool = { true }) async -> Bool {
            let isPlaced = await mounted.until(condition)
            motion.commit()
            return isPlaced
        }

        var slide: CAKeyframeAnimation? { motion.sheet?.layer?.animation(forKey: NowPlayingMotion.key) as? CAKeyframeAnimation }
        /// A cuántos puntos de su sitio empieza y acaba.
        var path: (from: Double, to: Double)? {
            guard let values = slide?.values as? [NSNumber], let first = values.first, let last = values.last else { return nil }
            return (abs(first.doubleValue), abs(last.doubleValue))
        }
        var height: CGFloat { motion.sheet?.bounds.height ?? 0 }
        func isReachable(_ label: String) -> Bool { mounted.elements.contains { $0.label == label || $0.value == label } }
    }

    private let song = PlayerSpeech.song(title: "Uno", artist: "Alguien", album: nil)

    @Test func risesFromTheBottomAndThenCoversThePage() async throws {
        let stage = try #require(await Stage()), root = stage.root
        defer { stage.mounted.close() }
        root.openNowPlaying()
        #expect(root.isLyricsFullScreen && stage.motion.stage == .rising && !stage.motion.covers)
        #expect(await stage.deliver { stage.motion.sheet?.window != nil })
        #expect(stage.height == 700, "la ventana entera, con la barra de título")
        let path = try #require(stage.path)
        #expect(path.from == 700 && path.to == 0 && stage.slide?.fillMode == .both)
        #expect(stage.mounted.window.titlebarAccessoryViewControllers.allSatisfy { $0.view.frame.width == 0 }, "sus controles suben con ella: en la barra de título saldrían antes")
        #expect(await stage.mounted.until { stage.isReachable(song) }, "VoiceOver no espera a que llegue")
        #expect(stage.endings.count == 1)
        stage.endings[0]()
        #expect(stage.motion.covers)
        #expect(await stage.mounted.until { stage.mounted.window.titlebarAccessoryViewControllers.contains { $0.view.frame.width > 40 } }, "y al llegar pasan a la barra de título, que es donde se pueden pulsar")
    }

    /// El hueco que deja el panel en la barra correría el volumen: se va y vuelve en el mismo instante, sin esperar a SwiftUI.
    @Test func theRoomOfThePanelGoesAtOnce() async throws {
        let stage = try #require(await Stage()), root = stage.root
        defer { stage.mounted.close() }
        func room() -> CGFloat? { stage.mounted.window.titlebarAccessoryViewControllers.first { $0 is PanelTitlebarRoom.Accessory }?.view.frame.width }
        root.toggleQueue()
        #expect(await stage.mounted.until { room() ?? 0 > 200 })
        let width = room()
        root.openNowPlaying()
        #expect(await stage.deliver { stage.motion.sheet?.window != nil })
        #expect(room() == width, "la página sigue a la vista")
        stage.endings[0]()
        #expect(room() == 0)
        root.toggleLyricsFullScreen()
        #expect(room() == width)
    }

    @Test func leavesTheWayItCame() async throws {
        let stage = try #require(await Stage()), root = stage.root
        defer { stage.mounted.close() }
        root.openNowPlaying()
        #expect(await stage.deliver { stage.motion.sheet?.window != nil })
        stage.endings[0]()
        stage.now += 5
        root.escape()
        #expect(!root.isLyricsFullScreen && stage.motion.stage == .falling)
        #expect(await stage.deliver { !stage.motion.covers })
        let path = try #require(stage.path)
        #expect(path.from == 0 && path.to == 700 && stage.motion.sheet?.window != nil, "sigue pintada hasta que acaba de irse")
        #expect(stage.slide?.isRemovedOnCompletion == false, "si no, al acabar volvería a verse puesta un fotograma")
        #expect(stage.motion.sheet?.hitTest(CGPoint(x: 500, y: 300)) == nil, "los clics ya son de la página")
        #expect(await stage.mounted.until { stage.isReachable(L10n.nowPlaying.text) }, "y VoiceOver vuelve a estar en ella")
        #expect(root.player?.lyrics.isPresented == true)
        stage.endings[1]()
        #expect(stage.motion.stage == .closed && root.player?.lyrics.isPresented == false)
        #expect(await stage.mounted.until { stage.motion.sheet == nil })
    }

    /// SwiftUI puede repintar en el mismo aviso: tiene que encontrarse la etapa nueva, y no la que había.
    @Test func whoeverIsToldOfAStageAlreadyFindsIt() {
        final class Seen: @unchecked Sendable { var stages: [NowPlayingMotion.Stage] = [] }
        let motion = NowPlayingMotion(), seen = Seen()
        for isShown in [true, false] {
            withObservationTracking { _ = motion.covers } onChange: { MainActor.assumeIsolated { seen.stages.append(motion.stage) } }
            motion.show(isShown, reducesMotion: true) {}
        }
        #expect(seen.stages == [.open, .closed])
    }

    @Test func changingYourMindTurnsItAround() async throws {
        let stage = try #require(await Stage()), root = stage.root
        defer { stage.mounted.close() }
        root.toggleLyricsFullScreen()
        #expect(await stage.deliver { stage.motion.sheet?.window != nil })
        stage.now += 0.08
        let there = try #require(stage.motion.travel?.position(at: stage.now))
        #expect(there > 0.1 && there < 0.9)
        root.toggleLyricsFullScreen()
        #expect(await stage.deliver())
        let path = try #require(stage.path)
        #expect(abs(path.from - there * 700) < 0.01 && path.to == 700)
        // El final de la subida, que llega después, ya no vale.
        stage.endings[0]()
        #expect(stage.motion.stage == .falling)
        // Y otra vez arriba.
        stage.now += 0.05
        root.toggleLyricsFullScreen()
        #expect(await stage.deliver())
        #expect(try #require(stage.path).to == 0)
        stage.endings[1]()
        #expect(stage.motion.stage == .rising)
        stage.endings[2]()
        #expect(stage.motion.covers && root.isLyricsFullScreen)
    }

    /// With the mouse, on the way up: a button is pressed where it is seen, and not where it will end up.
    @Test func theMiniPlayerButtonWorksOnItsWayUpToo() async throws {
        let stage = try #require(await Stage()), root = stage.root, window = stage.mounted.window
        defer { stage.mounted.close() }
        func buttons() -> [RisingButton.Reader] { stage.mounted.views(RisingButton.Reader.self).sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX } }
        root.toggleLyricsFullScreen()
        #expect(await stage.deliver { buttons().count == 2 && buttons().allSatisfy { $0.bounds.width > 10 } })
        stage.now += 0.15
        let position = try #require(stage.motion.travel?.position(at: stage.now))
        let (close, mini) = (try #require(buttons().first), try #require(buttons().last))
        let places = [close, mini].map { $0.convert($0.bounds, to: nil).offsetBy(dx: 0, dy: -position * 700) }
        #expect(!places[0].intersects(places[1]))
        let seen = CGPoint(x: places[1].midX, y: places[1].midY)
        #expect(!close.takes(.leftMouseDown, at: seen, in: window), "each one only takes its own")
        #expect(mini.takes(.leftMouseDown, at: seen, in: window) && mini.takes(.leftMouseUp, at: seen, in: window))
        #expect(root.isLyricsFullScreen, "it does not close the sheet: the window goes as a whole")
    }

    /// Con el ratón, mientras sube: el botón se pulsa donde se ve, y no donde va a quedar.
    @Test func theCloseButtonWorksOnItsWayUp() async throws {
        let stage = try #require(await Stage()), root = stage.root, window = stage.mounted.window
        defer { stage.mounted.close() }
        func button() -> RisingButton.Reader? { stage.mounted.views(RisingButton.Reader.self).min { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX } }
        func open() async throws -> (RisingButton.Reader, CGPoint) {
            root.toggleLyricsFullScreen()
            #expect(await stage.deliver { button().map { $0.bounds.width > 10 } ?? false })
            let button = try #require(button()), place = button.convert(button.bounds, to: nil)
            return (button, CGPoint(x: place.midX, y: place.midY))
        }
        var (close, rest) = try await open()
        #expect(rest.y > 660, "arriba del todo")
        stage.now += 0.15
        let position = try #require(stage.motion.travel?.position(at: stage.now)), seen = CGPoint(x: rest.x, y: rest.y - position * 700)
        #expect(position * 700 > 60)
        #expect(!close.takes(.leftMouseDown, at: rest, in: window), "ahí aún se ve la página")
        #expect(close.takes(.leftMouseDown, at: seen, in: window) && root.isLyricsFullScreen)
        #expect(close.takes(.leftMouseUp, at: seen, in: window))
        #expect(!root.isLyricsFullScreen && stage.motion.stage == .falling, "da la vuelta")
        #expect(await stage.deliver())
        #expect(abs(try #require(stage.path).from - position * 700) < 0.01, "desde donde está")
        #expect(!close.takes(.leftMouseDown, at: rest, in: window), "bajando manda la página")
        stage.endings[1]()
        #expect(await stage.mounted.until { button() == nil })
        // Se pulsa casi arriba y se suelta ya arriba.
        (close, rest) = try await open()
        stage.now += 0.55
        #expect(close.takes(.leftMouseDown, at: rest, in: window))
        stage.endings[2]()
        #expect(await stage.mounted.until { button() == nil })
        #expect(close.takes(.leftMouseUp, at: rest, in: window) && !root.isLyricsFullScreen)
        #expect(!close.takes(.leftMouseUp, at: rest, in: window))
    }

    @Test func withReduceMotionItOnlyFades() async throws {
        let stage = try #require(await Stage()), root = stage.root
        defer { stage.mounted.close() }
        root.reducesMotion = true
        let window = try #require(stage.mounted.window.contentView?.superview?.layer)
        for isOpen in [true, false] {
            root.toggleLyricsFullScreen()
            #expect(stage.motion.stage == (isOpen ? .open : .closed) && (stage.motion.toolbar?.isHidden ?? isOpen) == isOpen)
            #expect(await stage.deliver { (stage.motion.sheet?.window != nil) == isOpen })
            #expect(stage.slide == nil && stage.endings.isEmpty)
            let fade = window.animation(forKey: kCATransition) as? CATransition
            #expect(fade?.type == .fade && fade?.fillMode == .both)
            window.removeAllAnimations()
        }
        #expect(root.player?.lyrics.isPresented == false)
    }

    /// La barra de herramientas está por encima de la hoja: se recorta por donde va pasando.
    @Test func thePageButtonsAreCoveredAsItPasses() async throws {
        let stage = try #require(await Stage()), root = stage.root
        defer { stage.mounted.close() }
        #expect(await stage.mounted.until { stage.motion.toolbar != nil })
        let view = try #require(stage.motion.toolbar), toolbar = try #require(view.layer)
        root.openNowPlaying()
        #expect(await stage.deliver { stage.motion.sheet?.window != nil })
        let bounds = try #require((toolbar.animation(forKey: NowPlayingMotion.key + ".bounds") as? CAKeyframeAnimation)?.values as? [CGRect])
        #expect(bounds.first?.height == toolbar.bounds.height && bounds.last?.height == 0 && view.clipsToBounds)
        #expect(!view.isHidden)
        stage.endings[0]()
        #expect(view.isHidden && !stage.motion.removesPageButtons, "tapada, no la alcanza nadie; y sigue montada")
        root.escape()
        #expect(!view.isHidden)
        #expect(await stage.deliver())
        let back = try #require((toolbar.animation(forKey: NowPlayingMotion.key + ".bounds") as? CAKeyframeAnimation)?.values as? [CGRect])
        #expect(back.first?.height == 0 && back.last?.height == toolbar.bounds.height)
        stage.endings[1]()
        #expect(toolbar.animationKeys()?.contains { $0.hasPrefix(NowPlayingMotion.key) } != true && !view.clipsToBounds, "y luego se queda como estaba")
    }

    enum Ending: CaseIterable { case closed, windowClosed }

    /// Minimised, nothing moves and nothing is delivered: what was left on the toolbar when it opened has to go anyway.
    @Test(arguments: Ending.allCases) func closedUnseenItLeavesTheToolbarWhole(_ ending: Ending) async throws {
        let stage = try #require(await Stage()), root = stage.root
        defer { stage.mounted.close() }
        #expect(await stage.mounted.until { stage.motion.toolbar != nil })
        let view = try #require(stage.motion.toolbar), toolbar = try #require(view.layer)
        root.openNowPlaying()
        #expect(await stage.deliver { stage.motion.sheet?.window != nil })
        stage.endings[0]()
        #expect(view.isHidden && view.clipsToBounds && toolbar.animation(forKey: NowPlayingMotion.key + ".bounds") != nil)
        stage.motion.movesUnseen = false
        switch ending {
        case .closed: root.escape()
        case .windowClosed: stage.motion.reset()
        }
        #expect(stage.motion.stage == .closed && !view.isHidden)
        #expect(toolbar.animationKeys()?.contains { $0.hasPrefix(NowPlayingMotion.key) } != true && !view.clipsToBounds, "drawn with no height, its buttons could not be seen")
    }

    @Test(arguments: [true, false, nil] as [Bool?]) func theCoverOpensItWithWhatTheSongHas(hasLyrics: Bool?) async throws {
        let stage = try #require(await Stage(hasLyrics: hasLyrics)), root = stage.root
        defer { stage.mounted.close() }
        #expect(await stage.mounted.until { stage.mounted.element(L10n.nowPlaying.text)?.isEnabled == true })
        #expect(!stage.isReachable(L10n.miniPlayer.text))
        stage.mounted.element(L10n.nowPlaying.text)?.press()
        #expect(root.isLyricsFullScreen && root.fullScreenPanel == (hasLyrics == false ? .queue : .lyrics))
    }

    @Test func withoutASongTheCoverDoesNothing() async throws {
        let stage = try #require(await Stage()), root = stage.root
        defer { stage.mounted.close() }
        root.player?.nowPlaying = nil
        #expect(await stage.mounted.until { stage.mounted.element(L10n.nowPlaying.text)?.isEnabled != true })
        stage.mounted.element(L10n.nowPlaying.text)?.press()
        root.openNowPlaying()
        #expect(!root.isLyricsFullScreen && stage.motion.stage == .closed)
    }

    /// Pasar el ratón por la carátula no repinta la cápsula ni mueve nada.
    @Test func hoveringTheCoverOnlyRepaintsTheCover() async throws {
        let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, duration: 200))
        let root = RootModel(source: EmptySource(), initialRoute: .home, player: player, isDebugPanelVisible: false)
        let mounted = Mounted(PlayerBarView(player: player, root: root), size: CGSize(width: 700, height: 52), isAccessible: true)
        defer { mounted.close() }
        #expect(await mounted.until { mounted.element(L10n.nowPlaying.text) != nil })
        await mounted.settle()
        let cover = try #require(mounted.element(L10n.nowPlaying.text)).frame, frames = mounted.elements.map(\.frame)
        #expect(cover.width == NowPlayingCover.side && cover.height == NowPlayingCover.side)
        BodyCount.reset()
        let place = mounted.window.convertPoint(fromScreen: CGPoint(x: cover.midX, y: cover.midY))
        #expect(mounted.point(at: place) > 0)
        #expect(await mounted.until { (BodyCount.counts["NowPlayingCover"] ?? 0) > 0 })
        for other in ["PlayingSong", "PlayerBarView", "TransportControls", "PanelControls"] { #expect(BodyCount.counts[other] == nil, "\(other)") }
        #expect(mounted.elements.map(\.frame) == frames)
    }

    /// El símbolo blanco se distingue aunque la carátula sea blanca: 3 a 1, lo que se pide a un gráfico.
    @Test func theHintIsSeenOverAWhiteCover() {
        let white = BackdropColor(red: 1, green: 1, blue: 1)
        #expect(BackdropColor.contrast(1, white.faded(to: 1 - CoverHint.veil).luminance) >= 3)
        #expect(NSImage(systemSymbolName: NowPlayingCover.symbol, accessibilityDescription: nil) != nil)
    }
}
