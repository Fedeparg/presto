import MusicAPI
import PrestoUI

/// Qué hay detrás de `Route.shelf`: «Ver todo» de una fila y las demás páginas de catálogo que
/// no son ni un álbum, ni una playlist, ni un artista.
///
/// Viaja escrito dentro del identificador de la ruta (`room:6851889799`), así que la interfaz
/// la trata como una página más y también funciona con `PRESTO_ROUTE=shelf:room:6851889799`.
enum ShelfSource: Hashable, Sendable {
    /// Fila de Inicio.
    case recommendation(id: String)
    /// Los conciertos que hay cerca. No dice cerca de dónde: la ruta sale en las medidas.
    case concerts
    /// Sala editorial.
    case room(id: String)
    /// Evento con sus propias filas.
    case multiroom(id: String)
    /// Página editorial, como la de vídeos musicales.
    case editorialPage(id: String)
    /// Categoría de la búsqueda o programa de radio.
    case curator(id: String)
    /// Listas de éxitos, de un género o de todos.
    case charts(genre: String?)
    /// Vista de la página de un artista, un álbum o una playlist. `view` es una clave de `ViewName`.
    case artistView(id: String, view: String)
    case albumView(id: String, view: String)
    case playlistView(id: String, view: String)
    /// Resultados de una búsqueda.
    case search(term: String)
    /// Todos los resultados de un tipo.
    case searchType(ResourceType, term: String)

    func route(title: String) -> Route { .shelf(id: id, title: title) }

    static func isConcerts(_ route: Route) -> Bool { if case .shelf(let id, _) = route { Self(id: id) == .concerts } else { false } }

    var id: String {
        switch self {
        case .recommendation(let id): "home:" + id
        case .concerts: "concerts:"
        case .room(let id): "room:" + id
        case .multiroom(let id): "multiroom:" + id
        case .editorialPage(let id): "editorial:" + id
        case .curator(let id): "curator:" + id
        case .charts(let genre): "charts:" + (genre ?? "")
        case .artistView(let id, let view): "artist:\(view):\(id)"
        case .albumView(let id, let view): "album:\(view):\(id)"
        case .playlistView(let id, let view): "playlist:\(view):\(id)"
        case .search(let term): "search:" + term
        case .searchType(let type, let term): "search-\(type.rawValue):\(term)"
        }
    }

    init?(id text: String) {
        guard let (kind, value) = Self.split(text) else { return nil }
        if kind == "charts" {
            self = .charts(genre: value.nilIfEmpty)
            return
        }
        if kind == "concerts" {
            self = .concerts
            return
        }
        guard !value.isEmpty else { return nil }
        switch kind {
        case "home": self = .recommendation(id: value)
        case "room": self = .room(id: value)
        case "multiroom": self = .multiroom(id: value)
        case "editorial": self = .editorialPage(id: value)
        case "curator": self = .curator(id: value)
        case "search": self = .search(term: value)
        case "artist", "album", "playlist":
            guard let (view, id) = Self.split(value), !view.isEmpty, !id.isEmpty else { return nil }
            self = switch kind {
            case "artist": .artistView(id: id, view: view)
            case "album": .albumView(id: id, view: view)
            default: .playlistView(id: id, view: view)
            }
        default:
            guard kind.hasPrefix("search-") else { return nil }
            self = .searchType(ResourceType(rawValue: String(kind.dropFirst("search-".count))), term: value)
        }
    }

    /// Parte por los primeros dos puntos: lo que se busca puede llevar más.
    private static func split(_ text: String) -> (String, String)? {
        guard let colon = text.firstIndex(of: ":") else { return nil }
        return (String(text[..<colon]), String(text[text.index(after: colon)...]))
    }
}
