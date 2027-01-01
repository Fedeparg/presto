import Foundation

// Nombre corto y estable de cada ruta. Sale en las medidas y sirve para elegir
// pantalla desde fuera (variable de entorno PRESTO_ROUTE).

extension Route {
    /// Por ejemplo `home`, `album:123` o `library-album:l.abc`.
    public var name: String {
        switch self {
        case .search: "search"
        case .home: "home"
        case .browse: "browse"
        case .radio: "radio"
        case .recentlyAdded: "recently-added"
        case .libraryArtists: "library-artists"
        case .libraryAlbums: "library-albums"
        case .librarySongs: "library-songs"
        case .album(let id, let library): (library ? "library-album:" : "album:") + id
        case .playlist(let id, let library): (library ? "library-playlist:" : "playlist:") + id
        case .artist(let id, let library): (library ? "library-artist:" : "artist:") + id
        case .station(let id): "station:" + id
        case .shelf(let id, _): "shelf:" + id
        case .libraryPlaylists: "library-playlists"
        case .pins: "pins"
        case .libraryMusicVideos: "library-music-videos"
        case .madeForYou: "made-for-you"
        case .concert(let id): "concert:" + id
        }
    }

    /// De qué clase es, sin su identificador: lo único de la ruta que puede ir al registro del sistema.
    var kindName: String { String(name.prefix { $0 != ":" }) }

    /// Inversa de `name`. Una fila (`shelf:…`) usa su identificador como título.
    public init?(name: String) {
        let sections: [Route] = [
            .search, .home, .browse, .radio, .recentlyAdded, .libraryArtists, .libraryAlbums, .librarySongs,
            .libraryPlaylists, .pins, .libraryMusicVideos, .madeForYou,
        ]
        if let section = sections.first(where: { $0.name == name }) {
            self = section
            return
        }
        guard let colon = name.firstIndex(of: ":") else { return nil }
        let id = String(name[name.index(after: colon)...])
        guard !id.isEmpty else { return nil }
        switch name[..<colon] {
        case "album": self = .album(id: id, library: false)
        case "library-album": self = .album(id: id, library: true)
        case "playlist": self = .playlist(id: id, library: false)
        case "library-playlist": self = .playlist(id: id, library: true)
        case "artist": self = .artist(id: id, library: false)
        case "library-artist": self = .artist(id: id, library: true)
        case "station": self = .station(id: id)
        case "concert": self = .concert(id: id)
        case "shelf": self = .shelf(id: id, title: id)
        default: return nil
        }
    }
}
