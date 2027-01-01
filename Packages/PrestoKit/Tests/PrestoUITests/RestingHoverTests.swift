import Testing
@testable import PrestoUI

/// El ratón encima mientras la página se mueve por debajo.
@MainActor
@Suite("El ratón al desplazarse")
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
        await eventually { page.waiting == 1 }
        page.hover(false)
        // La espera se suelta sola al cancelarse.
        await eventually { page.released == 1 }
        #expect(page.told.isEmpty, "ni que ha entrado ni que se ha ido")
    }

    @Test func alPararseSeDiceLoQueHaQuedadoDebajo() async {
        let page = Page()
        page.isMoving = true
        page.hover(true)
        await eventually { page.waiting == 1 }
        #expect(page.told.isEmpty)
        page.stop()
        await eventually { !page.told.isEmpty }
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
        await eventually { page.waiting == 1 }
        page.gate.forget()
        await eventually { page.released == 1 }
        #expect(page.told.isEmpty)
    }
}
