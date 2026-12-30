import AppKit
import PrestoUI

/// Parte de la prueba automática dedicada al tamaño del texto. `PRESTO_SELFTEST_ONLY=text`.
@MainActor
enum TextSizeSelfTest {
    static func run() async {
        print("\nTamaño del texto:")
        let original = UIAutomation.textSize
        defer { UIAutomation.textSize = original }
        SelfTest.window.setContentSize(CGSize(width: 1326, height: 826))
        UIAutomation.textSize = 100
        UIAutomation.select(section: .home)
        await SelfTest.pause(900)

        let normal = title()
        UIAutomation.textSize = 200
        await SelfTest.pause(700)
        let double = title()
        print("  el título de la página mide \(normal) al 100 % y \(double) al 200 %")
        SelfTest.check("al 200 % el texto mide el doble", normal.width > 0 && (1.8...2.2).contains(double.width / normal.width) && (1.7...2.3).contains(double.height / normal.height))
        SelfTest.check("y las tarjetas de una estantería no pisan el título de la siguiente", shelvesAreSeparate())

        for (width, height) in [(1326, 826), (760, 480)] {
            SelfTest.window.setContentSize(CGSize(width: width, height: height))
            for percent in [100, 150, 200] {
                UIAutomation.textSize = percent
                let name = "texto-\(width)-\(percent)"
                UIAutomation.select(section: .search)
                UIAutomation.search("marea")
                await SelfTest.pause(700)
                SelfTest.shot("\(name)-escribiendo")
                SelfTest.check("a \(width) y \(percent) %, lo que se ofrece al escribir cabe a lo ancho", fits())
                UIAutomation.search("marea", showsResults: true)
                await SelfTest.pause(900)
                SelfTest.shot("\(name)-resultados")
                UIAutomation.search("zzz")
                await SelfTest.pause(600)
                SelfTest.shot("\(name)-sin-resultados")
                UIAutomation.search("")
                UIAutomation.open(.album(id: "error", library: false))
                await SelfTest.pause(900)
                SelfTest.shot("\(name)-error")
                UIAutomation.open(.album(id: "stale", library: false))
                await SelfTest.pause(900)
                SelfTest.shot("\(name)-aviso")
            }
        }
        UIAutomation.textSize = 100
        SelfTest.window.setContentSize(CGSize(width: 1326, height: 826))
        UIAutomation.select(section: .home)
        await SelfTest.pause(900)
        SelfTest.check("y al volver al 100 % mide lo de antes", title() == normal)
    }

    /// El título grande de la página: el texto más alto de la zona de contenido.
    private static func title() -> CGSize {
        SelfTest.accessibleElements().filter { $0.role == kAXHeadingRole || $0.role == kAXStaticTextRole }
            .filter { $0.frame.minX > 200 && $0.frame.minY < 200 }.max { $0.frame.height < $1.frame.height }?.frame.size ?? .zero
    }

    private static func shelvesAreSeparate() -> Bool {
        let elements = SelfTest.accessibleElements().filter { $0.frame.minX > 200 && $0.frame.width > 0 }
        let headings = elements.filter { $0.role == kAXHeadingRole && $0.frame.minY > 150 }
        let cards = elements.filter { $0.role == kAXButtonRole && $0.frame.height > 150 }
        guard headings.count > 1, !cards.isEmpty else { return false }
        return !headings.contains { heading in cards.contains { $0.frame.insetBy(dx: 1, dy: 1).intersects(heading.frame) } }
    }

    /// Ningún texto se sale por la derecha de la ventana.
    private static func fits() -> Bool {
        let texts = SelfTest.accessibleElements().filter { ($0.role == kAXStaticTextRole || $0.role == kAXButtonRole) && $0.frame.minX > 200 && $0.frame.width > 0 }
        return texts.count > 5 && texts.allSatisfy { $0.frame.maxX <= SelfTest.window.frame.width }
    }
}
