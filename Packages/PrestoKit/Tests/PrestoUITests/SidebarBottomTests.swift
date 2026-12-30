import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

extension MountedTests {
    @MainActor struct SidebarBottomTests {
        /// En la ventana mínima, con más filas de las que caben. Al final del desplazamiento, la última tiene que
        /// verse entera por encima de la cuenta, también con el nombre de la cuenta en varias líneas.
        @Test(arguments: [1, 1.5, 2] as [CGFloat], ["Laura", "Laura Ejemplo de Apellido Larguísimo y Compuesto"])
        func theLastRowClearsTheAccount(_ textScale: CGFloat, name: String) async throws {
            let source = RecordingSource()
            source.sidebar = SidebarContents(
                playlists: (0..<20).map { SidebarPlaylist(id: "p.\($0)", name: "Una playlist con el nombre bastante largo \($0)", route: .playlist(id: "p.\($0)", library: true)) },
                pins: [], account: SidebarAccount(name: name)
            )
            let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            let size = CGSize(width: SidebarRowSize.medium.columnWidth, height: 480)
            let mounted = Mounted(SidebarView(root: root).environment(root).environment(\.textScale, textScale), size: size, isAccessible: true)
            defer { mounted.close() }
            await mounted.settle(10)
            let table = try #require(mounted.views(NSTableView.self).first), scroll = try #require(table.enclosingScrollView)
            let last = table.numberOfRows - 1
            #expect(last > 30)
            for _ in 0..<5 {
                scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(CGRect(origin: CGPoint(x: scroll.contentView.bounds.minX, y: 1e6), size: scroll.contentView.bounds.size)).origin)
                scroll.reflectScrolledClipView(scroll.contentView)
                await mounted.settle(3)
            }
            let row = table.convert(table.rect(ofRow: last), to: nil)
            // En la ventana, desde abajo.
            let account = try #require(mounted.elements.first { $0.role == "AXButton" && $0.label == name })
            let covered = try #require(account.object.value(forKey: "accessibilityFrame") as? NSValue).rectValue.maxY - mounted.window.frame.minY
            #expect(row.minY >= covered, "la fila acaba en \(row.minY) y la cuenta llega hasta \(covered)")
            #expect(row.maxY < size.height, "entera")
        }
    }
}
