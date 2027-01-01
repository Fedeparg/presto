import AppKit
import Testing
@testable import PrestoUI

/// Las pantallas son lo que dejan libre la barra de menús y el Dock.
@Suite("Sitio de las ventanas") struct WindowPlaceTests {
    private let laptop = CGRect(x: 0, y: 70, width: 1512, height: 879)
    /// A la izquierda y más abajo.
    private let left = CGRect(x: -1920, y: -200, width: 1920, height: 1055)
    private let size = CGSize(width: 320, height: 320)

    private func open(_ size: CGSize? = nil, minimumHeight: CGFloat = 0, saved: CGRect? = nil, main: CGRect? = nil, on screens: [CGRect]) -> CGRect? {
        WindowPlace.opening(size: size ?? self.size, minimumHeight: minimumHeight, saved: saved, main: main, screens: screens)
    }

    @Test("La primera vez, arriba a la derecha de la pantalla de la ventana principal") func laPrimeraVez() {
        #expect(open(on: [laptop]) == CGRect(x: 1172, y: 609, width: 320, height: 320))
        #expect(open(main: CGRect(x: -1500, y: 0, width: 1326, height: 826), on: [laptop, left]) == CGRect(x: -340, y: 515, width: 320, height: 320))
        #expect(open(main: CGRect(x: -300, y: 100, width: 1326, height: 826), on: [left, laptop])?.minX == 1172, "a caballo entre dos, la que tiene más")
        #expect(open(on: []) == nil)
    }

    @Test("Después, donde se dejó") func dondeSeDejó() {
        let saved = CGRect(x: 200, y: 300, width: 320, height: 320)
        #expect(open(saved: saved, main: CGRect(x: -1500, y: 0, width: 1326, height: 826), on: [laptop, left]) == saved)
        let elsewhere = saved.offsetBy(dx: -1500, dy: -400)
        #expect(open(saved: elsewhere, on: [laptop, left]) == elsewhere, "en negativo también es un sitio")
        #expect(open(saved: CGRect(x: 200, y: 200, width: 320, height: 640), on: [laptop])?.maxY == 840, "se cerró con un panel: el borde de arriba es el mismo")
    }

    @Test("Si ya no cabe ahí, lo más cerca que quepa entero") func loMásCerca() {
        #expect(open(saved: CGRect(x: 1400, y: 20, width: 320, height: 320), on: [laptop]) == CGRect(x: 1192, y: 70, width: 320, height: 320))
        #expect(open(saved: CGRect(x: -1900, y: 100, width: 320, height: 320), on: [laptop]) == CGRect(x: 0, y: 100, width: 320, height: 320), "su pantalla ya no está")
        #expect(open(saved: CGRect(x: 5000, y: 5000, width: 320, height: 320), on: [left, laptop]) == CGRect(x: 1192, y: 629, width: 320, height: 320))
    }

    @Test("En una pantalla pequeña se encoge hasta lo que puede, con los botones a la vista") func pantallaPequeña() {
        let small = CGRect(x: 0, y: 0, width: 1024, height: 600), tall = CGSize(width: 480, height: 960)
        #expect(open(tall, minimumHeight: 500, on: [small]) == CGRect(x: 524, y: 0, width: 480, height: 600))
        #expect(open(tall, minimumHeight: 870, on: [small]) == CGRect(x: 524, y: -270, width: 480, height: 870))
        #expect(open(on: [CGRect(x: 10, y: 0, width: 300, height: 300)])?.minX == 10)
    }

    @Test("Al crecer no se sale, y al encoger vuelve a su sitio") func alCrecer() {
        let home = CGRect(x: 400, y: 100, width: 320, height: 320)
        func grow(_ height: CGFloat, from home: CGRect, width: CGFloat = 320) -> CGRect { WindowPlace.resized(to: CGSize(width: width, height: height), from: home, screens: [left, laptop]) }
        #expect(grow(640, from: home) == CGRect(x: 400, y: 70, width: 320, height: 640), "sube lo justo")
        #expect(grow(320, from: home) == home)
        #expect(grow(640, from: home.offsetBy(dx: 0, dy: 400)) == CGRect(x: 400, y: 180, width: 320, height: 640), "si cabe, el borde de arriba no se mueve")
        #expect(grow(480, from: CGRect(x: 1192, y: 629, width: 320, height: 320), width: 480).maxX == 1512, "con la letra grande crece hacia dentro")
    }

    @Test("Lo que el usuario ha sacado de la pantalla se respeta, y no se sale más") func medioFuera() {
        let home = CGRect(x: 1400, y: -50, width: 320, height: 320)
        #expect(WindowPlace.resized(to: CGSize(width: 320, height: 640), from: home, screens: [laptop]) == CGRect(x: 1400, y: -50, width: 320, height: 640))
        #expect(WindowPlace.resized(to: size, from: home, screens: [laptop]) == home)
    }

    @Test(arguments: [nil, "", "1 2 3", "a b c d", "1 2 0 0", "1 2 -320 320", "nan 1 320 320", "99999999 0 320 320"]) func loGuardadoQueNoSirve(_ text: String?) {
        #expect(WindowPlace.frame(from: text) == nil)
    }

    @Test func loGuardadoVuelveIgual() {
        let frame = CGRect(x: -1500, y: -20, width: 320, height: 640)
        #expect(WindowPlace.frame(from: WindowPlace.text(of: frame)) == frame)
    }
}

/// La ventana de verdad, sin que se vea.
@MainActor
@Suite("Las ventanas se abren en su sitio", .alone) struct WindowPlacerTests {
    private let screen = CGRect(x: 0, y: 70, width: 1512, height: 879)
    private let corner = CGRect(x: 1172, y: 609, width: 320, height: 320)
    private let defaults = UserDefaults.temporary()

    private func window(_ size: CGSize? = nil) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 320, height: 320), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = WindowPlacer.Placer(key: MiniPlayerScene.placeKey, size: size, defaults: defaults, screens: { [screen] in [screen] }, main: { nil })
        window.setFrame(CGRect(x: 0, y: 0, width: 320, height: 320), display: false)
        return window
    }

    private var saved: CGRect? { WindowPlace.frame(from: defaults.string(forKey: MiniPlayerScene.placeKey)) }

    @Test("Colocada antes de verse, y solo se apunta lo que mueve el usuario") func seColocaAntesDeVerse() {
        let window = window()
        defer { window.orderOut(nil) }
        var seen: [CGRect] = []
        let watch = window.observe(\.isVisible) { window, _ in MainActor.assumeIsolated { if window.isVisible { seen.append(window.frame) } } }
        window.orderInvisibly()
        #expect(seen.first == corner && window.frame == corner)
        window.setFrame(CGRect(x: 1172, y: 289, width: 320, height: 640), display: false)
        #expect(window.frame == CGRect(x: 1172, y: 289, width: 320, height: 640) && saved == nil)
        watch.invalidate()
    }

    @Test("Vuelve donde se dejó, también en otra ventana, y cerrarla no la corre") func vuelveDondeSeDejó() {
        let first = window()
        first.orderInvisibly()
        first.setFrameOrigin(CGPoint(x: 400, y: 100))
        #expect(saved == CGRect(x: 400, y: 100, width: 320, height: 320))
        first.setFrame(CGRect(x: 400, y: -220, width: 320, height: 640), display: false)
        #expect(first.frame == CGRect(x: 400, y: 70, width: 320, height: 640), "con un panel abierto cabe entera")
        first.orderOut(nil)
        // Lo que hace SwiftUI al quedarse sin contenido.
        first.setFrame(CGRect(x: 560, y: 390, width: 0, height: 32), display: false)
        first.setFrame(CGRect(x: 240, y: 102, width: 320, height: 320), display: false)
        first.orderInvisibly()
        #expect(first.frame == CGRect(x: 400, y: 100, width: 320, height: 320))
        first.orderOut(nil)
        let second = window()
        second.orderInvisibly()
        #expect(second.frame == CGRect(x: 400, y: 100, width: 320, height: 320))
        second.orderOut(nil)
    }

    @Test("A medias fuera se queda mientras está abierta, y se abre entera") func medioFuera() {
        let window = window()
        defer { window.orderOut(nil) }
        window.orderInvisibly()
        window.setFrameOrigin(CGPoint(x: 1400, y: 300))
        window.setFrame(CGRect(x: 1400, y: -20, width: 320, height: 640), display: false)
        #expect(window.frame == CGRect(x: 1400, y: 70, width: 320, height: 640))
        window.orderOut(nil)
        window.orderInvisibly()
        #expect(window.frame.maxX == 1512)
    }

    /// La primera vez, SwiftUI avisa de que va a verse antes de ponerla en su ventana.
    @Test("También si le llega tarde su ventana") func suVentanaLlegaTarde() {
        let placer = WindowPlacer.Placer(key: MiniPlayerScene.placeKey, size: CGSize(width: 1100, height: 700), defaults: defaults, screens: { [screen] in [screen] }, main: { nil })
        let late = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 500), styleMask: .borderless, backing: .buffered, defer: true)
        late.isReleasedWhenClosed = false
        placer.viewWillAppear()
        late.contentView?.addSubview(placer.view)
        #expect(late.frame == CGRect(x: 206, y: 160, width: 1100, height: 700))
        late.setFrame(CGRect(x: 100, y: 120, width: 1100, height: 700), display: false)
        #expect(saved == CGRect(x: 100, y: 120, width: 1100, height: 700))
    }

    /// «Ahora suena»: la primera vez sale entera en el centro, y luego también con la medida que se le dio.
    @Test("La que se estira recuerda sitio y medida") func laQueSeEstira() {
        let first = window(CGSize(width: 1100, height: 700))
        first.orderInvisibly()
        #expect(first.frame == CGRect(x: 206, y: 160, width: 1100, height: 700))
        first.setFrame(CGRect(x: 100, y: 120, width: 900, height: 600), display: false)
        first.orderOut(nil)
        let second = window(CGSize(width: 1100, height: 700))
        second.orderInvisibly()
        #expect(second.frame == CGRect(x: 100, y: 120, width: 900, height: 600))
        second.orderOut(nil)
        // Se dejó en una pantalla mayor que ya no está.
        defaults.set("-3000 0 2400 1300", forKey: MiniPlayerScene.placeKey)
        let third = window(CGSize(width: 1100, height: 700))
        third.orderInvisibly()
        #expect(third.frame == screen)
        third.orderOut(nil)
    }
}
