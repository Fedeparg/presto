import AppKit
import Carbon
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

        await menu()
        // Lo que haya dejado buscado otra parte: con el mismo texto, seguirían sus resultados y no lo que se ofrece.
        UIAutomation.search("")
        for (width, height) in [(1326, 826), (760, 480)] {
            SelfTest.window.setContentSize(CGSize(width: width, height: height))
            for percent in [100, 150, 200] {
                UIAutomation.textSize = percent
                let name = "texto-\(width)-\(percent)"
                UIAutomation.select(section: .search)
                for library in [false, true] {
                    UIAutomation.isSearchingLibrary = library
                    let place = library ? "biblioteca-" : ""
                    UIAutomation.search("marea")
                    await SelfTest.pause(700)
                    SelfTest.shot("\(name)-\(place)escribiendo")
                    SelfTest.check("a \(width) y \(percent) %, lo que se ofrece al escribir en \(library ? "la biblioteca" : "Apple Music") cabe a lo ancho", fits())
                    UIAutomation.search("marea", showsResults: true)
                    await SelfTest.pause(900)
                    SelfTest.shot("\(name)-\(place)resultados")
                    UIAutomation.search("zzz")
                    await SelfTest.pause(600)
                    SelfTest.shot("\(name)-\(place)sin-resultados")
                    UIAutomation.search("")
                    await SelfTest.pause(400)
                    SelfTest.shot("\(name)-\(place)sin-texto")
                }
                UIAutomation.isSearchingLibrary = false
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

    /// Las órdenes de Visualización. No dependen de la ventana activa, así que funcionan también detrás.
    static func menu() async {
        guard let menu = NSApp.mainMenu?.items.compactMap(\.submenu).first(where: { $0.items.contains { $0.keyEquivalent == "+" } }) else {
            return SelfTest.check("Visualización tiene las órdenes de tamaño", false)
        }
        func item(_ key: String) -> NSMenuItem? {
            // Lo mismo que hace el sistema antes de abrir el menú o de buscar un atajo en él: es
            // cuando SwiftUI pone al día sus órdenes.
            menu.delegate?.menuNeedsUpdate?(menu)
            return menu.items.first { $0.keyEquivalent == key }
        }
        func choose(_ key: String) async -> Int {
            if let item = item(key) { menu.performActionForItem(at: menu.index(of: item)) }
            await SelfTest.pause(250)
            return UIAutomation.textSize
        }
        UIAutomation.textSize = 100
        await SelfTest.pause(250)
        SelfTest.check("al 100 % solo se puede ampliar", item("+")?.isEnabled == true && item("-")?.isEnabled == false && item("0")?.isEnabled == false)
        SelfTest.check("«Tamaño real» lleva ⇧⌘0", item("0")?.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control]) == [.command, .shift])
        var sizes = [await choose("+"), await choose("+"), await choose("-")]
        SelfTest.check("ampliar y reducir van de paso en paso (\(sizes))", sizes == [110, 125, 110])
        SelfTest.command("=", code: 24)
        await SelfTest.pause(250)
        SelfTest.check("⌘= amplía como ⌘+ (\(UIAutomation.textSize))", UIAutomation.textSize == 125)
        await keys()
        UIAutomation.textSize = 200
        await SelfTest.pause(250)
        SelfTest.check("al 200 % no se puede ampliar más", item("+")?.isEnabled == false && item("-")?.isEnabled == true)
        sizes = [await choose("0")]
        SelfTest.check("«Tamaño real» vuelve al 100 % (\(sizes))", sizes == [100])
    }

    /// Solo ⇧⌘0 y ⌘=, para repetirlo en muchos arranques: con dos botones que respondían a la misma
    /// tecla, cuál ganaba cambiaba de un arranque a otro.
    static func actualSize() async {
        var failures = 0
        for _ in 0..<5 {
            UIAutomation.textSize = 150
            await SelfTest.pause(60)
            SelfTest.press(code: 29, [.maskCommand, .maskShift])
            await SelfTest.pause(60)
            if UIAutomation.textSize != 100 { failures += 1 }
            SelfTest.command("=", code: 24)
            await SelfTest.pause(60)
            if UIAutomation.textSize != 110 { failures += 1 }
        }
        SelfTest.check("⇧⌘0 vuelve al 100 % y ⌘= amplía, cinco veces cada uno (\(failures) fallos)", failures == 0)
    }

    /// Las teclas de verdad, según la distribución que haya puesta.
    private static func keys() async {
        let layout = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        let name = TISGetInputSourceProperty(layout, kTISPropertyInputSourceID).map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String } ?? "-"
        let steps: [(String, UInt16, CGEventFlags, Int)]
        switch name {
        case "com.apple.keylayout.Spanish-ISO":
            // Aquí ⇧0 escribe «=», así que ⇧⌘0 no puede acabar ampliando.
            steps = [("⌘+", 30, .maskCommand, 110), ("⌘+", 30, .maskCommand, 125), ("⌘−", 44, .maskCommand, 110), ("⇧⌘0", 29, [.maskCommand, .maskShift], 100), ("⇧⌘0 al 100 %", 29, [.maskCommand, .maskShift], 100)]
        case "com.apple.keylayout.US", "com.apple.keylayout.ABC":
            steps = [("⌘=", 24, .maskCommand, 110), ("⇧⌘=", 24, [.maskCommand, .maskShift], 125), ("⌘−", 27, .maskCommand, 110), ("⇧⌘0", 29, [.maskCommand, .maskShift], 100)]
        default:
            return SelfTest.skip("los atajos por su código con el teclado \(name)", "sin tabla de teclas")
        }
        // Sin nada enfocado y con el cursor en un campo de texto: las teclas no hacen el mismo camino.
        for isTyping in [false, true] {
            if isTyping {
                UIAutomation.showSearch()
                await SelfTest.pause(900)
                SelfTest.check("el cursor está en el campo de Buscar", SelfTest.window.firstResponder is NSText)
            } else {
                SelfTest.window.makeFirstResponder(nil)
            }
            UIAutomation.textSize = 100
            await SelfTest.pause(250)
            for (key, code, flags, percent) in steps {
                SelfTest.press(code: code, flags)
                await SelfTest.pause(350)
                SelfTest.check("teclado \(name.split(separator: ".").last ?? "")\(isTyping ? ", escribiendo" : ""): \(key) deja el texto al \(percent) % (\(UIAutomation.textSize))", UIAutomation.textSize == percent)
            }
            UIAutomation.textSize = 100
            await SelfTest.pause(250)
            SelfTest.command("=", code: 24)
            await SelfTest.pause(350)
            SelfTest.check("⌘= amplía\(isTyping ? ", escribiendo" : "") (\(UIAutomation.textSize))", UIAutomation.textSize == 110)
        }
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
