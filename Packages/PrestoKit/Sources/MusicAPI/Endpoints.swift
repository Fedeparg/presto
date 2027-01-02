import Foundation

// Peticiones conocidas. Para añadir una: una función estática en la extensión cuyo
// `Response` tenga la forma de la respuesta.

private func query(_ values: [String: String?]) -> [String: String] { values.compactMapValues { $0 } }

private func list(_ values: [String]) -> String? { values.isEmpty ? nil : values.joined(separator: ",") }

private func list(_ types: [ResourceType]) -> String? { list(types.map(\.rawValue)) }

private func page(limit: Int?, offset: Int?, include: [String] = []) -> [String: String] {
    query(["limit": limit.map(String.init), "offset": offset.map(String.init), "include": list(include)])
}

/// Atributos que se piden de cada tipo (`fields[tipo]`). Sin ellos las respuestas pesan alrededor
/// del doble. Un atributo que no esté aquí llega vacío al modelo.
private enum FieldSet {
    /// Tarjetas y filas de canciones.
    static let cards: [String: String] = [
        "fields[albums]": "artistName,artwork,contentRating,name,playParams,url,releaseDate",
        "fields[playlists]": "artwork,curatorName,name,playParams,url,lastModifiedDate",
        "fields[songs]": "artistName,albumName,artwork,contentRating,durationInMillis,name,playParams,url,hasLyrics",
        "fields[stations]": "artwork,name,isLive,mediaKind,playParams,url,editorialNotes",
        "fields[music-videos]": "artistName,artwork,contentRating,durationInMillis,name,playParams,url",
    ]

    /// Quién firma cada canción de la página, para que su nombre lleve al artista. Son unos 2 kB más,
    /// ya comprimidos.
    static let trackArtists = ["include[songs]": "artists", "include[music-videos]": "artists"]

    /// Tarjetas de páginas editoriales, que además llevan vídeos subidos por artistas.
    static let editorialCards = cards.merging(["fields[uploaded-videos]": "artistName,artwork,name"]) { $1 }

    /// Lo mismo, con categorías y programas de radio.
    static let editorialPage = editorialCards.merging(["fields[apple-curators]": curatorTile]) { $1 }

    /// Lo mínimo para Novedades y Radio, que traen cientos de tarjetas. No incluye `url`.
    static let tiles: [String: String] = [
        "fields[albums]": "artistName,artwork,name,playParams,contentRating",
        "fields[playlists]": "artwork,curatorName,name,playParams",
        "fields[songs]": "artistName,albumName,artwork,contentRating,durationInMillis,name,playParams",
        "fields[stations]": "artwork,name,isLive,kind,playParams,editorialNotes,streamingRadioSubType,durationInMillis",
        "fields[music-videos]": "artistName,artwork,contentRating,name,playParams",
        "fields[uploaded-videos]": "artistName,artwork,name",
        "fields[apple-curators]": curatorTile,
    ]

    /// Tarjetas de Inicio. Los álbumes no piden su reseña, que es lo que más pesa: su frase va en la tarjeta editorial.
    static let home = tiles.merging([
        "fields[albums]": "artistName,artwork,contentRating,name,playParams,plainEditorialCard",
        "fields[playlists]": "artistNames,artwork,curatorName,isChart,name,plainEditorialCard,plainEditorialNotes,playParams,playlistType",
        "fields[songs]": "artistName,albumName,artwork,contentRating,durationInMillis,name,playParams,url,hasLyrics",
        "fields[stations]": "airTime,artwork,contentRating,isLive,kind,mediaKind,name,plainEditorialCard,plainEditorialNotes,playParams,stationProviderName,supportsAirTimeUpdates",
        "fields[music-videos]": "artistName,artwork,contentRating,durationInMillis,name,playParams",
        "fields[artists]": artistTile,
        "fields[editorial-items]": "editorialArtwork,link,plainEditorialNotes",
    ]) { $1 }

    static let curatorTile = "artwork,name,shortName,kind,url"
    static let artistTile = "name,artwork,url"
}

/// Une varios grupos de parámetros; en los repetidos gana el último.
private func merge(_ groups: [String: String]...) -> [String: String] {
    groups.reduce(into: [:]) { $0.merge($1) { $1 } }
}

/// `platform` es obligatorio en las páginas editoriales por nombre.
private let web = ["platform": "web"]

/// Quita las relaciones que Apple añade sin que nadie las pida, como los 25 álbumes de cada
/// artista. No se puede usar en las páginas editoriales: llegarían sin contenido.
private let withoutExtras = ["omit[resource]": "autos"]

/// Parámetros de una vista pedida aparte.
private func viewPage(limit: Int?, offset: Int?) -> [String: String] {
    merge(page(limit: limit, offset: offset), web, withoutExtras, FieldSet.cards, ["fields[artists]": FieldSet.artistTile])
}

// MARK: - Cuenta e Inicio

extension APIRequest where Response == Page<Storefront> {
    /// Tienda del usuario.
    public static var userStorefront: Self { Self(path: "/v1/me/storefront") }
}

extension APIRequest where Response == Account {
    /// Cuenta con el estado de la suscripción.
    public static var account: Self { Self(path: "/v1/me/account", parameters: ["meta": "subscription"]) }
}

extension APIRequest where Response == Page<SocialProfile> {
    /// Nombre y foto del usuario. `account` no los trae. Solo lectura.
    public static var socialProfile: Self {
        Self(path: "/v1/me/social/profile", parameters: ["fields[personal-social-profiles]": "name,artwork"])
    }
}

extension APIRequest where Response == Page<Recommendation> {
    /// Filas de Inicio, como las pide la app de Apple: empieza por «Recomendaciones» y trae los directos, los
    /// mixes exclusivos, los estados de ánimo y los Replay, que sin `name` no llegan.
    ///
    /// - Parameter timeZone: Apple exige el desfase horario del usuario.
    public static func home(timeZone: TimeZone = .current, date: Date = Date()) -> Self {
        let parameters = [
            "platform": "desktop",
            "name": "listen-now",
            "timezone": APIParameter.offset(of: timeZone, at: date),
            // Solo lo que Presto sabe pintar. Los conciertos van aparte (`homeConcerts`): aquí solo llega su sitio, vacío.
            "types": "albums,apple-curators,artists,editorial-items,music-videos,playlists,songs,stations",
            "extend": "plainEditorialCard,plainEditorialNotes",
            "extend[playlists]": "artistNames",
            "extend[stations]": "airTime,supportsAirTimeUpdates",
            "meta[stations]": "inflectionPoints",
        ]
        return Self(path: "/v1/me/recommendations", parameters: merge(FieldSet.home, withoutExtras, parameters))
    }

    /// Filas de Inicio sin más parámetros, como se pedían hasta la 0.1. Trae menos filas y en otro orden.
    public static func recommendations(limit: Int? = nil) -> Self {
        Self(path: "/v1/me/recommendations", parameters: page(limit: limit, offset: nil))
    }

    /// «Ver todo» de una fila de Inicio. La respuesta es la misma fila, ahora con todo su
    /// contenido en `contents`, o en `sections` si está dividida en secciones con título.
    ///
    /// - Parameters:
    ///   - id: El de la última respuesta de Inicio. Caducan: uno antiguo da un 404.
    ///   - timeZone: Apple exige el desfase horario del usuario.
    public static func recommendationSeeAll(id: String, timeZone: TimeZone = .current, date: Date = Date()) -> Self {
        // Sin `name` Apple responde 200, pero solo con los elementos que ya se ven en Inicio.
        let parameters = [
            "name": "listen-now",
            "timezone": APIParameter.offset(of: timeZone, at: date),
            "types": "albums,artists,editorial-items,library-albums,library-playlists,playlists,stations",
            "with": "library",
            "limit[contents]": "100",
            // Sin esto las secciones llegan sin contenido.
            "include[personal-recommendation]": "contents",
        ]
        return Self(path: APIPath.recommendation(id, "view", "see-all"), parameters: merge(web, FieldSet.cards, parameters))
    }
}

// MARK: - Listas de recursos variados

extension APIRequest where Response == Page<Resource> {
    /// How popular each song of a catalog album is, and nothing else. For albums shown from the library, where the rest is already known.
    public static func catalogAlbumPopularity(id: String) -> Self {
        Self(path: APIPath.catalog("albums", id, "tracks"), parameters: merge(withoutExtras, page(limit: 300, offset: nil), [
            "fields[songs]": "name", "fields[music-videos]": "name", "meta[albums:tracks]": "popularity",
        ]))
    }

    /// Canciones escuchadas recientemente.
    public static func recentlyPlayedTracks(limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: "/v1/me/recent/played/tracks", parameters: page(limit: limit, offset: offset))
    }

    /// Álbumes, playlists y demás añadidos recientemente a la biblioteca.
    public static func libraryRecentlyAdded(limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: APIPath.library("recently-added"), parameters: page(limit: limit, offset: offset))
    }

    /// Lo que el usuario tiene fijado, en su orden. Las canciones y los vídeos llegan con su álbum, y
    /// los artistas con su foto del catálogo. Solo lectura.
    public static var libraryPins: Self {
        Self(path: APIPath.library("pins"), parameters: [
            "limit": "25", "include[library-songs]": "albums", "include[library-music-videos]": "albums",
            "include[library-artists]": "catalog", "fields[artists]": "artwork",
        ])
    }

    /// Playlists y carpetas que hay dentro de una carpeta. Por defecto, la raíz.
    public static func libraryPlaylistFolderChildren(id: String = PlaylistFolder.rootID, limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: APIPath.library("playlist-folders", id, "children"), parameters: page(limit: limit, offset: offset))
    }

    public static func libraryPlaylistTracks(id: String, limit: Int? = nil, offset: Int? = nil, include: [String] = []) -> Self {
        Self(path: APIPath.library("playlists", id, "tracks"), parameters: page(limit: limit, offset: offset, include: include))
    }

    /// Una vista de la página de un artista, para «Ver todo». `view` es una clave de `ViewName`.
    /// Todas las vistas probadas admiten `limit: 100`.
    public static func catalogArtistView(id: String, view: String, limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: APIPath.catalog("artists", id, "view", view), parameters: viewPage(limit: limit, offset: offset))
    }

    /// Una vista del pie de un álbum, para «Ver todo».
    public static func catalogAlbumView(id: String, view: String, limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: APIPath.catalog("albums", id, "view", view), parameters: viewPage(limit: limit, offset: offset))
    }

    /// Una vista del pie de una playlist, para «Ver todo».
    public static func catalogPlaylistView(id: String, view: String, limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: APIPath.catalog("playlists", id, "view", view), parameters: viewPage(limit: limit, offset: offset))
    }

    /// Elementos de una sala por posición, hasta 100 cada vez. Para seguir desde una sala ya
    /// descargada es más sencillo `next(within:)`.
    public static func editorialRoomContents(id: String, limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: APIPath.editorial("rooms", id, "contents"), parameters: merge(page(limit: limit, offset: offset), web, FieldSet.editorialPage))
    }
}

extension APIRequest where Response == Page<Station> {
    /// Emisoras escuchadas recientemente.
    public static func recentRadioStations(limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: "/v1/me/recent/radio-stations", parameters: page(limit: limit, offset: offset))
    }

    public static func catalogStation(id: String) -> Self {
        Self(path: APIPath.catalog("stations", id))
    }

    /// Emisora que parte de una canción del catálogo. Solo lectura.
    public static func songStation(catalogID: String) -> Self {
        Self(path: APIPath.catalog("songs", catalogID, "station"))
    }

    /// Emisora que parte de un artista del catálogo. Solo lectura.
    public static func artistStation(catalogID: String) -> Self {
        Self(path: APIPath.catalog("artists", catalogID, "station"))
    }

    /// La misma emisora sin pasar por la canción o el artista, por si esa petición falla: su
    /// identificador es `ra.` y el de catálogo. Así fue en las tres canciones y los tres artistas
    /// en que se miró.
    public static func seededStation(catalogID: String) -> Self { catalogStation(id: "ra." + catalogID) }

    /// Emisora personal del usuario. Está en el catálogo, pero necesita su token.
    public static var personalStation: Self {
        Self(path: APIPath.catalog("stations"), parameters: ["filter[identity]": "personal"])
    }
}

// MARK: - Páginas editoriales

extension APIRequest where Response == Page<EditorialPage> {
    /// Novedades.
    public static var editorialBrowse: Self { named("music") }

    /// Radio.
    public static var editorialRadio: Self { named("radio") }

    /// Página editorial por identificador, como la de vídeos musicales.
    public static func editorialPage(id: String) -> Self {
        Self(path: APIPath.editorial("groupings", id), parameters: merge(web, subscriber, FieldSet.editorialPage))
    }

    /// Página de un evento, con sus propias estanterías.
    public static func editorialMultiroom(id: String) -> Self {
        Self(path: APIPath.editorial("multirooms", id), parameters: merge(web, FieldSet.editorialPage))
    }

    private static func named(_ name: String) -> Self {
        Self(path: APIPath.editorial("groupings"), parameters: merge(web, subscriber, FieldSet.tiles, ["name": name]))
    }

    /// Sin esto, Radio trae también las pestañas de quien no está suscrito.
    private static var subscriber: [String: String] { ["tabs": "subscriber"] }
}

extension APIRequest where Response == Page<EditorialRoom> {
    /// «Ver todo» de una estantería editorial. `id` es `EditorialElement.roomID`.
    public static func editorialRoom(id: String) -> Self {
        Self(path: APIPath.editorial("rooms", id), parameters: merge(web, FieldSet.editorialPage))
    }
}

extension APIRequest where Response == Page<Curator> {
    /// Página de una categoría de la búsqueda o de un programa de radio: `Curator.grouping`.
    public static func curatorPage(id: String) -> Self {
        // Sin limitar los campos de `apple-curators`, que también recortarían su propia cabecera.
        Self(path: APIPath.catalog("apple-curators", id), parameters: merge(web, FieldSet.editorialCards, ["include": "grouping"]))
    }
}

// MARK: - Álbumes

extension APIRequest where Response == Page<Album> {
    public static func libraryAlbums(limit: Int? = nil, offset: Int? = nil, include: [String] = []) -> Self {
        Self(path: APIPath.library("albums"), parameters: page(limit: limit, offset: offset, include: include))
    }

    /// Detalle de un álbum de la biblioteca, con sus canciones.
    public static func libraryAlbum(id: String, include: [String] = ["tracks", "artists", "catalog"]) -> Self {
        Self(path: APIPath.library("albums", id), parameters: query(["include": list(include)]))
    }

    /// Detalle de un álbum del catálogo. Las canciones vienen siempre.
    public static func catalogAlbum(id: String, include: [String] = ["artists"], views: [String] = []) -> Self {
        Self(path: APIPath.catalog("albums", id), parameters: query(["include": list(include), "views": list(views)]))
    }

    /// Página de un álbum del catálogo con canciones y pie: más del artista, también te puede
    /// gustar, otras versiones, dónde aparece y vídeos.
    ///
    /// - Parameter popularity: how popular each song is within the album. Without it, the request made before.
    public static func catalogAlbumPage(
        id: String,
        views: [String] = [ViewName.moreByArtist, ViewName.youMightAlsoLike, ViewName.otherVersions, ViewName.appearsOn, ViewName.relatedVideos],
        popularity: Bool = true
    ) -> Self {
        var fields = FieldSet.cards
        // Del propio álbum hacen falta fecha, sello, copyright y reseña, y `fields` valdría para
        // todos los álbumes de la respuesta.
        fields["fields[albums]"] = nil
        fields["fields[stations]"] = nil
        // Un álbum puede llevar vídeos entre sus pistas.
        for type in ["fields[songs]", "fields[music-videos]"] { fields[type, default: ""] += ",trackNumber,discNumber" }
        fields["fields[artists]"] = "name,url"
        fields.merge(FieldSet.trackArtists) { $1 }
        if popularity { fields["meta[albums:tracks]"] = "popularity" }
        return Self(path: APIPath.catalog("albums", id), parameters: merge(web, withoutExtras, fields, query(["include": "tracks,artists", "views": list(views)])))
    }

    /// Los artistas de un álbum, y nada más.
    public static func catalogAlbumLinks(id: String) -> Self {
        Self(path: APIPath.catalog("albums", id), parameters: ["include": "artists", "fields[albums]": "name", "fields[artists]": "name"])
    }

    /// Todos los álbumes de un artista del catálogo.
    public static func catalogArtistAlbums(id: String, limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: APIPath.catalog("artists", id, "albums"), parameters: page(limit: limit, offset: offset))
    }
}

// MARK: - Canciones

extension APIRequest where Response == Page<Song> {
    public static func librarySongs(limit: Int? = nil, offset: Int? = nil, include: [String] = []) -> Self {
        Self(path: APIPath.library("songs"), parameters: page(limit: limit, offset: offset, include: include))
    }

    /// El álbum y los artistas de una canción, y nada más: adónde se puede ir desde ella.
    public static func catalogSongLinks(id: String) -> Self {
        Self(path: APIPath.catalog("songs", id), parameters: ["include": "albums,artists", "fields[songs]": "name", "fields[albums]": "name", "fields[artists]": "name"])
    }

    /// Quién firma cada una de estas canciones, y nada más.
    public static func catalogSongArtists(ids: [String]) -> Self {
        Self(path: APIPath.catalog("songs"), parameters: merge(query(["ids": list(ids)]), ["include": "artists", "fields[songs]": "name", "fields[artists]": "name"]))
    }

    public static func catalogSong(id: String, include: [String] = ["albums", "artists"]) -> Self {
        Self(path: APIPath.catalog("songs", id), parameters: query(["include": list(include)]))
    }

    /// Varias canciones del catálogo en una sola petición, en el orden pedido.
    public static func catalogSongs(ids: [String]) -> Self {
        Self(path: APIPath.catalog("songs"), parameters: query(["ids": list(ids)]))
    }
}

// MARK: - Artistas

extension APIRequest where Response == Page<Artist> {
    /// Artistas de la biblioteca. Con `include: ["catalog"]` llegan también sus fotos.
    public static func libraryArtists(limit: Int? = nil, offset: Int? = nil, include: [String] = []) -> Self {
        Self(path: APIPath.library("artists"), parameters: page(limit: limit, offset: offset, include: include))
    }

    public static func catalogArtist(
        id: String,
        views: [String] = ["latest-release", "top-songs", "full-albums", "singles", "featured-playlists", "similar-artists"]
    ) -> Self {
        Self(path: APIPath.catalog("artists", id), parameters: query(["views": list(views)]))
    }

    /// Página de un artista con lo justo para pintarla: foto ancha, hasta 10 elementos por vista (24
    /// canciones populares, las que enseña la web de Apple) y lo que suena con su botón de reproducir.
    public static func catalogArtistPage(
        id: String,
        views: [String] = [
            ViewName.featuredRelease, ViewName.latestRelease, ViewName.topSongs, ViewName.fullAlbums, ViewName.singles,
            ViewName.playlists, ViewName.topMusicVideos, ViewName.appearsOnAlbums, ViewName.similarArtists,
        ]
    ) -> Self {
        let own = query([
            "views": list(views), "include": "default-playable-content,station", "extend": "editorialArtwork",
            "fields[artists]": "name,artwork,url,genreNames,editorialArtwork", "limit[\(ViewName.topSongs)]": "24",
        ])
        var fields = FieldSet.cards
        // Lo que se dice del lanzamiento destacado y el año de cada canción.
        for (type, extra) in [("albums", ",trackCount"), ("playlists", ",description"), ("songs", ",releaseDate")] { fields["fields[\(type)]", default: ""] += extra }
        return Self(path: APIPath.catalog("artists", id), parameters: merge(web, withoutExtras, fields.merging(FieldSet.trackArtists) { $1 }, own))
    }

    /// Las canciones más escuchadas de varios artistas, hasta 20 de cada uno, en una sola petición.
    /// - Parameter similar: con los artistas que se les parecen, unos diez de cada uno. De ellos solo llega el nombre.
    public static func catalogArtistsSongs(ids: [String], similar: Bool = false) -> Self {
        let own = query([
            "ids": list(ids), "views": list(similar ? [ViewName.similarArtists, ViewName.topSongs] : [ViewName.topSongs]),
            "limit[\(ViewName.topSongs)]": "20", "fields[artists]": "name",
        ])
        return Self(path: APIPath.catalog("artists"), parameters: merge(web, withoutExtras, FieldSet.cards, own))
    }

    /// Artista del catálogo que corresponde a uno de la biblioteca.
    public static func libraryArtistCatalog(id: String) -> Self {
        Self(path: APIPath.library("artists", id, "catalog"))
    }
}

// MARK: - Vídeos musicales

extension APIRequest where Response == Page<MusicVideo> {
    /// Vídeos de la biblioteca, por título. La carátula de la biblioteca es cuadrada; la del vídeo
    /// está en el catálogo.
    public static func libraryMusicVideos(limit: Int? = nil, offset: Int? = nil) -> Self {
        let own = ["include": "catalog", "fields[music-videos]": "artwork"]
        return Self(path: APIPath.library("music-videos"), parameters: merge(page(limit: limit, offset: offset), own))
    }
}

// MARK: - Playlists

extension APIRequest where Response == Page<Playlist> {
    public static func libraryPlaylists(limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: APIPath.library("playlists"), parameters: page(limit: limit, offset: offset))
    }

    /// Playlists de la biblioteca que Apple hace para el usuario: las mezclas y los resúmenes del año.
    /// Quién las firma solo lo dice el catálogo.
    public static func libraryMadeForYou(limit: Int? = nil, offset: Int? = nil) -> Self {
        let own = [
            "filter[featured]": "made-for-you", "sort": "type", "include": "catalog",
            "fields[library-playlists]": "artwork,name,playParams", "fields[playlists]": "curatorName",
        ]
        return Self(path: APIPath.library("playlists"), parameters: merge(page(limit: limit, offset: offset), withoutExtras, own))
    }

    /// Detalle de una playlist de la biblioteca, con su primera página de canciones.
    public static func libraryPlaylist(id: String, include: [String] = ["tracks", "catalog"]) -> Self {
        Self(path: APIPath.library("playlists", id), parameters: query(["include": list(include)]))
    }

    /// Detalle de una playlist del catálogo. Las canciones vienen siempre.
    public static func catalogPlaylist(id: String, include: [String] = ["curator"]) -> Self {
        Self(path: APIPath.catalog("playlists", id), parameters: query(["include": list(include)]))
    }

    /// Página de una playlist del catálogo con canciones y pie: artistas destacados y más del
    /// mismo curador.
    public static func catalogPlaylistPage(id: String, views: [String] = [ViewName.featuredArtists, ViewName.moreByCurator]) -> Self {
        let own = query([
            "include": "tracks", "limit[tracks]": "300", "extend": "trackCount", "views": list(views),
            "fields[playlists]": "artwork,curatorName,name,playParams,url,lastModifiedDate,description,trackCount,playlistType",
            "fields[artists]": FieldSet.artistTile,
        ])
        return Self(path: APIPath.catalog("playlists", id), parameters: merge(web, withoutExtras, FieldSet.cards, FieldSet.trackArtists, own))
    }
}

// MARK: - Búsqueda y listas de éxitos

extension APIRequest where Response == SearchResults {
    /// Búsqueda en la biblioteca.
    public static func librarySearch(
        term: String,
        types: [ResourceType] = [.librarySongs, .libraryAlbums, .libraryArtists, .libraryPlaylists],
        limit: Int? = nil,
        offset: Int? = nil
    ) -> Self {
        Self(path: APIPath.library("search"), parameters: page(limit: limit, offset: offset).merging(query(["term": term, "types": list(types)])) { $1 })
    }

    /// Búsqueda en el catálogo, por defecto con los mejores resultados mezclados aparte.
    public static func catalogSearch(
        term: String,
        types: [ResourceType] = [.songs, .albums, .artists, .playlists, .stations],
        limit: Int? = nil,
        offset: Int? = nil,
        topResults: Bool = true
    ) -> Self {
        let extra = query(["term": term, "types": list(types), "with": topResults ? "topResults" : nil])
        return Self(path: APIPath.catalog("search"), parameters: page(limit: limit, offset: offset).merging(extra) { $1 })
    }

    /// Página de resultados del catálogo, con lo justo para pintarla.
    public static func searchPage(
        term: String,
        types: [ResourceType] = [.artists, .albums, .songs, .playlists, .stations, .musicVideos],
        limit: Int = 10
    ) -> Self {
        let own = query(["term": term, "types": list(types), "limit": String(limit), "with": "topResults", "fields[artists]": FieldSet.artistTile])
        return Self(path: APIPath.catalog("search"), parameters: merge(web, withoutExtras, FieldSet.cards, FieldSet.trackArtists, own))
    }

    /// Página siguiente de una sola sección de los resultados, o `nil` si no hay más. La respuesta
    /// trae solo esa sección.
    public func next(of type: ResourceType, after results: SearchResults) -> Self? {
        following(results[type]?.next)
    }
}

extension APIRequest where Response == SearchSuggestions {
    /// Sugerencias mientras se escribe: textos y recursos.
    public static func searchSuggestions(
        term: String,
        types: [ResourceType] = [.artists, .albums, .songs, .playlists],
        terms: Int = 5,
        topResults: Int = 8
    ) -> Self {
        let own = query([
            "term": term, "types": list(types), "kinds": "terms,topResults",
            "limit[results:terms]": String(terms), "limit[results:topResults]": String(topResults),
            "fields[artists]": FieldSet.artistTile,
        ])
        return Self(path: APIPath.catalog("search", "suggestions"), parameters: merge(web, withoutExtras, FieldSet.cards, own))
    }
}

extension APIRequest where Response == SearchLanding {
    /// Categorías que se enseñan en la búsqueda antes de escribir nada.
    public static var searchLanding: Self {
        let own = [
            "name": "search-landing",
            "types": "apple-curators,editorial-items",
            "fields[apple-curators]": FieldSet.curatorTile,
            "fields[editorial-items]": "editorialNotes,editorialArtwork,link,url",
        ]
        return Self(path: "/v1/recommendations/" + APIPath.storefrontPlaceholder, parameters: merge(web, withoutExtras, own))
    }
}

extension APIRequest where Response == Charts {
    /// Listas de éxitos de la tienda, opcionalmente de un género.
    public static func catalogCharts(
        types: [ResourceType] = [.songs, .albums, .playlists],
        genre: String? = nil,
        limit: Int? = nil,
        offset: Int? = nil
    ) -> Self {
        Self(path: APIPath.catalog("charts"), parameters: page(limit: limit, offset: offset).merging(query(["types": list(types), "genre": genre])) { $1 })
    }
}
