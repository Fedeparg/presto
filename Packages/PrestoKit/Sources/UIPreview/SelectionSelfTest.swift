import AppKit
import PrestoUI

/// Parte de la prueba automática dedicada a elegir varias canciones. `PRESTO_SELFTEST_ONLY=selection`.
/// Los clics llevan ⌘ y ⇧ en el propio evento, como los de verdad: no toca el teclado de nadie.
@MainActor
enum SelectionSelfTest {
    private static func check(_ name: String, _ passed: Bool) { SelfTest.check(name, passed) }
    private static var rows: [Int] { Array(UIAutomation.selectedRows) }
    private static var queue: [String] {
        let queue = PreviewPlayer.shared.model.queue
        return ([queue.current].compactMap(\.self) + queue.upcoming).map(\.title)
    }
    /// Centro de una fila del álbum, contando desde 0, con la página arriba del todo.
    private static func rowY(_ index: Int) -> CGFloat { 371 + CGFloat(index) * 46 }

    static func run(source: PreviewSource) async {
        await lists(source: source)
        await search()
    }

    /// Todo menos el buscador, que en la pasada entera va después de las páginas.
    static func lists(source: PreviewSource) async {
        print("\nSelección múltiple:")
        await album(source: source)
        await thousands()
    }

    private static func click(_ row: Int, _ modifiers: NSEvent.ModifierFlags = []) async {
        SelfTest.click(x: 420, y: rowY(row), modifiers: modifiers)
        await SelfTest.pause(120)
    }

    private static func arrow(_ character: Int, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) async {
        if let event = SelfTest.keyEvent(String(UnicodeScalar(character)!), code: code, modifiers: modifiers) { SelfTest.window.sendEvent(event) }
        await SelfTest.pause(80)
    }

    // MARK: Cada gesto

    private static func album(source: PreviewSource) async {
        let route = Route.album(id: "3", library: false)
        UIAutomation.open(route)
        await SelfTest.pause(1200)
        guard case .detail(_, let tracks, _)? = source.cachedState(for: route)?.content, tracks.count > 6 else { return check("el álbum tiene canciones", false) }
        let played = source.played.count

        await click(1)
        check("un clic elige una (\(rows))", rows == [1])
        await click(3, .command)
        check("⌘clic añade (\(rows))", rows == [1, 3])
        await click(1, .command)
        check("⌘clic en una elegida la quita (\(rows))", rows == [3])
        await click(6, .shift)
        check("⇧clic extiende (\(rows))", rows == [3, 4, 5, 6])
        await click(2, .shift)
        check("⇧clic al otro lado suelta el tramo de antes (\(rows))", rows == [2, 3])
        await click(5, .command)
        SelfTest.shot("seleccion-album")
        // Dos ⌘clics seguidos en la misma fila, dentro del plazo del doble clic.
        SelfTest.click(x: 420, y: rowY(0), modifiers: .command)
        await SelfTest.pause(60)
        SelfTest.click(x: 420, y: rowY(0), count: 2, modifiers: .command)
        await SelfTest.pause(200)
        check("elegir con teclas nunca reproduce (\(source.played.count - played))", source.played.count == played && rows == [2, 3, 5])

        // El menú de una elegida es el de todas; el de otra, el de siempre, y no cambia lo elegido.
        let several = PagesSelfTest.contextMenu(at: CGPoint(x: 420, y: rowY(3))).map(PagesSelfTest.outline) ?? []
        let one = PagesSelfTest.contextMenu(at: CGPoint(x: 420, y: rowY(1))).map(PagesSelfTest.outline) ?? []
        print("    varias: " + several.joined(separator: " | "))
        print("    una: " + one.joined(separator: " | "))
        check("el menú de varias tiene menos órdenes que el de una, y símbolo solo en las de reproducir (\(several.count) y \(one.count))", !several.isEmpty && several.count < one.count && PagesSelfTest.hasMusicSymbols(several))
        check("abrir los menús no cambia lo elegido (\(rows))", rows == [2, 3, 5])
        let orders = source.library.commands.count
        if let menu = PagesSelfTest.contextMenu(at: CGPoint(x: 420, y: rowY(3))), let play = menu.items.firstIndex(where: { ["Play", "Reproducir"].contains($0.title) }) {
            menu.performActionForItem(at: play)
            await SelfTest.pause(300)
            check("«\(menu.items[play].title)» del menú deja en la cola las elegidas y nada más", queue == [2, 3, 5].filter { tracks[$0].isPlayable }.map { tracks[$0].title })
        } else { check("hay menú para varias", false) }
        check("y no toca la biblioteca", source.library.commands.count == orders)

        // Teclado.
        await click(1)
        await arrow(NSDownArrowFunctionKey, 125, .shift)
        await arrow(NSDownArrowFunctionKey, 125, .shift)
        check("⇧↓ extiende (\(rows))", rows == [1, 2, 3])
        await arrow(NSUpArrowFunctionKey, 126, .shift)
        check("⇧↑ encoge (\(rows))", rows == [1, 2])
        await arrow(NSDownArrowFunctionKey, 125)
        check("una flecha sola elige la siguiente a la última (\(rows))", rows == [3])
        SelfTest.command("a", code: 0)
        await SelfTest.pause(200)
        check("⌘A las elige todas (\(rows.count) de \(tracks.count))", rows.count == tracks.count)
        SelfTest.shot("seleccion-album-todas")
        let before = source.played.count
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(200)
        check("Intro reproduce la primera, una vez", source.played.count == before + 1 && source.played.last == tracks.first(where: \.isPlayable)?.id)
        SelfTest.escape()
        await SelfTest.pause(200)
        check("Escape las suelta (\(rows))", rows.isEmpty)

        // Un doble clic de siempre después de todo esto.
        await SelfTest.pause(700)
        SelfTest.click(x: 420, y: rowY(2))
        await SelfTest.pause(100)
        SelfTest.click(x: 420, y: rowY(2), count: 2)
        await SelfTest.pause(200)
        check("doble clic reproduce la pulsada, con la lista entera en la cola", source.played.last == tracks[2].id && queue.count == tracks[2...].count(where: \.isPlayable))
    }

    // MARK: Miles

    private static func thousands() async {
        SelfTest.openSection(row: 9)
        await SelfTest.pause(1500)
        SelfTest.click(x: 420, y: 300)
        await SelfTest.pause(300)
        check("un clic elige una de las canciones (\(rows))", rows.count == 1)
        var clicks: [Double] = []
        for _ in 0..<5 {
            select(1)
            await SelfTest.pause(60)
            BodyCount.reset()
            clicks.append(select(2))
            await SelfTest.pause(60)
        }
        print("  elegir una más: la que menos \(format(clicks.min() ?? 0)), máximo \(format(clicks.max() ?? 0))")
        SelfTest.checkFewBodies("SongDrawing", atMost: 2, "elegir una más solo rehace las filas que cambian")
        for (name, count) in [("elegir las 3.000", 3000), ("soltarlas", 0)] {
            var times: [Bool: [Double]] = [:]
            for turn in 0..<40 {
                let isWarm = turn % 2 == 0
                if count == 0 { select(3000) } else { select(1) }
                await SelfTest.pause(60)
                BodyCount.reset()
                if isWarm { warmUp() }
                times[isWarm, default: []].append(select(count))
                await SelfTest.pause(60)
            }
            let warm = times[true]!.sorted(), cold = times[false]!.sorted()
            for (state, times) in [("despierto", warm), ("recién salido del reposo", cold)] {
                print("  \(name), con el procesador \(state): la que menos \(format(times[0])), mediana \(format(times[10])), máximo \(format(times[19]))")
            }
            check("\(name) cabe normalmente en un fotograma de 60 Hz (mediana de \(format(warm[10])))", warm[10] < 16.7)
            SelfTest.checkFewBodies("SongDrawing", atMost: 30, "\(name) solo repinta las que se ven")
            if count == 0 { SelfTest.escape() } else { SelfTest.command("a", code: 0) }
            await SelfTest.pause(300)
            check("\(name), con la tecla (\(rows.count))", rows.count == count)
        }
        select(3000)
        await SelfTest.pause(200)
        SelfTest.shot("seleccion-tres-mil")
        // El clic derecho de mentira no pasa por la app: se pone antes el ratón encima.
        SelfTest.point(x: 420, y: 300)
        await SelfTest.pause(300)
        let start = ContinuousClock.now, menu = PagesSelfTest.contextMenu(at: CGPoint(x: 420, y: 300))
        let elapsed = (ContinuousClock.now - start) / .milliseconds(1)
        print("  menú de 3.000 canciones: \(format(elapsed)), \(menu?.items.count ?? 0) entradas")
        check("el menú de 3.000 canciones se abre en el acto", menu != nil && elapsed < 100)
        select(0)
        await SelfTest.pause(200)
    }

    /// Las elige y espera a que esté pintado, sin ceder el turno: lo que se bloquea la ventana. Cuenta el
    /// procesador que gasta el hilo principal y no el reloj, que con el Mac ocupado incluye esperar turno.
    @discardableResult private static func select(_ count: Int) -> Double {
        let start = threadTime
        UIAutomation.selectRows(count)
        SelfTest.window.layoutIfNeeded()
        SelfTest.window.displayIfNeeded()
        CATransaction.flush()
        return threadTime - start
    }

    /// Le da trabajo al procesador un momento. Tras una pausa, a una app en segundo plano le toca un núcleo lento o
    /// a medio gas: lo mismo tarda entre 11 y 29 ms según la vez, y no se sabe qué se está midiendo.
    private static func warmUp() {
        let start = threadTime
        while threadTime - start < 40 {}
    }

    /// Milisegundos de procesador que lleva gastados este hilo.
    private static var threadTime: Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }

    private static func format(_ milliseconds: Double) -> String { milliseconds.formatted(.number.precision(.fractionLength(1))) + " ms" }

    // MARK: Buscador

    static func search() async {
        print("\nSelección múltiple en el buscador:")
        UIAutomation.showSearch()
        await SelfTest.pause(400)
        UIAutomation.search("marea", showsResults: true)
        await SelfTest.pause(1200)
        guard UIAutomation.isShowingSearchResults, !UIAutomation.hasNoSearchResults else { return check("hay resultados", false) }
        // Desde el campo: ⇧↓ y ⌘A son suyos mientras se escribe, así que se elige en la lista.
        UIAutomation.selectRows(2)
        await SelfTest.pause(200)
        check("en los resultados también se eligen varias (\(rows))", rows == [0, 1])
        SelfTest.shot("seleccion-buscar")
        SelfTest.escape()
        await SelfTest.pause(200)
        check("Escape las suelta y no borra lo escrito (\(rows), «\(UIAutomation.searchText)»)", rows.isEmpty && UIAutomation.searchText == "marea")
    }
}
