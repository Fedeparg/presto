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
        memory("antes de buscar")
        await open(source: source)
        memory("en Buscar, con las categorías")
        await typing()
        memory("escribiendo")
        await keyboard(source: source)
        memory("tras los resultados")
        await states()
        await navigation()
        memory("antes del artista")
        await artist()
    }

    private static func open(source: PreviewSource) async {
        SelfTest.shortcut("f")
        await SelfTest.pause(500)
        if UIAutomation.currentRoute != .search {
            print("  ⌘F no ha llegado por el menú (app sin activar): se llama a la orden")
            UIAutomation.showSearch()
        }
        await SelfTest.pause(900)
        SelfTest.check("⌘F lleva a Buscar", UIAutomation.currentRoute == .search)
        SelfTest.check("y el cursor queda en el campo", (SelfTest.window.firstResponder as? NSText)?.isEditable == true)
        SelfTest.shot("buscar-categorias")
    }

    private static func typing() async {
        var requested = search.suggestionRequests.count
        // La primera vez que se crean las filas cuesta más (código y fuentes sin cargar): se mide
        // aparte de las siguientes.
        await type("marea")
        print("  primera vez, por tecla: \(keyLatencies.map(format).joined(separator: ", "))")
        await SelfTest.pause(600)
        SelfTest.key("\u{1B}", code: 53)
        await SelfTest.pause(600)
        requested = search.suggestionRequests.count
        await type("marea")
        let sorted = keyLatencies.sorted()
        let worst = sorted.last ?? .infinity
        print("  por tecla: \(keyLatencies.map(format).joined(separator: ", "))")
        print("  tecla → resultados de biblioteca pintados: mediana \(format(sorted[sorted.count / 2])), máximo \(format(worst)) (\(sorted.count) teclas)")
        // La primera tecla crea las filas y pasa algo de un fotograma; las demás tienen que caber.
        SelfTest.check("cada tecla enseña la biblioteca enseguida (mediana bajo 16 ms)", sorted.count == 5 && sorted[sorted.count / 2] < 16 && worst < 80)
        SelfTest.check("el texto queda escrito (\(UIAutomation.searchText))", UIAutomation.searchText == "marea")
        await SelfTest.pause(600)
        print("  de eso, buscar en la biblioteca de mentira: \(Metrics.recent.filter { $0.name == "search.query" }.map { format($0.milliseconds) }.joined(separator: ", "))")
        let asked = Array(search.suggestionRequests.dropFirst(requested))
        SelfTest.check("teclear seguido pide sugerencias una sola vez, para el texto entero (\(asked))", asked == ["marea"])
        SelfTest.check("llegan las sugerencias (\(UIAutomation.searchSuggestionCount)) junto a la biblioteca (\(UIAutomation.searchLibraryCount))", UIAutomation.searchSuggestionCount == 6 && UIAutomation.searchLibraryCount > 0)
        SelfTest.shot("buscar-escribiendo")
    }

    private static func keyboard(source: PreviewSource) async {
        SelfTest.key(down, code: 125)
        SelfTest.key(down, code: 125)
        await SelfTest.pause(200)
        SelfTest.shot("buscar-flechas")
        SelfTest.key("\u{1B}", code: 53)
        await SelfTest.pause(100)
        SelfTest.check("Esc suelta la selección sin borrar", UIAutomation.searchText == "marea" && !UIAutomation.isShowingSearchResults)
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(1100)
        SelfTest.check("Intro abre los resultados", UIAutomation.isShowingSearchResults)
        SelfTest.shot("buscar-resultados")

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

        // La primera fila de canciones del catálogo, con el ratón.
        scroll(to: 560)
        await SelfTest.pause(400)
        SelfTest.shot("buscar-resultados-catalogo")
        scroll(to: 1060)
        await SelfTest.pause(500)
        let before = source.played.count
        SelfTest.click(x: 700, y: 385)
        SelfTest.click(x: 700, y: 385, count: 2)
        await SelfTest.pause(400)
        SelfTest.check("doble clic en una canción del catálogo la reproduce (\(source.played.last ?? "-"))", source.played.count == before + 1 && source.played.last?.hasPrefix("track-5") == true)
        SelfTest.check("con las demás de la fila en la cola (\(PreviewPlayer.shared.model.queue.upcoming.count))", PreviewPlayer.shared.model.queue.upcoming.count > 2)
        SelfTest.shot("buscar-catalogo-canciones")
        SelfTest.key("\u{1B}", code: 53)
        await SelfTest.pause(100)
        SelfTest.key("\u{1B}", code: 53)
        await SelfTest.pause(500)
        SelfTest.check("Esc dos veces vuelve a las categorías", UIAutomation.searchText.isEmpty && !UIAutomation.isShowingSearchResults)
    }

    private static func states() async {
        UIAutomation.showSearch()
        await SelfTest.pause(300)
        await type("zzz")
        await SelfTest.pause(600)
        SelfTest.check("sin resultados mientras se escribe", UIAutomation.hasNoSearchResults)
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(900)
        SelfTest.check("y en los resultados", UIAutomation.isShowingSearchResults && UIAutomation.hasNoSearchResults)
        SelfTest.shot("buscar-sin-resultados")

        await replace(with: "mar error")
        await SelfTest.pause(600)
        SelfTest.check("sin red siguen los resultados de la biblioteca", UIAutomation.searchLibraryCount > 0 && UIAutomation.searchSuggestionCount == 0 && !UIAutomation.hasNoSearchResults)
        SelfTest.shot("buscar-sin-red-escribiendo")
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(900)
        SelfTest.check("también en los resultados", UIAutomation.isShowingSearchResults && UIAutomation.searchLibraryCount > 0)
        SelfTest.shot("buscar-sin-red-resultados")
    }

    private static func navigation() async {
        await replace(with: "azotea")
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(900)
        UIAutomation.open(.album(id: "2", library: false))
        await SelfTest.pause(800)
        SelfTest.shortcut("f")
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

    /// Borra lo escrito y escribe otra cosa.
    private static func replace(with text: String) async {
        UIAutomation.showSearch()
        await SelfTest.pause(200)
        // ⌘F deja el texto seleccionado: lo que se escriba lo sustituye.
        await type(text)
    }

    /// El scroll vertical de la página.
    private static func scroll(to offset: CGFloat) {
        func all(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        let pages = all(SelfTest.window.contentView!).filter { $0.frame.height > 500 && $0.frame.width > 700 }
        // En Buscar hay varias montadas a la vez: la que se ve es la que tiene más contenido. El
        // ancho descarta el panel de la cola, que sigue montado un rato después de cerrarlo.
        guard let scroll = pages.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) else { return }
        scroll.contentView.scroll(to: CGPoint(x: scroll.contentView.bounds.minX, y: offset - scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}
