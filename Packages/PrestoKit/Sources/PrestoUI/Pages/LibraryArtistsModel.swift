import Observation
import SwiftUI

/// Los artistas de la biblioteca en una ventana: cuál está elegido, su página y por dónde iba la lista. Vive
/// mientras la ventana, así que al volver a Artistas está todo igual.
@MainActor
@Observable
final class LibraryArtistsModel {
    /// «Todos los artistas»: a la derecha, todos los álbumes de la biblioteca.
    nonisolated static let everyone = Route.libraryAlbums

    /// Lo elegido en la lista: la página de un artista o la de todos.
    private(set) var choice = everyone
    /// La página de lo elegido. `nil` si no se ve: con otra página abierta, o sin sitio para las dos columnas.
    private(set) var detail: PageModel?
    /// Por dónde iba la lista.
    @ObservationIgnored var listOffset: CGFloat = 0

    @ObservationIgnored private let source: any PageSource
    /// Quién las enseña. Al ir de una visita a otra, la que se va puede avisar después que la que llega.
    @ObservationIgnored private var owner: ObjectIdentifier?
    /// Las últimas que se han visto, la de ahora al final: al volver a un artista se sigue por donde se iba.
    @ObservationIgnored private var recent: [PageModel] = []

    static let retained = 12

    init(source: any PageSource) { self.source = source }

    func choose(_ route: Route) {
        guard route != choice else { return }
        choice = route
        if owner != nil { openDetail() }
    }

    /// Las dos columnas están en pantalla.
    func appeared(in page: PageModel) {
        owner = ObjectIdentifier(page)
        openDetail()
    }

    func disappeared(from page: PageModel) {
        guard owner == ObjectIdentifier(page) else { return }
        owner = nil
        detail?.deactivate()
        detail = nil
    }

    /// La lista ha cambiado. Si el elegido ya no está, como al quitar lo último suyo de la biblioteca, se elige
    /// el que ha quedado en su sitio.
    func listChanged(from old: [Route], to new: [Route]) {
        guard choice != Self.everyone, !new.contains(choice) else { return }
        let place = old.firstIndex(of: choice)
        choose(new.isEmpty ? Self.everyone : place.map { new[min($0, new.count - 1)] } ?? Self.everyone)
    }

    /// Otra cuenta.
    func reset() {
        recent.forEach { $0.deactivate() }
        recent = []
        detail = nil
        owner = nil
        choice = Self.everyone
        listOffset = 0
    }

    private func openDetail() {
        guard detail?.route != choice else { return }
        // Sin el orden que se recuerde de Álbumes: el botón de ordenar es aquí el de la lista de artistas, y no se
        // podría cambiar.
        detail?.deactivate()
        let page = recent.first { $0.route == choice } ?? PageModel(route: choice, source: source, defaults: nil)
        recent.removeAll { $0 === page }
        recent.append(page)
        if recent.count > Self.retained { recent.removeFirst() }
        page.activate(paint: nil)
        detail = page
    }
}

/// Cómo se reparte el ancho entre la lista y el artista.
enum LibraryArtistsLayout {
    static let avatar: CGFloat = 36
    private static let rowHeight: CGFloat = 54

    static func rowHeight(textScale: CGFloat) -> CGFloat { max(rowHeight, (rowHeight * (1 + (textScale - 1) * 0.7)).rounded()) }

    /// Lo que mide la lista, o `nil` si no caben las dos cosas: con un panel abierto en la ventana mínima se queda
    /// en una sola columna. Va a saltos, para no recolocar la lista en cada fotograma al abrir un panel.
    static func listWidth(in width: CGFloat, textScale: CGFloat) -> CGFloat? {
        let growth = 1 + (textScale - 1) / 2
        return [(880, 300), (660, 240), (500, 204)].first { width >= $0.0 * growth }.map { ($0.1 * growth).rounded() }
    }
}
