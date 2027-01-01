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
                let fields = (SelfTest.window.toolbar?.items ?? []).compactMap { $0 as? NSSearchToolbarItem }.map(\.searchField.frame.width)
                // En Buscar no hay: el campo está en la página.
                if name != "Buscar" { SelfTest.check("a \(Int(width)), en \(name), el campo mide como en Música (\(fields))", fields.count == 1 && (fields[0] == 217 || width < 1000 && fields[0] < 217)) }
                for (panel, toggle) in [("la letra", UIAutomation.toggleLyrics), ("la cola", UIAutomation.toggleQueue)] {
                    toggle()
                    await SelfTest.pause(900)
                    let edge = SelfTest.window.contentView!.bounds.width - 270, shown = items
                    let last = shown.map(\.maxX).max() ?? 0
                    SelfTest.check("a \(Int(width)), en \(name), la barra acaba antes que \(panel) (\(shown.map { "\(Int($0.minX))…\(Int($0.maxX))" }), panel en \(Int(edge)))", last > 0 && last <= edge)
                    // Arriba a la derecha del panel está el botón de ampliar la letra, y a pantalla completa, el volumen.
                    let under = covering(CGPoint(x: edge + 240, y: SelfTest.window.contentView!.bounds.height - 26))
                    SelfTest.check("y lo de arriba de \(panel) se puede pulsar (\(under.first ?? "-"))", !under.isEmpty && !under.contains { $0.contains("Titlebar") || $0.contains("Toolbar") })
                    SelfTest.shot("barra-\(Int(width))-\(name)-\(panel)")
                    toggle()
                    await SelfTest.pause(900)
                }
                SelfTest.check("y al cerrarlos vuelve a su sitio (\(items.map { Int($0.maxX) }))", items == before)
            }
        }
        SelfTest.window.setFrame(frame, display: true)
        await volume()
    }

    /// El volumen de la letra a pantalla completa queda a la altura de la barra: abierta desde el panel y sin él.
    private static func volume() async {
        let model = PreviewPlayer.shared.model
        for hasPanel in [true, false] {
            if hasPanel { UIAutomation.toggleLyrics() }
            await SelfTest.pause(900)
            UIAutomation.toggleLyricsFullScreen()
            await SelfTest.pause(1200)
            let before = model.volume ?? -1
            SelfTest.click(x: 1190, y: 26)
            await SelfTest.pause(300)
            let after = model.volume ?? -1
            SelfTest.check("a pantalla completa \(hasPanel ? "desde el panel" : "sin panel"), el volumen se cambia (\(before) → \(after))", UIAutomation.isLyricsFullScreen && before != after)
            SelfTest.shot("volumen-\(hasPanel ? "panel" : "sin")")
            model.volume = before
            UIAutomation.toggleLyricsFullScreen()
            await SelfTest.pause(900)
            if hasPanel { UIAutomation.toggleLyrics() }
        }
    }

    /// La vista que recibiría un clic ahí, y las que la contienen.
    private static func covering(_ point: CGPoint) -> [String] {
        var view = SelfTest.window.contentView?.superview?.hitTest(point), names: [String] = []
        while let current = view {
            names.append(String(describing: type(of: current)))
            view = current.superview
        }
        return names
    }

    /// Dónde está lo que se ve, en la ventana.
    private static var items: [CGRect] {
        (SelfTest.window.toolbar?.items ?? []).filter(\.isVisible).compactMap { item in
            (item.view ?? (item as? NSSearchToolbarItem)?.searchField).flatMap { $0.window == nil ? nil : $0.convert($0.bounds, to: nil) }
        }
    }
}
