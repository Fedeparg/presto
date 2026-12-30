import Foundation

// Lo que la interfaz necesita para buscar. Las categorías que se ven antes de escribir son la
// página `Route.search` y los resultados del catálogo, la página de `results(for:)`: las dos salen
// de `PageSource` como cualquier otra.

/// Lo que se ofrece mientras se escribe en el buscador.
public enum SearchSuggestion: Hashable, Sendable {
    /// Texto que buscar (`search`) y cómo enseñarlo (`display`).
    case term(search: String, display: String)
    /// Álbum, artista, canción o playlist al que ir directamente. Una canción no tiene `route`, sino `playable`.
    case item(MediaCard)
}

/// Resultados de buscar en la biblioteca, listos para pintar.
public struct LibrarySearchContent: Sendable, Hashable {
    public var songs: [TrackRow]
    public var albums: [MediaCard]
    public var artists: [MediaCard]
    public var playlists: [MediaCard]
    /// Página con todas las canciones encontradas (`.tracks`). Es la ruta que hay que dar a las
    /// órdenes de reproducción de `songs`, para que la cola sea el resto de las encontradas, y
    /// adonde lleva su «Ver todo».
    public var songsRoute: Route?

    public init(songs: [TrackRow] = [], albums: [MediaCard] = [], artists: [MediaCard] = [], playlists: [MediaCard] = [], songsRoute: Route? = nil) {
        self.songs = songs
        self.albums = albums
        self.artists = artists
        self.playlists = playlists
        self.songsRoute = songsRoute
    }

    public var isEmpty: Bool { songs.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty }
}

/// De dónde salen los resultados del buscador. AppCore lo implementa con SQLite y la API;
/// UIPreview, con datos de mentira.
@MainActor
public protocol SearchSource: AnyObject {
    /// Busca en la biblioteca local. Se llama con cada pulsación desde el hilo principal: tiene que
    /// volver en un milisegundo o poco más y no tocar la red.
    func searchLibrary(_ text: String, limitPerKind: Int) -> LibrarySearchContent
    /// Sugerencias del catálogo para lo que hay escrito. Se puede llamar con cada pulsación: la
    /// propia fuente espera un poco antes de pedir, y cada llamada cancela la anterior, que termina
    /// con `CancellationError`. Sin texto devuelve una lista vacía y no pide nada.
    func suggestions(for text: String) async throws -> [SearchSuggestion]
    /// Página con los resultados del catálogo para ese texto, o `nil` si está vacío.
    func results(for text: String) -> Route?
}
