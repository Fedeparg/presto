import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// El ratón encima mientras la página se mueve por debajo.
@MainActor
@Suite("El ratón al desplazarse", .serialized)
struct RestingHoverTests {
    @MainActor private final class Page {
        var isMoving = false
        var told: [Bool] = []
        private let (stops, stopped) = AsyncStream<Void>.makeStream()
        private(set) var waiting = 0, released = 0

        lazy var gate = HoverGate(isMoving: { [unowned self] in isMoving }, stop: { [unowned self] in
            waiting += 1
            for await _ in stops { break }
            released += 1
        })

        func hover(_ inside: Bool) { gate.hover(inside) { [unowned self] in told.append($0) } }

        func stop() {
            isMoving = false
            stopped.yield()
        }
    }

    @Test func quietaSeDiceEnElActo() {
        let page = Page()
        page.hover(true)
        page.hover(false)
        #expect(page.told == [true, false])
    }

    @Test func loQuePasaPorDebajoNoCuenta() async {
        let page = Page()
        page.isMoving = true
        page.hover(true)
        #expect(await eventually { page.waiting == 1 })
        page.hover(false)
        // La espera se suelta sola al cancelarse.
        #expect(await eventually { page.released == 1 })
        #expect(page.told.isEmpty, "ni que ha entrado ni que se ha ido")
    }

    @Test func alPararseSeDiceLoQueHaQuedadoDebajo() async {
        let page = Page()
        page.isMoving = true
        page.hover(true)
        #expect(await eventually { page.waiting == 1 })
        #expect(page.told.isEmpty)
        page.stop()
        #expect(await eventually { !page.told.isEmpty })
        #expect(page.told == [true])
        // Y al volver a moverse, la que estaba señalada deja de estarlo sin esperar.
        page.isMoving = true
        page.hover(false)
        #expect(page.told == [true, false])
    }

    @Test func siLaFilaDesapareceNoSeAvisaANadie() async {
        let page = Page()
        page.isMoving = true
        page.hover(true)
        #expect(await eventually { page.waiting == 1 })
        page.gate.forget()
        #expect(await eventually { page.released == 1 })
        #expect(page.told.isEmpty)
    }

    // MARK: Quién lo usa

    /// Pone el ratón encima mientras la página se mueve, y mira en ese mismo momento lo que ha cambiado.
    private func pointWhileMoving<Value>(_ mounted: Mounted, at place: CGPoint, _ look: () throws -> Value) rethrows -> Value {
        // Aún moviéndose dentro de una hora, y no «hace nada»: así no importa lo que tarde en mirarse.
        MotionSettings.shared.scrolled(at: .now + .seconds(3600))
        defer { MotionSettings.shared.scrolled() }
        #expect(mounted.point(at: place) > 0)
        mounted.window.contentView?.layoutSubtreeIfNeeded()
        return try look()
    }

    @Test func lasFilasDeCancionesEsperanAQueSePare() async {
        let source = RecordingSource(), tracks = (0..<30).map { TrackRow(id: "\($0)", title: "Tema \($0)", artist: "Ana") }
        let root = RootModel(source: source, initialRoute: .librarySongs, isDebugPanelVisible: false, defaults: .temporary())
        let mounted = Mounted(TracksPage(title: "Canciones", tracks: tracks, page: root.page(for: root.navigation.current)).environment(root))
        defer { mounted.close() }
        #expect(await mounted.until { !source.askedTracks.isEmpty })
        await mounted.settle()
        #expect(pointWhileMoving(mounted, at: CGPoint(x: 450, y: 200)) { source.prepared }.isEmpty, "pasa por debajo del ratón")
        #expect(await mounted.until { !source.prepared.isEmpty }, "al pararse, la que queda debajo")
    }

    @Test func lasTarjetasEsperanAQueSePare() async throws {
        let card = MediaCard(id: "7", title: "Costa", route: .album(id: "7", library: true)), side: CGFloat = 200
        let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        let view = Color.white.frame(width: side, height: side).modifier(CardPlayButton(card: card, artworkSize: CGSize(width: side, height: side))).environment(root)
        let mounted = Mounted(view, size: CGSize(width: side, height: side))
        defer { mounted.close() }
        await mounted.settle()
        /// Lo que ocupa el botón, que es lo único oscuro.
        func dark() throws -> Int { try mounted.pixels().count { $0.red < 0.6 } }
        #expect(try dark() == 0)
        #expect(try pointWhileMoving(mounted, at: CGPoint(x: side / 2, y: side / 2)) { try dark() } == 0, "pasa por debajo del ratón")
        #expect(await mounted.until { (try? dark()) ?? 0 > 0 }, "al pararse, su botón")
    }
}
