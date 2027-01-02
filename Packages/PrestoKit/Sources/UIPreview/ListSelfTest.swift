import AppKit
import PrestoUI

/// La barra de herramientas de cada página, y ordenar y buscar en las listas. `PRESTO_SELFTEST_ONLY=lists`.
@MainActor
enum ListSelfTest {
    private static func check(_ name: String, _ passed: Bool) { SelfTest.check(name, passed) }

    /// `measures`: falso si `thousands` ya se ha pasado antes, sin el árbol de accesibilidad puesto.
    static func run(source: PreviewSource, measures: Bool = true) async {
        print("\nOrdenar y buscar en las páginas:")
        await toolbars()
        if measures { await thousands() }
        await playing(source: source)
        await discs()
        await coveredField()
        UIAutomation.forgetSorts()
    }

    // MARK: Barra de herramientas

    /// Lo que hay en la barra de la ventana, sin los separadores: el campo de buscar y cuántas cosas más.
    /// Under Now Playing the toolbar is still mounted, hidden: what cannot be seen does not count.
    private static var toolbar: (hasField: Bool, buttons: Int) {
        let items = SelfTest.window.toolbar?.items.filter { $0.isVisible && ($0.view ?? ($0 as? NSSearchToolbarItem)?.searchField)?.isHiddenOrHasHiddenAncestor != true } ?? []
        let field = items.compactMap { $0 as? NSSearchToolbarItem }.first
        return (field != nil, items.count { !($0 is NSSearchToolbarItem) && !($0 is NSTrackingSeparatorToolbarItem) && ![.flexibleSpace, .space].contains($0.itemIdentifier) })
    }

    private static func toolbars() async {
        var heights: Set<CGFloat> = []
        UIAutomation.select(section: .home)
        await SelfTest.pause(700)
        let empty = toolbar
        check("Inicio no tiene nada que buscar ni que ordenar (\(empty))", !empty.hasField)
        for (name, route, hasField) in [
            ("álbum", Route.album(id: "3", library: false), true), ("playlist", .playlist(id: "2", library: true), true), ("artista", .artist(id: "4", library: false), false),
            ("canciones", .librarySongs, true), ("álbumes", .libraryAlbums, true), ("artistas", .libraryArtists, true),
        ] {
            UIAutomation.open(route)
            await SelfTest.pause(900)
            let shown = toolbar
            check("\(name): \(hasField ? "campo de buscar y " : "")algo más que en Inicio (\(shown))", shown.hasField == hasField && shown.buttons > empty.buttons)
            heights.insert(SelfTest.window.contentLayoutRect.height)
            SelfTest.shot("barra-\(name)")
        }
        check("la barra mide lo mismo en todas (\(heights))", heights.count == 1)
        UIAutomation.toggleLyricsFullScreen()
        // It goes once the sheet has arrived: until then it is seen over the page.
        await settle { !toolbar.hasField }
        check("with the full-screen lyrics nothing of the page is seen in the toolbar (\(toolbar))", !toolbar.hasField && toolbar.buttons == 0)
        UIAutomation.toggleLyricsFullScreen()
        await SelfTest.pause(400)
    }

    // MARK: Miles

    /// Da una orden y espera a que lo nuevo esté pintado. Devuelve lo que ha gastado el hilo principal, que es lo
    /// que puede quitarle fotogramas a la ventana, y lo que ha tardado en verse.
    private static func change(_ action: () -> Void) async -> (main: Double, total: Double, work: Double) {
        let instructions = MainInstructions.now
        let old = UIAutomation.shownItemIDs, start = ContinuousClock.now
        var main = 0.0
        /// Con lo que se pinta, sin ceder el turno.
        func turn(_ work: () -> Void) {
            let start = threadTime
            work()
            SelfTest.window.layoutIfNeeded()
            SelfTest.window.displayIfNeeded()
            CATransaction.flush()
            main = max(main, threadTime - start)
        }
        turn(action)
        while UIAutomation.isListingPage { try? await Task.sleep(for: .milliseconds(1)) }
        turn {}
        if UIAutomation.shownItemIDs == old { return (.infinity, .infinity, .infinity) }
        return (main, (ContinuousClock.now - start) / .milliseconds(1), (MainInstructions.now - instructions) / 1e6)
    }

    private static var threadTime: Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }
    private static func format(_ milliseconds: Double) -> String { milliseconds.formatted(.number.precision(.fractionLength(1))) + " ms" }

    static func thousands() async {
        print("\nOrdenar y buscar entre 3.000 canciones:")
        UIAutomation.forgetSorts()
        UIAutomation.select(section: .librarySongs)
        await SelfTest.pause(1500)
        check("hay 3.000 canciones (\(UIAutomation.shownItemIDs.count))", UIAutomation.shownItemIDs.count == 3000)

        // La primera vez hay que hacer las claves; después solo se comparan.
        let first = await change { UIAutomation.pressColumn("artist") }
        print("  ordenar 3.000 por artista, la primera vez: \(format(first.main)) del hilo principal, se ve en \(format(first.total))")
        await SelfTest.pause(500)
        SelfTest.shot("canciones-por-artista")
        for (name, steps) in [
            ("ordenar", ["title", "artist", "album", "time"].map { field in { UIAutomation.pressColumn(field) } }),
            ("buscar", ["m", "ma", "mar", "", "f", "fa", ""].map { text in { UIAutomation.findInPage(text) } }),
        ] {
            var main: [Double] = [], total: [Double] = [], work: [Double] = [], drowsiness: [Double] = []
            for turn in 0..<16 {
                BodyCount.reset()
                drowsiness.append(LoadGauge.drowsiness())
                let time = await change(steps[turn % steps.count])
                await SelfTest.pause(120)
                main.append(time.main)
                total.append(time.total)
                work.append(time.work)
            }
            main.sort()
            total.sort()
            work.sort()
            drowsiness.sort()
            print("  \(name) entre 3.000: hilo principal, mediana \(format(main[8])), máximo \(format(main[15])); en verse, mediana \(format(total[8])), máximo \(format(total[15]))")
            let slowdown = drowsiness[8]
            print("  \(Int(work[8])) million instructions; the processor, \(slowdown.formatted(.number.precision(.fractionLength(2)))) times slower than it can go")
            let fits = "\(name) entre 3.000 cabe normalmente en un fotograma de 60 Hz (mediana de \(format(main[8])))"
            // As with the keys of Search: over the limit only because the processor was not at full speed is neither right nor wrong.
            if main[8] >= 16.7, main[8] / slowdown < 16.7 { SelfTest.skip(fits, "the processor was not at full speed") } else { check(fits, main[8] < 16.7) }
            // This does not depend on the speed: 202 to 212 now, and 175 to 186 before the actions of each row were named ones.
            check("\(name) takes no more work than before (\(Int(work[8])) million instructions)", work[8] < 230)
            SelfTest.checkFewBodies("SongDrawing", atMost: 30, "\(name) solo hace las filas que se ven")
        }
        UIAutomation.findInPage("")
        await SelfTest.pause(300)

        // Se recuerda, y lo elegido se sigue viendo.
        UIAutomation.sortPage("")
        await SelfTest.pause(300)
        UIAutomation.selectRow(1500)
        let chosen = UIAutomation.selectedTrackID
        UIAutomation.sortPage("-artist")
        while UIAutomation.isListingPage { await SelfTest.pause(10) }
        await SelfTest.pause(500)
        check("lo elegido sigue a su canción (\(UIAutomation.selectedTrackID ?? "-"))", chosen != nil && UIAutomation.selectedTrackID == chosen && UIAutomation.selectedRows != [1500])
        UIAutomation.deselectTrack()
        UIAutomation.select(section: .home)
        await SelfTest.pause(400)
        UIAutomation.select(section: .librarySongs)
        await SelfTest.pause(700)
        check("al volver a entrar, el orden es el que se dejó (\(UIAutomation.pageSort))", UIAutomation.pageSort == "-artist")
        // Las partes de después cuentan con el orden de siempre.
        UIAutomation.sortPage("")
        UIAutomation.forgetSorts()
        await SelfTest.pause(300)
    }

    // MARK: Lo que suena

    private static func playing(source: PreviewSource) async {
        UIAutomation.select(section: .librarySongs)
        await SelfTest.pause(700)
        UIAutomation.sortPage("-artist")
        UIAutomation.findInPage("marea")
        while UIAutomation.isListingPage { await SelfTest.pause(10) }
        await SelfTest.pause(500)
        SelfTest.shot("canciones-buscando")
        let shown = UIAutomation.shownItemIDs
        check("se ha encontrado algo, y no todo (\(shown.count))", !shown.isEmpty && shown.count < 3000)
        UIAutomation.selectRow(1)
        await SelfTest.pause(300)
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(300)
        let queue = PreviewPlayer.shared.model.queue
        check("Intro reproduce la que se ve elegida (\(source.played.last ?? "-"))", source.played.last == shown[1])
        check("y detrás van las que se ven, en su orden (\(queue.upcoming.count))", queue.upcoming.count <= shown.count - 2 && queue.upcoming.count > shown.count / 2)
        SelfTest.escape()
        await SelfTest.pause(150)
        SelfTest.escape()
        await SelfTest.pause(500)
        check("Escape suelta lo elegido y luego lo buscado (\(UIAutomation.shownItemIDs.count))", UIAutomation.selectedRows.isEmpty && UIAutomation.shownItemIDs.count == 3000)

        // Con el teclado en la lista: Fin, Inicio y escribir.
        UIAutomation.selectRow(3)
        await SelfTest.pause(200)
        SelfTest.key(String(UnicodeScalar(NSEndFunctionKey)!), code: 119)
        await SelfTest.pause(200)
        check("Fin elige la última (\(Array(UIAutomation.selectedRows)))", UIAutomation.selectedRows == [2999])
        SelfTest.key(String(UnicodeScalar(NSHomeFunctionKey)!), code: 115)
        await SelfTest.pause(200)
        check("Inicio, la primera (\(Array(UIAutomation.selectedRows)))", UIAutomation.selectedRows == [0])
        UIAutomation.sortPage("")
        await SelfTest.pause(400)
        SelfTest.key("m", code: 46)
        SelfTest.key("a", code: 0)
        await SelfTest.pause(200)
        check("escribir «ma» salta a la primera que empieza así (\(UIAutomation.selectedTrackTitle ?? "-"))", UIAutomation.selectedTrackTitle?.lowercased().hasPrefix("ma") == true)
        UIAutomation.deselectTrack()
    }

    /// Hidden is not enough: nothing typed, clicked or read by VoiceOver can reach the field while Now Playing covers it.
    private static func coveredField() async {
        AccessibleElement.enable()
        UIAutomation.open(.libraryAlbums)
        await SelfTest.pause(1200)
        guard let field = SelfTest.window.toolbar?.items.lazy.compactMap({ $0 as? NSSearchToolbarItem }).first?.searchField else { return check("the albums have a field", false) }
        var isTyping: Bool { field.currentEditor() != nil }
        /// The field as a click or VoiceOver finds it.
        func isClicked() -> Bool { SelfTest.window.contentView?.superview?.hitTest(field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil))?.isDescendant(of: field) == true }
        func isRead() -> Bool { SelfTest.accessibleElements().contains { $0.role == kAXTextFieldRole } }
        UIAutomation.askToFindInPage()
        await settle { isTyping }
        SelfTest.key("m", code: 46)
        await settle { UIAutomation.pageFilter == "m" }
        check("⌥⌘F goes to the field, which can be typed in, clicked and read", isTyping && field.stringValue == "m" && UIAutomation.pageFilter == "m" && isClicked() && isRead())

        UIAutomation.toggleLyricsFullScreen()
        await settle { field.isHiddenOrHasHiddenAncestor }
        // The focus moves one turn later.
        await SelfTest.pause(300)
        check("covered, the field lets go of the keyboard", field.isHiddenOrHasHiddenAncestor && !isTyping)
        SelfTest.key("x", code: 7)
        var entered = isTyping
        for _ in 0..<30 {
            SelfTest.key("\t", code: 48)
            await SelfTest.pause(20)
            entered = entered || isTyping
        }
        check("neither the letters nor the Tab key reach it", !entered && field.stringValue == "m" && UIAutomation.pageFilter == "m")
        UIAutomation.askToFindInPage()
        await SelfTest.pause(400)
        check("nor ⌥⌘F, a click or VoiceOver", !isTyping && !isClicked() && !isRead() && UIAutomation.isLyricsFullScreen)

        UIAutomation.toggleLyricsFullScreen()
        await settle { !field.isHiddenOrHasHiddenAncestor && isClicked() }
        check("uncovered, it is where it was, with what it had", field.window != nil && field.stringValue == "m" && UIAutomation.pageFilter == "m" && isClicked() && isRead())
        UIAutomation.askToFindInPage()
        await settle { isTyping }
        check("and ⌥⌘F goes to it again", isTyping)
        SelfTest.window.makeFirstResponder(nil)
        UIAutomation.findInPage("")
        await SelfTest.pause(300)
    }

    private static func settle(_ condition: () -> Bool) async {
        for _ in 0..<50 where !condition() { await SelfTest.pause(100) }
    }

    private static func discs() async {
        AccessibleElement.enable()
        UIAutomation.open(.album(id: "doble", library: false))
        await SelfTest.pause(1200)
        let headings = AccessibleElement.find(in: SelfTest.window) { ["Disc 1", "Disco 1", "Disc 2", "Disco 2"].contains($0.label) || ["Disc 1", "Disco 1", "Disc 2", "Disco 2"].contains($0.value) }
        check("un álbum de dos discos los separa (\(headings.count))", headings.count == 2)
        let columns = AccessibleElement.find(in: SelfTest.window) { $0.role == "AXButton" && ($0.label.hasPrefix("Sort By ") || $0.label.hasPrefix("Ordenar por ")) }
        check("y no tiene columnas que ordenar", columns.isEmpty)
        SelfTest.shot("album-doble")
        UIAutomation.selectRow(1)
        await SelfTest.pause(200)
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(600)
        UIAutomation.deselectTrack()
        await SelfTest.pause(300)
        // Las barritas, la estrella y lo encendido de la cápsula, sobre un color claro.
        SelfTest.shot("album-doble-sonando")
    }
}
