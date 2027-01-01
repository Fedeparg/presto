import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// «Ahora suena» en su propia ventana, al lado de la principal.
@MainActor
@Suite("Ahora suena en otra ventana", .alone)
struct NowPlayingWindowTests {
    private final class Asked { var shown = 0, hidden = 0 }

    private func player(hasLyrics: Bool? = true, _ asked: Asked = Asked()) -> PlayerBarModel {
        PlayerBarModel(
            nowPlaying: NowPlaying(id: "1", trackIDs: ["1"], title: "Uno", artist: "Alguien", isPlaying: false, duration: 200, hasLyrics: hasLyrics), volume: 0.5,
            actions: PlayerBarActions(showLyrics: { asked.shown += 1 }, hideLyrics: { asked.hidden += 1 })
        )
    }

    private func main(_ player: PlayerBarModel, _ source: any PageSource = EmptySource()) -> RootModel {
        RootModel(source: source, initialRoute: .home, player: player, isDebugPanelVisible: false)
    }

    @Test func eachWindowChoosesWhatItShows() {
        let player = player(), root = main(player), window = NowPlayingWindowModel(player: player) { root }
        #expect(window.host.fullScreenPanel == .lyrics)
        window.host.fullScreenPanel = .queue
        #expect(root.fullScreenPanel == .lyrics && !root.isLyricsFullScreen && !root.isPanelVisible, "la principal se queda como está")
        root.openNowPlaying()
        #expect(root.fullScreenPanel == .lyrics && window.host.fullScreenPanel == .queue)
        let other = self.player(hasLyrics: false)
        #expect(NowPlayingWindowModel(player: other) { nil }.host.fullScreenPanel == .queue)
    }

    /// Hay una sola letra, y la cierra la última que la enseña: ni se pierde ni se pide dos veces.
    @Test func closingOneLeavesTheLyricsToTheOthers() {
        let asked = Asked(), player = player(asked), root = main(player)
        let window = NowPlayingWindowModel(player: player) { root }, mini = MiniPlayerModel(player: player, songs: { root })
        root.toggleLyrics()
        mini.toggle(.lyrics)
        root.toggleLyrics()
        #expect(player.lyrics.isPresented)
        mini.close()
        #expect(player.lyrics.isPresented)
        root.toggleLyrics()
        window.close()
        #expect(player.lyrics.isPresented && asked.shown == 1 && asked.hidden == 0)
        root.stop()
        #expect(!player.lyrics.isPresented && asked.hidden == 1)
    }

    @Test func closedItIsReleased() {
        let presence = NowPlayingPresence(), player = player()
        var opened = 0
        presence.open(player: player) { opened += 1 }
        weak var model = presence.model
        presence.openMainWindow?()
        // Otro ⌘ clic trae la que hay.
        presence.open(player: player) {}
        #expect(model != nil && presence.model === model && opened == 1 && player.lyrics.isPresented)
        presence.close()
        #expect(model == nil && presence.openMainWindow == nil && !player.lyrics.isPresented)
    }

    @Test func itHasTheSongTheControlsAndTheLyrics() async {
        let player = player(), root = main(player, RecordingSource()), model = NowPlayingWindowModel(player: player) { root }
        let mounted = Mounted(NowPlayingWindowView(model: model), size: CGSize(width: 1000, height: 640), styleMask: [.titled, .closable, .fullSizeContentView], isAccessible: true)
        defer { mounted.close() }
        func isThere(_ text: String) -> Bool { mounted.elements.contains { $0.label == text || $0.value == text } }
        #expect(await mounted.until { isThere(PlayerSpeech.song(title: "Uno", artist: "Alguien", album: nil)) })
        for label in [L10n.play, .shuffle, .playbackPosition, .lyrics, .queue, .more] { #expect(isThere(label.text), "\(label)") }
        #expect(!isThere(L10n.closeFullScreen.text) && !isThere(L10n.switchToMiniPlayer.text), "se cierra con sus botones")
        mounted.element(L10n.queue.text)?.press()
        #expect(model.host.fullScreenPanel == .queue && root.fullScreenPanel == .lyrics && !root.isQueueVisible)
    }

    /// SwiftUI guarda los cierres de una ventana cerrada: nada de dentro puede llevarse su estado.
    @Test func closedNothingOfItsViewsKeepsItsState() async {
        let presence = NowPlayingPresence(), player = player()
        presence.open(player: player) {}
        weak var model = presence.model
        weak var host = presence.model?.host
        let mounted = Mounted(Opened(presence: presence), size: CGSize(width: 1000, height: 640), isAccessible: true)
        defer { mounted.close() }
        #expect(await mounted.until { mounted.element(L10n.playbackPosition.text) != nil })
        host?.fullScreenPanel = .queue
        await mounted.settle()
        presence.close()
        #expect(await mounted.until { model == nil && host == nil })
    }

    private struct Opened: View {
        let presence: NowPlayingPresence

        var body: some View {
            ZStack { if let model = presence.model { NowPlayingWindowView(model: model) } }
        }
    }

    // MARK: ⌘ sobre la carátula

    private func cover(_ player: PlayerBarModel) -> Mounted {
        Mounted(PlayerBarView(player: player, root: main(player)), size: CGSize(width: 700, height: 52), isAccessible: true)
    }

    /// Solo mira el teclado con el ratón encima, y lo que dice cambia sin moverlo.
    @Test func commandChangesWhatTheCoverSays() async throws {
        let mounted = cover(player())
        defer { mounted.close() }
        #expect(await mounted.until { mounted.element(L10n.nowPlaying.text) != nil })
        func reader() -> CommandKeyReader.Reader? { mounted.views(CommandKeyReader.Reader.self).first }
        func hint() -> String { mounted.element(L10n.nowPlaying.text)?.hint ?? "" }
        #expect(reader() == nil)
        let frame = try #require(mounted.element(L10n.nowPlaying.text)).frame
        let place = mounted.window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY))
        #expect(mounted.point(at: place) > 0)
        #expect(await mounted.until { reader()?.isWatching == true })
        let keys = try #require(reader())
        keys.read(.command)
        #expect(await mounted.until { hint() == L10n.openInNewWindow.text })
        keys.read([])
        #expect(await mounted.until { hint() != L10n.openInNewWindow.text })
        keys.read(.command)
        mounted.mouse(.mouseExited, x: place.x, y: 52 - place.y)
        #expect(await mounted.until { reader() == nil && !keys.isWatching && hint() != L10n.openInNewWindow.text })
    }

    @Test func commandClickIsForTheWindow() {
        func click(_ flags: NSEvent.ModifierFlags) -> NSEvent? {
            NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
        }
        #expect(NowPlayingCover.opensWindow(click(.command)) && !NowPlayingCover.opensWindow(click([])) && !NowPlayingCover.opensWindow(nil))
        for symbol in [NowPlayingCover.symbol, NowPlayingCover.windowSymbol] { #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil) }
    }

    /// Sin ratón no hay ⌘ que valga: con VoiceOver es una acción.
    @Test func voiceOverCanOpenTheWindow() async {
        let player = player(), mounted = cover(player)
        defer { mounted.close() }
        #expect(await mounted.until { mounted.element(L10n.nowPlaying.text)?.actions.contains { $0.name == L10n.openInNewWindow.text } == true })
        player.nowPlaying = nil
        #expect(await mounted.until { mounted.element(L10n.nowPlaying.text)?.isEnabled != true })
    }
}
