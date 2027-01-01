import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

private typealias Source = EmptySource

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

    /// Lo que mide la vista que corta.
    var rowHeight: CGFloat? { scroll?.frame.height }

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

    /// El aro del foco y la sombra de una tarjeta se salen de ella, y la vista del sistema corta lo que se sale de la fila.
    @Test("La fila de tarjetas deja sitio por arriba y por abajo, sin ocuparlo en la página")
    func theRowLeavesRoomForTheFocusRing() async throws {
        let rig = Rig()
        defer { rig.close() }
        await rig.mount()
        let card = MediaCardView.height(side: PageLayout(width: Rig.width).cardSide, textScale: 1)
        let row = try #require(rig.rowHeight)
        #expect(row == card + 20, "\(row) para \(card)")
        func height(overhang: CGFloat) -> CGFloat {
            NSHostingView(rootView: HorizontalScroller(id: "otra", page: rig.page, step: 100, visible: 3, height: 100, overhang: overhang) { Color.red.frame(width: 900, height: 100) }).fittingSize.height
        }
        #expect(height(overhang: 10) == 100 && height(overhang: 0) == 100)
    }
}
