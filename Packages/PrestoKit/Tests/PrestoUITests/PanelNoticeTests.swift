import SwiftUI
import Testing
@testable import PrestoUI

/// `@Observable` avisa antes de guardar, y SwiftUI, si tiene otra transacción pendiente, repinta en ese mismo aviso. Aquí se le
/// deja una a propósito: nada de la ventana puede quedarse con el panel de antes.
@MainActor @Suite(.alone) struct PanelNoticeTests {
    enum Step { case queue, lyrics, fullScreen }

    @Test(arguments: [[Step.lyrics, .lyrics, .queue, .lyrics, .queue, .queue], [.lyrics, .fullScreen, .fullScreen, .lyrics]])
    func everythingFindsThePanelAsItIs(_ steps: [Step]) async throws {
        let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, duration: 200), volume: 0.5)
        player.actions.showLyrics = {}
        let mounted = Mounted(RootView(source: EmptySource(), player: player).defaultAppStorage(.temporary()), size: CGSize(width: 1100, height: 700), styleMask: [.titled, .closable, .fullSizeContentView])
        defer {
            mounted.close()
            mounted.window.close()
        }
        mounted.orderUnseen()
        #expect(await mounted.until { UIAutomation.root?.player === player })
        let root = try #require(UIAutomation.root)
        await mounted.settle(20)
        var room: CGFloat? { mounted.window.titlebarAccessoryViewControllers.first { $0 is PanelTitlebarRoom.Accessory }?.view.frame.width }
        var isColumnOpen: Bool { mounted.views(NSSplitView.self).last?.arrangedSubviews.last?.isHidden == false }
        for (n, step) in steps.enumerated() {
            withAnimation {
                player.volume = Double(n) / 10
                root.windowWidth += 0.5
            }
            switch step {
            case .queue: root.toggleQueue()
            case .lyrics: root.toggleLyrics()
            case .fullScreen: root.toggleLyricsFullScreen()
            }
            let width = root.isPanelVisible && !root.isLyricsFullScreen ? root.panelWidth(textScale: 1) : 0
            #expect(await mounted.until { room == width && isColumnOpen == root.isPanelVisible && !root.nowPlaying.isMoving }, "\(n): \(step), hueco \(room ?? -1)")
        }
    }
}
