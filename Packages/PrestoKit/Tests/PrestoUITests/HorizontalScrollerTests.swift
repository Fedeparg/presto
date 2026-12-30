import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
private final class Source: PageSource {
    func cachedState(for route: Route) -> PageState? { nil }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
}

/// Una estantería de veinte tarjetas en una página que empieza debajo de una barra lateral.
@MainActor
private final class Rig {
    static let sidebar: CGFloat = 208, width: CGFloat = 1000
    let page: PageModel
    private let root: RootModel
    private let window: NSWindow

    init() {
        _ = NSApplication.shared
        let source = Source()
        root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        page = PageModel(route: .home, source: source)
        page.viewportWidth = Self.width
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: Self.sidebar + Self.width, height: 400), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
    }

    /// Como al volver atrás: la vista es otra, y la página, la misma.
    func mount() async {
        window.contentView = nil
        let shelf = Shelf(id: "fila", title: "Fila", items: (0..<20).map { MediaCard(id: "\($0)", title: "Disco \($0)", route: .album(id: "\($0)", library: false)) })
        let view = ShelfView(shelf: shelf, page: page)
            .safeAreaPadding(.leading, Self.sidebar)
            .environment(\.pageLayout, PageLayout(width: Self.width))
            .environment(root)
        window.contentView = NSHostingView(rootView: view)
        await settle()
    }

    func settle() async {
        for _ in 0..<10 {
            window.contentView?.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    var saved: CGFloat? { page.shelfOffsets["fila"] }

    private var scroll: NSScrollView? {
        func find(_ view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(find).first }
        return window.contentView.flatMap(find)
    }

    /// Puntos desplazados desde el principio, medidos en la vista del sistema.
    var scrolled: CGFloat? { scroll.map { $0.contentView.bounds.origin.x + Self.sidebar } }

    func scroll(to offset: CGFloat) async {
        guard let scroll else { return }
        scroll.contentView.scroll(to: CGPoint(x: offset - Self.sidebar, y: scroll.contentView.bounds.origin.y))
        scroll.reflectScrolledClipView(scroll.contentView)
        await settle()
    }

    func close() { window.contentView = nil }
}

@MainActor
@Suite("Desplazamiento horizontal", .serialized)
struct HorizontalScrollerTests {
    /// La posición se cuenta desde el principio de la fila, no desde el borde de la ventana: con la barra
    /// lateral encima son 208 puntos de diferencia, y se perdían al volver.
    @Test(arguments: [150, 500] as [CGFloat]) func alVolverAtrásSigueDondeEstaba(_ offset: CGFloat) async {
        let rig = Rig()
        defer { rig.close() }
        await rig.mount()
        #expect(rig.scrolled == 0 && rig.saved ?? 0 == 0, "al principio no se ha desplazado nada")
        await rig.scroll(to: offset)
        #expect(rig.saved == offset)
        for _ in 0..<2 {
            await rig.mount()
            #expect(rig.scrolled == offset && rig.saved == offset)
        }
    }
}
