import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

@Suite("Foco de las listas de canciones")
struct ListFocusTests {
    /// Veces que se pide el foco al pasar por estas selecciones, empezando sin él.
    private func requests(_ selections: [Int?]) -> Int {
        var isFocused = false, requests = 0
        for selection in selections {
            ListFocus.follow(selection: selection, isFocused: isFocused) {
                isFocused = true
                requests += 1
            }
        }
        return requests
    }

    @Test func seleccionarLoPideUnaVezYNoLoRepite() {
        #expect(requests([0]) == 1)
        #expect(requests([0, 1, 2, nil, 2]) == 1, "pedirlo otra vez con el foco puesto lo suelta y lo recupera")
    }

    @Test func sinSelecciónNoSePide() { #expect(requests([nil, nil]) == 0) }
}

/// Los colores de lo elegido: los del sistema, y apagados cuando las teclas no van a la lista.
@MainActor
@Suite("Colores de la selección", .alone)
struct SelectionInkTests {
    private func color(_ ink: some ShapeStyle, isEmphasized: Bool, isSelected: Bool = true) throws -> NSColor {
        let view = Rectangle().fill(ink).frame(width: 4, height: 4).background(.white)
            .environment(\.isSelectionEmphasized, isEmphasized).environment(\.isRowSelected, isSelected).environment(\.colorScheme, .light)
        let image = try #require(ImageRenderer(content: view).cgImage)
        return try #require(NSBitmapImageRep(cgImage: image).colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB))
    }

    private func distance(_ one: NSColor, _ other: NSColor) -> CGFloat {
        max(abs(one.redComponent - other.redComponent), abs(one.greenComponent - other.greenComponent), abs(one.blueComponent - other.blueComponent))
    }

    @Test func sinElTecladoSeApaga() throws {
        let on = try color(SelectionInk.fill, isEmphasized: true), off = try color(SelectionInk.fill, isEmphasized: false)
        #expect(distance(on, try color(Color(nsColor: .selectedContentBackgroundColor), isEmphasized: true)) < 0.02)
        #expect(distance(off, try color(Color(nsColor: .unemphasizedSelectedContentBackgroundColor), isEmphasized: true)) < 0.02)
        #expect(distance(on, off) > 0.2)
    }

    /// Blanco sobre el de énfasis; el de siempre sobre el apagado, que en claro es casi blanco.
    @Test func elTextoVaConElFondo() throws {
        #expect(try color(RowInk.main, isEmphasized: true).brightnessComponent > 0.95)
        #expect(try color(RowInk.main, isEmphasized: false).brightnessComponent < 0.3)
        #expect(try color(RowInk.main, isEmphasized: true, isSelected: false).brightnessComponent < 0.3)
        #expect(try distance(color(RowInk.detail, isEmphasized: true, isSelected: false), color(Color.primary, isEmphasized: true)) > 0.1, "el artista, más suave")
    }

    /// Las líneas centradas de la cabecera.
    @Test func cadaLíneaSeCentra() {
        let sizes = [60, 30, 50].map { CGSize(width: $0, height: 10) }
        var origins = WordFlow.origins(sizes: sizes, isGlued: [false, false, false], width: 100)
        WordFlow.center(&origins, sizes: sizes, width: 100)
        #expect(origins == [CGPoint(x: 5, y: 0), CGPoint(x: 65, y: 0), CGPoint(x: 25, y: 10)])
    }
}
