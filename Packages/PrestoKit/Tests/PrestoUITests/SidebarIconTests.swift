import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Con la ventana activa y el foco en la barra lateral, el sistema pinta la fila elegida con el color de
/// énfasis. Un icono siempre de ese color no se vería.
@MainActor
@Suite("Icono de la fila elegida en la barra lateral", .serialized)
struct SidebarIconTests {
    /// Qué parte del hueco del icono de la fila elegida no es del color del fondo de la fila.
    private func ink(isEmphasized: Bool) async throws -> (visible: Double, white: Double) {
        let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        let view = NSHostingView(rootView: SidebarView(root: root).environment(root).environment(\.appearsActive, true))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 260, height: 600), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = view
        defer { window.contentView = nil }
        func settle() async {
            for _ in 0..<10 {
                view.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        await settle()
        func table(in view: NSView) -> NSTableView? { (view as? NSTableView) ?? view.subviews.lazy.compactMap(table).first }
        let list = try #require(table(in: view))
        let row = try #require(list.rowView(atRow: list.selectedRow, makeIfNecessary: false))
        // Lo que hace el sistema al dar el foco a la lista, que exigiría poner la ventana delante.
        row.isEmphasized = isEmphasized
        await settle()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width, frame = view.convert(row.bounds, from: row)
        func color(_ x: CGFloat, _ y: CGFloat) -> NSColor? { bitmap.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB) }
        let top = view.isFlipped ? frame.minY : view.bounds.height - frame.maxY
        // Entre el borde de la fila y el icono solo hay fondo.
        let fill = try #require(color(22, top + frame.height / 2))
        var visible = 0.0, white = 0.0, all = 0.0
        for x in stride(from: 28.0, to: 52, by: 0.5) {
            for y in stride(from: top + 6, to: top + frame.height - 6, by: 0.5) {
                guard let pixel = color(x, y) else { continue }
                all += 1
                if abs(pixel.redComponent - fill.redComponent) + abs(pixel.greenComponent - fill.greenComponent) + abs(pixel.blueComponent - fill.blueComponent) > 0.3 { visible += 1 }
                if min(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) > 0.9 { white += 1 }
            }
        }
        return (visible / all, white / all)
    }

    @Test func conElFocoSeVeEnBlanco() async throws {
        let ink = try await ink(isEmphasized: true)
        #expect(ink.visible > 0.1 && ink.white > 0.05, "se ve \(ink.visible), en blanco \(ink.white)")
    }

    /// Sin el foco, el fondo es neutro y el icono sigue siendo del color de énfasis.
    @Test func sinElFocoNoEsBlanco() async throws {
        let ink = try await ink(isEmphasized: false)
        #expect(ink.visible > 0.1 && ink.white == 0, "se ve \(ink.visible), en blanco \(ink.white)")
    }
}
