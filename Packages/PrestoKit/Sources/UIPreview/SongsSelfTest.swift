import AppKit
import PrestoUI

/// La tabla de Canciones, con el ratón y el teclado: `PRESTO_SELFTEST_ONLY=songs`.
///
/// Las filas son un dibujo y lo que se pulsa se pone donde esté el ratón: lo que hay que ver es que cada clic cae en la suya,
/// también el primero con la tabla en marcha.
@MainActor
enum SongsSelfTest {
    private static let x: CGFloat = 480, rowHeight: CGFloat = 24

    static func run(source: PreviewSource) async {
        print("\nLa tabla de Canciones:")
        UIAutomation.forgetSorts()
        UIAutomation.select(section: .librarySongs)
        await SelfTest.pause(1500)
        SelfTest.shot("tabla")
        guard let top = header else { return SelfTest.check("hay cabecera", false) }

        func middle(_ row: Int) -> CGFloat { top + (CGFloat(row) + 0.5) * rowHeight }
        SelfTest.click(x: x, y: middle(3))
        await SelfTest.pause(400)
        check("un clic elige la suya", [3])
        SelfTest.click(x: x, y: middle(6), modifiers: .command)
        await SelfTest.pause(700)
        check("⌘clic la añade", [3, 6])
        SelfTest.click(x: x, y: middle(8), modifiers: .shift)
        await SelfTest.pause(700)
        check("⇧clic extiende", [3, 6, 7, 8])
        SelfTest.shot("tabla-elegidas")

        let played = source.played.count
        SelfTest.click(x: x, y: middle(5))
        SelfTest.click(x: x, y: middle(5), count: 2)
        await SelfTest.pause(600)
        SelfTest.check("doble clic la reproduce (\(source.played.last ?? "-"))", source.played.count == played + 1 && source.played.last == UIAutomation.shownItemIDs[5])
        SelfTest.shot("tabla-sonando")

        // En marcha: lo que se pulsa es lo que hay debajo en ese momento, sin esperar a que se pare.
        for offset in stride(from: 0.0, through: 4800, by: 240) {
            SelfTest.scrollPage(to: offset)
            await SelfTest.pause(8)
        }
        SelfTest.click(x: x, y: middle(2))
        await SelfTest.pause(700)
        check("el primer clic justo al pararse no se pierde", [202])

        await gaps(top)
        // Hasta el final: la última, entera por encima de la cápsula.
        SelfTest.key(String(UnicodeScalar(NSEndFunctionKey)!), code: 119)
        await SelfTest.pause(700)
        let count = UIAutomation.shownItemIDs.count, bottom = top + CGFloat(count) * rowHeight - SelfTest.pageOffset
        SelfTest.check("Fin enseña la última entera (acaba en \(Int(bottom)) de \(Int(SelfTest.window.frame.height)))", UIAutomation.selectedRows == [count - 1] && bottom < SelfTest.window.frame.height - 60 && bottom > top)
        SelfTest.shot("tabla-final")
        SelfTest.key(String(UnicodeScalar(NSHomeFunctionKey)!), code: 115)
        await SelfTest.pause(500)
        SelfTest.check("Inicio vuelve a la primera (\(Int(SelfTest.pageOffset)))", UIAutomation.selectedRows == [0] && abs(SelfTest.pageOffset) < 1)

        await widths()
        await headers(source)
        await accessibility(top)
        UIAutomation.deselectTrack()
        UIAutomation.sortPage("")
        UIAutomation.forgetSorts()
    }

    /// A 25.000 puntos por segundo, lo que de verdad enseña la pantalla: ninguna fila a la vista está vacía.
    private static func gaps(_ top: CGFloat) async {
        var empty = 0, looked = 0, offset = 6000.0
        for turn in 0..<240 {
            offset += (turn / 60).isMultiple(of: 2) ? 208 : -208
            SelfTest.scrollPage(to: offset)
            await SelfTest.pause(8)
            guard turn % 12 == 5, let data = try? WindowSnapshot.png(of: SelfTest.window), let bitmap = NSBitmapImageRep(data: data) else { continue }
            let scale = CGFloat(bitmap.pixelsWide) / SelfTest.window.frame.width
            looked += 1
            for y in stride(from: top + rowHeight, to: SelfTest.window.frame.height - 130, by: rowHeight) {
                // En una franja del alto de una fila, por donde empiezan los títulos, tiene que haber letras.
                var tones: Set<Int> = []
                for dy in stride(from: CGFloat(0), to: rowHeight, by: 1) {
                    for x in stride(from: CGFloat(272), to: 340, by: 1) {
                        if let color = bitmap.colorAt(x: Int(x * scale), y: Int((y + dy) * scale))?.usingColorSpace(.deviceGray) { tones.insert(Int(color.whiteComponent * 10)) }
                    }
                }
                if tones.count < 4 { empty += 1 }
            }
        }
        SelfTest.check("a 25.000 pt/s no hay filas en blanco (\(empty) en \(looked) capturas)", empty == 0 && looked > 10)
    }

    /// Arrastrar la raya de un título cambia su columna y no las demás, no ordena, y se recuerda al volver a entrar.
    private static func widths() async {
        func frames() -> [CGRect] { ["Title", "Time", "Artist", "Album"].map { name in SelfTest.accessibleElements().first { $0.label == "Sort By \(name)" }?.frame ?? .zero } }
        guard !PreviewText.isSpanish, case let before = frames(), before[2].width > 100 else { return SelfTest.skip("los anchos", "la prueba busca los títulos en inglés") }
        let sort = UIAutomation.pageSort, x = before[2].maxX, y = before[2].midY
        SelfTest.mouse(.leftMouseDown, x, y)
        for step in 1...6 {
            SelfTest.mouse(.leftMouseDragged, x - CGFloat(step) * 10, y)
            await SelfTest.pause(20)
        }
        SelfTest.mouse(.leftMouseUp, x - 60, y)
        await SelfTest.pause(400)
        let after = frames()
        SelfTest.check("arrastrar la raya estrecha la columna (\(before[2].width) → \(after[2].width))", abs(before[2].width - 60 - after[2].width) <= 2)
        SelfTest.check("y las demás miden lo mismo", before[0] == after[0] && before[1] == after[1] && abs(before[3].width - after[3].width) <= 1 && UIAutomation.pageSort == sort)
        SelfTest.shot("tabla-anchos")
        UIAutomation.select(section: .home)
        await SelfTest.pause(400)
        UIAutomation.select(section: .librarySongs)
        await SelfTest.pause(900)
        SelfTest.check("al volver a entrar sigue igual", frames() == after)
        let edge = after[2].maxX
        SelfTest.click(x: edge, y: y)
        SelfTest.click(x: edge, y: y, count: 2)
        await SelfTest.pause(500)
        SelfTest.check("con doble clic, como al principio", frames() == before)
    }

    /// Cada título ordena por lo suyo y, pulsado otra vez, al revés.
    private static func headers(_ source: PreviewSource) async {
        for (title, codes) in [((PreviewText.isSpanish ? "Ordenar por Artista" : "Sort By Artist"), ["artist", "-artist"]), ((PreviewText.isSpanish ? "Ordenar por Reproducciones" : "Sort By Plays"), ["-plays", "plays"])] {
            guard let frame = SelfTest.accessibleElements().first(where: { $0.label == title })?.frame else {
                SelfTest.check("hay un botón «\(title)»", false)
                continue
            }
            for code in codes {
                SelfTest.click(x: frame.midX, y: frame.midY)
                await SelfTest.pause(900)
                SelfTest.check("pulsar «\(title)» ordena (\(UIAutomation.pageSort))", UIAutomation.pageSort == code)
            }
            SelfTest.shot("tabla-orden-\(codes[1])")
        }
    }

    private static func accessibility(_ top: CGFloat) async {
        await SelfTest.pause(600)
        let rows = SelfTest.accessibleElements().filter { abs($0.frame.height - rowHeight) < 1 && $0.frame.width > 600 && $0.label.contains(", ") }
        SelfTest.check("cada fila a la vista es un elemento con su canción (\(rows.count))", rows.count >= 25)
        print("    \(rows.first.map { "\($0.label) — \($0.value)" } ?? "-")")
    }

    /// Dónde acaba la cabecera, desde arriba de la ventana.
    private static var header: CGFloat? {
        SelfTest.accessibleElements().first { $0.label == (PreviewText.isSpanish ? "Ordenar por Título" : "Sort By Title") }.map { $0.frame.maxY }
    }

    private static func check(_ name: String, _ rows: IndexSet) {
        let selected = UIAutomation.selectedRows
        SelfTest.check("\(name) (\(Array(selected)))", IndexSet(selected) == rows)
    }
}
