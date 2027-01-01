import AppKit
import PrestoUI

/// Lo de la página en la barra de herramientas acaba donde la página: el panel llega limpio hasta arriba. `PRESTO_SELFTEST_ONLY=toolbar`.
@MainActor
enum ToolbarSelfTest {
    static func run() async {
        UIAutomation.isWindowVisible = true
        UIAutomation.isAppActive = true
        PreviewPlayer.shared.prepare(environment: ["PRESTO_PLAYER": "paused"])
        let frame = SelfTest.window.frame
        for width in [frame.width, 1000, 760] {
            SelfTest.window.setFrame(NSRect(origin: frame.origin, size: CGSize(width: width, height: frame.height)), display: true)
            for (name, route) in [("un álbum", Route.album(id: "3", library: false)), ("Canciones", .librarySongs), ("Buscar", .search)] {
                UIAutomation.open(route)
                await SelfTest.pause(1500)
                let before = items
                for (panel, toggle) in [("la letra", UIAutomation.toggleLyrics), ("la cola", UIAutomation.toggleQueue)] {
                    toggle()
                    await SelfTest.pause(900)
                    let edge = SelfTest.window.contentView!.bounds.width - 270, shown = items
                    let last = shown.map(\.maxX).max() ?? 0
                    SelfTest.check("a \(Int(width)), en \(name), la barra acaba antes que \(panel) (\(shown.map { "\(Int($0.minX))…\(Int($0.maxX))" }), panel en \(Int(edge)))", last > 0 && last <= edge)
                    SelfTest.shot("barra-\(Int(width))-\(name)-\(panel)")
                    toggle()
                    await SelfTest.pause(900)
                }
                SelfTest.check("y al cerrarlos vuelve a su sitio (\(items.map { Int($0.maxX) }))", items == before)
            }
        }
        SelfTest.window.setFrame(frame, display: true)
    }

    /// Dónde está lo que se ve, en la ventana.
    private static var items: [CGRect] {
        (SelfTest.window.toolbar?.items ?? []).filter(\.isVisible).compactMap { item in
            (item.view ?? (item as? NSSearchToolbarItem)?.searchField).flatMap { $0.window == nil ? nil : $0.convert($0.bounds, to: nil) }
        }
    }
}
