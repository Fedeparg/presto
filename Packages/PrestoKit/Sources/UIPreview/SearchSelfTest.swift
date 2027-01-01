import AppKit
import Metrics
import PrestoUI

/// Parte de la prueba automática dedicada al buscador y a la cabecera de artista.
@MainActor
enum SearchSelfTest {
    private static var search: PreviewSearch { .shared }
    private static let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
    /// Milisegundos desde cada tecla hasta que se ve lo encontrado en la biblioteca.
    private static var keyLatencies: [Double] = []

    static func run(source: PreviewSource) async {
        print("\nBuscador:")
        // La biblioteca de mentira se prepara al usarla la primera vez; la de verdad está en disco.
        _ = search.searchLibrary("x", limitPerKind: 1)
        let wasSearchingLibrary = UIAutomation.isSearchingLibrary
        UIAutomation.isSearchingLibrary = false
        defer { UIAutomation.isSearchingLibrary = wasSearchingLibrary }
        memory("antes de buscar")
        await open()
        memory("en Buscar, con las categorías")
        await catalogTyping()
        await panelClicks(source: source)
        await library(source: source)
        memory("escribiendo")
        await catalogResults(source: source)
        memory("tras los resultados")
        await states(source: source)
        await escapeInFullScreenLyrics()
        await navigation()
        memory("antes del artista")
        await artist()
    }

    private static func open() async {
        SelfTest.command("f", code: 3)
        await SelfTest.pause(500)
        if UIAutomation.currentRoute != .search {
            print("  ⌘F no ha llegado por el menú (app sin activar): se llama a la orden")
            UIAutomation.showSearch()
        }
        await SelfTest.pause(900)
        SelfTest.check("⌘F lleva a Buscar", UIAutomation.currentRoute == .search)
        SelfTest.check("y el cursor queda en el campo", isFieldFocused)
        SelfTest.shot("buscar-categorias")
        search.rememberSome()
        await SelfTest.pause(500)
        SelfTest.shot("buscar-recientes")
    }

    private static var isFieldFocused: Bool { (SelfTest.window.firstResponder as? NSText)?.isEditable == true }

    /// En Apple Music: solo sugerencias, y pedidas una vez.
    private static func catalogTyping() async {
        // La parte del reproductor también escribe en Buscar.
        let previous = search.suggestionRequests.count
        await type("marea")
        await SelfTest.pause(600)
        let requested = Array(search.suggestionRequests.dropFirst(previous))
        SelfTest.check("el texto queda escrito (\(UIAutomation.searchText))", UIAutomation.searchText == "marea")
        SelfTest.check("teclear seguido pide sugerencias una sola vez, para el texto entero (\(requested))", requested == ["marea"])
        SelfTest.check("en Apple Music se ven las sugerencias (\(UIAutomation.searchSuggestionCount)) y nada de la biblioteca", UIAutomation.searchSuggestionCount == 10 && UIAutomation.searchLibraryCount == 0)
        SelfTest.check("en un panel, con las categorías debajo", UIAutomation.isSearchPanelShown && !UIAutomation.isShowingSearchResults)
        SelfTest.shot("buscar-escribiendo")
    }

    /// Con clics de verdad: el de fuera solo cierra, uno abre lo que tiene página y dos ponen una canción.
    private static func panelClicks(source: PreviewSource) async {
        guard let content = SelfTest.window.contentView, let field = content.descendants(of: NSTextField.self).first(where: { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor }) else { return SelfTest.check("hay un campo", false) }
        let frame = field.convert(field.bounds, to: nil), x = frame.minX + 200
        // El panel cuelga 3 puntos por debajo del campo, que mide 32; los tres textos ocupan 82 y cada fila, 63.
        func row(_ index: Int) -> CGFloat { SelfTest.window.frame.height - frame.midY + 16 + 3 + 82 + 63 * (CGFloat(index) + 0.5) }
        let route = UIAutomation.currentRoute
        SelfTest.click(x: frame.maxX + 350, y: row(3))
        await SelfTest.pause(300)
        SelfTest.check("un clic en la página cierra el panel y no abre nada", !UIAutomation.isSearchPanelShown && UIAutomation.currentRoute == route && UIAutomation.searchText == "marea")
        SelfTest.click(x: x, y: SelfTest.window.frame.height - frame.midY)
        await SelfTest.pause(300)
        SelfTest.check("y otro en el campo lo vuelve a abrir", UIAutomation.isSearchPanelShown)
        let played = source.played.count
        SelfTest.click(x: x, y: row(2))
        await SelfTest.pause(700)
        SelfTest.check("un clic en una canción la elige sin ponerla", source.played.count == played && UIAutomation.isSearchPanelShown && UIAutomation.currentRoute == route)
        SelfTest.shot("buscar-panel-elegida")
        SelfTest.click(x: x, y: row(2))
        SelfTest.click(x: x, y: row(2), count: 2)
        await SelfTest.pause(300)
        SelfTest.check("y dos la ponen (\(source.played.last ?? "-"))", source.played.count == played + 1 && UIAutomation.isSearchPanelShown)
        SelfTest.click(x: x, y: row(1))
        await SelfTest.pause(700)
        SelfTest.check("un clic en un álbum lo abre (\(UIAutomation.currentRoute?.name ?? "-"))", UIAutomation.currentRoute == .album(id: "2", library: false))
        SelfTest.check("y los dos quedan en «Búsquedas recientes»", search.recents?.items.prefix(2).map(\.id) == ["s-album", source.played.last ?? ""])
        UIAutomation.showSearch()
        await SelfTest.pause(900)
        SelfTest.check("al volver, lo escrito sigue ahí y el panel, cerrado", UIAutomation.searchText == "marea" && !UIAutomation.isSearchPanelShown)
        SelfTest.key(down, code: 125)
        await SelfTest.pause(200)
        SelfTest.check("la flecha lo abre", UIAutomation.isSearchPanelShown)
    }

    /// En la biblioteca: al instante y sin pedir nada.
    private static func library(source: PreviewSource) async {
        let suggestions = search.suggestionRequests.count, pages = source.requested.count
        clickScope(library: true)
        await SelfTest.pause(300)
        SelfTest.check("un clic en el selector busca lo mismo en la biblioteca (\(UIAutomation.searchLibraryCount))", UIAutomation.isSearchingLibrary && UIAutomation.searchText == "marea" && UIAutomation.searchLibraryCount > 0)
        SelfTest.check("sin sacar el cursor del campo", isFieldFocused)
        SelfTest.shot("buscar-biblioteca")

        SelfTest.key("\u{1B}", code: 53)
        await SelfTest.pause(200)
        SelfTest.check("Esc cierra el panel sin borrar", !UIAutomation.isSearchPanelShown && UIAutomation.searchText == "marea")
        SelfTest.key("\u{1B}", code: 53)
        await SelfTest.pause(500)
        SelfTest.check("y otro Esc borra el texto", UIAutomation.searchText.isEmpty)
        SelfTest.shot("buscar-biblioteca-sin-texto")
        // La primera vez que se crean las filas cuesta más (código y fuentes sin cargar): se mide
        // aparte de las siguientes.
        await type("marea")
        print("  primera vez, por tecla: \(keyLatencies.map(format).joined(separator: ", "))")
        clear()
        await SelfTest.pause(600)
        // Lo que se le suma a una tecla por estar el Mac ocupado va y viene, y a veces coge una palabra entera: de 70 a
        // 300 ms por letra. De cada letra vale su mejor vez, porque si la lenta es la app, lo es en todas. Tres
        // palabras y, si no basta, hasta nueve.
        let word = "marea"
        var words: [[Double]] = [], work: [Double] = [], load: [Double] = [], tries = 0
        func best() -> [Double] { words.isEmpty ? [] : (0..<word.count).map { letter in words.map { $0[letter] }.min()! }.sorted() }
        // La primera letra crea las filas y pasa algo de un fotograma; las demás tienen que caber.
        func isQuick(_ slowdown: Double = 1) -> Bool {
            let best = best()
            return !best.isEmpty && best[best.count / 2] < 16 * slowdown && best[best.count - 1] < 80 * slowdown
        }
        while tries < 3 || (tries < 9 && !isQuick()) {
            if tries > 0 {
                clear()
                await SelfTest.pause(600)
            }
            tries += 1
            // No entre letra y letra: es trabajo para todos los núcleos, y las frenaría.
            load += await LoadGauge.samples(4)
            await SelfTest.pause(100)
            let before = LoadGauge.instructions()
            await type(word)
            work.append((LoadGauge.instructions() - before) / 1e6)
            print("  por tecla: \(keyLatencies.map(format).joined(separator: ", ")); en toda la palabra, \(Int(work[work.count - 1])) millones de instrucciones")
            // Si falta alguna, no se sabe de qué letra es cada medida.
            if keyLatencies.count == word.count { words.append(keyLatencies) }
            load += await LoadGauge.samples(4)
        }
        let slowdown = LoadGauge.slowdown(load), fastest = best(), usual = work.sorted()[work.count / 2]
        print("  tecla → resultados de biblioteca pintados, la mejor vez de cada letra: \(fastest.map(format).joined(separator: ", ")) (\(tries) palabras)")
        print("  un trabajo fijo, a la vez: \(slowdown.formatted(.number.precision(.fractionLength(2)))) veces lo normal")
        let name = "cada tecla enseña la biblioteca enseguida (la mediana de las letras, bajo 16 ms)"
        // El tope es para el Mac tranquilo. Si se pasa solo por lo despacio que va, no se sabe: ni bien ni mal. Si se
        // pasa por más que eso, es la app.
        if !isQuick(), slowdown >= LoadGauge.limit, isQuick(slowdown) { SelfTest.skip(name, "sin medir por carga") } else { SelfTest.check(name, isQuick()) }
        // Esto no depende de lo ocupado que esté el Mac, así que el margen puede ser justo: son de 440 a 485.
        SelfTest.check("y no le cuesta más trabajo que antes (\(Int(usual)) millones de instrucciones por palabra)", usual < 550)
        print("  de eso, buscar en la biblioteca de mentira: \(Metrics.recent.filter { $0.name == "search.query" }.map { format($0.milliseconds) }.joined(separator: ", "))")

        SelfTest.key(down, code: 125)
        SelfTest.key(down, code: 125)
        await SelfTest.pause(200)
        SelfTest.shot("buscar-flechas")
        SelfTest.key("\u{1B}", code: 53)
        await SelfTest.pause(100)
        SelfTest.check("Esc cierra el panel con lo elegido, sin borrar", UIAutomation.searchText == "marea" && !UIAutomation.isSearchPanelShown && !UIAutomation.isShowingSearchResults)
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(900)
        SelfTest.check("Intro abre los resultados", UIAutomation.isShowingSearchResults && !UIAutomation.hasNoSearchResults)
        SelfTest.shot("buscar-biblioteca-resultados")

        let played = source.played.count
        SelfTest.key(down, code: 125)
        await SelfTest.pause(200)
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(200)
        SelfTest.check("flecha e Intro reproducen la primera canción de la biblioteca", source.played.count == played + 1)
        SelfTest.check("la cola son las demás encontradas (\(PreviewPlayer.shared.model.queue.upcoming.count))", PreviewPlayer.shared.model.queue.upcoming.count > 6)
        SelfTest.key(down, code: 125)
        await SelfTest.pause(100)
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(200)
        SelfTest.check("y la flecha baja a la siguiente", source.played.count == played + 2 && source.played.last != source.played.dropLast().last)
        SelfTest.command("r", code: 15)
        await SelfTest.pause(300)
        SelfTest.check("en la biblioteca no se pide nada a la red (\(source.requested.dropFirst(pages).map(\.name)))", search.suggestionRequests.count == suggestions && source.requested.count == pages)
    }

    /// De vuelta a Apple Music sin salir de los resultados.
    private static func catalogResults(source: PreviewSource) async {
        clickScope(library: false)
        await SelfTest.pause(1100)
        SelfTest.check("al volver a Apple Music siguen los resultados, los del catálogo", !UIAutomation.isSearchingLibrary && UIAutomation.isShowingSearchResults && UIAutomation.searchLibraryCount == 0 && UIAutomation.searchText == "marea")
        SelfTest.shot("buscar-resultados")
        let played = source.played.count
        UIAutomation.showSearch()
        await SelfTest.pause(200)
        SelfTest.key(down, code: 125)
        await SelfTest.pause(200)
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(300)
        SelfTest.check("flecha e Intro reproducen la primera del catálogo (\(source.played.last ?? "-"))", source.played.count == played + 1)
        SelfTest.check("con las demás de la fila en la cola (\(PreviewPlayer.shared.model.queue.upcoming.count))", PreviewPlayer.shared.model.queue.upcoming.count > 2)
        SelfTest.key("\u{1B}", code: 53)
        await SelfTest.pause(100)
        SelfTest.key("\u{1B}", code: 53)
        await SelfTest.pause(500)
        SelfTest.check("Esc dos veces vuelve a las categorías", UIAutomation.searchText.isEmpty && !UIAutomation.isShowingSearchResults)
    }

    private static func states(source: PreviewSource) async {
        for library in [false, true] {
            let place = library ? "en la biblioteca" : "en Apple Music"
            UIAutomation.isSearchingLibrary = library
            await replace(with: "zzz")
            await SelfTest.pause(600)
            SelfTest.check("sin resultados mientras se escribe, \(place)", UIAutomation.hasNoSearchResults)
            SelfTest.shot("buscar-sin-resultados\(library ? "-biblioteca" : "")")
        }
        // La biblioteca de mentira no tiene en cuenta la palabra «error», que hace fallar a la red.
        await replace(with: "mar error")
        await SelfTest.pause(400)
        SelfTest.check("sin red la biblioteca sigue entera", UIAutomation.searchLibraryCount > 0 && !UIAutomation.hasNoSearchResults)
        UIAutomation.isSearchingLibrary = false
        await SelfTest.pause(600)
        SelfTest.check("y Apple Music avisa, sin decir que no hay nada", UIAutomation.searchSuggestionCount == 0 && !UIAutomation.hasNoSearchResults)
        SelfTest.shot("buscar-sin-red-escribiendo")
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(900)
        SelfTest.check("también en los resultados", UIAutomation.isShowingSearchResults && !UIAutomation.hasNoSearchResults)
        SelfTest.shot("buscar-sin-red-resultados")
    }

    /// Con el cursor en el campo y la letra a pantalla completa por encima, Esc es de la letra.
    private static func escapeInFullScreenLyrics() async {
        await replace(with: "marea")
        UIAutomation.toggleLyricsFullScreen()
        await SelfTest.pause(700)
        SelfTest.key("\u{1B}", code: 53)
        await SelfTest.pause(500)
        SelfTest.check("Esc cierra la letra a pantalla completa y no toca la búsqueda (\(UIAutomation.searchText))", !UIAutomation.isLyricsFullScreen && UIAutomation.searchText == "marea")
        if UIAutomation.isLyricsFullScreen { UIAutomation.toggleLyricsFullScreen() }
        await SelfTest.pause(500)
        UIAutomation.toggleLyricsFullScreen()
        await SelfTest.pause(700)
        UIAutomation.showSearch()
        await SelfTest.pause(700)
        SelfTest.check("⌘F también la cierra, y deja el cursor en el campo", !UIAutomation.isLyricsFullScreen && UIAutomation.isSearchFieldFocused)
    }

    /// Un clic en el selector de ámbito, donde esté.
    private static func clickScope(library: Bool) {
        guard let content = SelfTest.window.contentView, let control = content.descendants(of: NSSegmentedControl.self).first(where: { $0.segmentCount == 2 && !$0.isHiddenOrHasHiddenAncestor }) else {
            return SelfTest.check("hay un selector de ámbito", false)
        }
        let frame = control.convert(control.bounds, to: nil)
        SelfTest.click(x: frame.minX + frame.width * (library ? 0.75 : 0.25), y: SelfTest.window.frame.height - frame.midY)
    }

    private static func navigation() async {
        await replace(with: "azotea")
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(900)
        UIAutomation.open(.album(id: "2", library: false))
        await SelfTest.pause(800)
        SelfTest.command("f", code: 3)
        await SelfTest.pause(200)
        if UIAutomation.currentRoute != .search { UIAutomation.showSearch() }
        await SelfTest.pause(700)
        SelfTest.check("desde un álbum, ⌘F vuelve a la búsqueda tal como estaba", UIAutomation.currentRoute == .search && UIAutomation.searchText == "azotea" && UIAutomation.isShowingSearchResults)
    }

    private static func artist() async {
        UIAutomation.open(.artist(id: "2", library: false))
        await SelfTest.pause(2500)
        SelfTest.check("la página de artista se pinta (\(SelfTest.last("page.paint")?.detail ?? "-"))", SelfTest.last("page.paint")?.detail.hasPrefix("artist:") == true)
        SelfTest.shot("artista")
        scroll(to: 330)
        await SelfTest.pause(500)
        SelfTest.shot("artista-bajando")
        memory("con la página de artista")
        ArtworkPipeline.purgeMemoryCache()
        await SelfTest.pause(500)
        memory("tras vaciar la caché de carátulas")
    }

    // MARK: Utilidades

    private static func memory(_ label: String) {
        print("  memoria \(label): \(Int(MemoryProbe.footprintMB())) MB")
    }

    private static func format(_ milliseconds: Double) -> String {
        milliseconds.formatted(.number.precision(.fractionLength(1))) + " ms"
    }

    /// Teclea a 30 ms por letra, más rápido que la espera antes de pedir sugerencias.
    private static func type(_ text: String) async {
        keyLatencies = []
        for character in text {
            let start = Date.now
            SelfTest.key(String(character), code: 0)
            await SelfTest.pause(30)
            // Si el fotograma tarda más que eso, se espera para no perder la medida.
            for _ in 0..<50 {
                if let paint = SelfTest.last("search.paint"), paint.date >= start {
                    keyLatencies.append(paint.date.timeIntervalSince(start) * 1000)
                    break
                }
                await SelfTest.pause(2)
            }
        }
    }

    /// Un Esc cierra el panel y otro borra lo escrito.
    private static func clear() { for _ in 0..<2 { SelfTest.key("\u{1B}", code: 53) } }

    /// Borra lo escrito y escribe otra cosa.
    private static func replace(with text: String) async {
        UIAutomation.showSearch()
        await SelfTest.pause(200)
        // ⌘F deja el texto seleccionado: lo que se escriba lo sustituye.
        await type(text)
    }

    /// El scroll vertical de la página.
    private static func scroll(to offset: CGFloat) {
        let pages = SelfTest.window.contentView!.descendants(of: NSScrollView.self).filter { $0.frame.height > 500 && $0.frame.width > 700 }
        // En Buscar hay varias montadas a la vez: la que se ve es la que tiene más contenido. El
        // ancho descarta el panel de la cola, que sigue montado un rato después de cerrarlo.
        guard let scroll = pages.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) else { return }
        scroll.contentView.scroll(to: CGPoint(x: scroll.contentView.bounds.minX, y: offset - scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}
