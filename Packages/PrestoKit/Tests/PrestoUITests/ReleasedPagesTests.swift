import CoreGraphics
import Testing
@testable import PrestoUI

/// Cuánto se guarda de lo que no se ve: las páginas lejanas del historial y el ancho de los paneles.
@MainActor
struct ReleasedPagesTests {
    private let songs = PageContent.tracks(title: "Lista", [TrackRow(id: "1", title: "Canción", artist: "Ana")])

    private func model() -> RootModel {
        RootModel(source: EmptySource(songs), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
    }

    @Test("Las páginas a más de seis pasos de la que se ve sueltan su contenido, hacia atrás y hacia delante")
    func oldPagesAreReleased() {
        let root = model()
        root.start()
        for index in 0..<8 { root.open(.album(id: "\(index)", library: false)) }
        func kept() -> [Bool] { root.navigation.entries.map { root.page(for: $0).state.content != nil } }
        #expect(kept() == [false, false] + Array(repeating: true, count: 7))

        // Cada vuelta atrás vuelve a montar las que quedan cerca y suelta las del otro extremo.
        for _ in 0..<8 { root.goBack() }
        #expect(kept() == Array(repeating: true, count: 7) + [false, false])
    }

    @Test("Los paneles se ensanchan con el texto, sin pasar del 40 % de lo que deja la barra lateral", arguments: [
        // Texto, ancho de la ventana y ancho esperado.
        (CGFloat(1), CGFloat(2000), CGFloat(270)),
        (0.8, 2000, 270),
        (1.5, 2000, 405),
        (3, 2000, 720),
        (2, 1000, 320),
        (2, 600, 270),
    ])
    func panelWidth(textScale: CGFloat, windowWidth: CGFloat, width: CGFloat) {
        let root = model()
        (root.windowWidth, root.sidebarWidth) = (windowWidth, 200)
        #expect(root.panelWidth(textScale: textScale) == width)
    }
}
