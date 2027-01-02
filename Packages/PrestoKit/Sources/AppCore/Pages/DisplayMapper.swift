import Foundation
import LibrarySync
import MusicAPI
import PrestoUI

/// Traduce los recursos de la API de Apple a lo que pinta la interfaz. Son funciones
/// puras: mismos datos de entrada, misma pantalla.
enum DisplayMapper {
    // MARK: Piezas

    static func artwork(_ artwork: Artwork?) -> ArtworkSpec? {
        guard let artwork else { return nil }
        return ArtworkSpec(urlTemplate: artwork.urlTemplate, width: artwork.width, height: artwork.height, backgroundHex: artwork.bgColor)
    }

    /// La de algo de la biblioteca, que llega sin el color: lo pone la del catálogo, que viene en la misma respuesta.
    private static func artwork(_ own: Artwork?, catalog: Artwork?) -> ArtworkSpec? {
        var spec = artwork(own ?? catalog)
        if spec?.backgroundHex == nil { spec?.backgroundHex = catalog?.bgColor }
        return spec
    }

    /// Dónde buscar su carátula en movimiento. Lo de la biblioteca, si está en el catálogo. La de un álbum solo se
    /// mueve al abrirlo, como en Música: su tarjeta no la lleva.
    private static func motion(_ album: Album) -> MotionSource? {
        MotionSource(.album, catalogID: album.type.isLibrary ? album.catalog?.data.first?.id ?? album.playParams?.catalogId : album.id)
    }

    private static func motion(_ playlist: Playlist) -> MotionSource? {
        MotionSource(.playlist, catalogID: playlist.type.isLibrary ? playlist.catalog?.data.first?.id ?? playlist.playParams?.globalId : playlist.id)
    }

    /// Tarjeta de un recurso. `nil` para lo que no se sabe pintar y para lo del catálogo que no llevaría a ningún
    /// sitio: un videoclip que no se puede ver, una emisora sin permiso para sonar… Lo de la biblioteca es del
    /// usuario y sale siempre.
    static func card(_ resource: Resource) -> MediaCard? {
        guard let card = anyCard(resource) else { return nil }
        return card.route != nil || card.playable != nil || resource.type.isLibrary ? card : nil
    }

    private static func anyCard(_ resource: Resource) -> MediaCard? {
        switch resource {
        case .album(let album):
            guard !album.isReference else { return nil }
            return MediaCard(id: album.id, title: album.name, subtitle: album.artistName.nilIfEmpty, artwork: artwork(album.artwork), isExplicit: album.contentRating == .explicit, route: .album(id: album.id, library: album.type.isLibrary))
        case .playlist(let playlist):
            guard !playlist.isReference else { return nil }
            return MediaCard(id: playlist.id, title: playlist.name, subtitle: (playlist.curatorName ?? playlist.catalog?.data.first?.curatorName)?.nilIfEmpty, artwork: artwork(playlist.artwork), route: .playlist(id: playlist.id, library: playlist.type.isLibrary), motion: motion(playlist))
        case .station(let station):
            // Las que emiten vídeo tampoco: el motor pone emisoras de audio, y con estas no consta que funcione.
            guard !station.isReference, station.playParams != nil, !station.isVideo else { return nil }
            return MediaCard(id: station.id, title: station.name, subtitle: subtitle(of: station), artwork: artwork(station.artwork), isExplicit: station.contentRating == .explicit, route: .station(id: station.id), playable: .station(id: station.id, isLive: station.playback == .live), airing: station.airing)
        case .artist(let artist):
            guard !artist.isReference else { return nil }
            return MediaCard(id: artist.id, title: artist.name, artwork: artwork(artist.artwork ?? artist.catalog?.data.first?.artwork), shape: .circle, route: .artist(id: artist.id, library: artist.type.isLibrary))
        case .song(let song):
            guard !song.isReference else { return nil }
            return MediaCard(id: song.id, title: song.name, subtitle: song.artistName.nilIfEmpty, artwork: artwork(song.artwork), isExplicit: song.contentRating == .explicit, playable: track(resource, showsArtwork: true, showsNumber: false).map(Playable.track))
        case .musicVideo(let video):
            return MediaCard(id: video.id, title: video.name, subtitle: video.artistName.nilIfEmpty, artwork: artwork(video.artwork), shape: .wide, isExplicit: video.contentRating == .explicit, playable: playable(video))
        case .curator(let curator):
            guard !curator.isReference else { return nil }
            // Las categorías se llaman «Apple Music Dance»; su nombre corto es «Dance».
            let title = curator.kind == "Genre" ? curator.shortName ?? curator.name : curator.name
            // Solo los de Apple tienen página propia.
            let route = curator.type == .appleCurators ? ShelfSource.curator(id: curator.id).route(title: title) : nil
            return MediaCard(id: curator.id, title: title, artwork: artwork(curator.artwork), route: route)
        case .editorialItem(let item):
            // Los que solo se abren en el navegador, como la web de Replay, no salen.
            // Sin nombre no se sabe adónde lleva, ni hay qué leer con VoiceOver.
            guard !item.name.isEmpty else { return nil }
            return item.link.flatMap { ShelfSource($0.destination) }.map {
                MediaCard(id: item.id, title: item.name, artwork: artwork(item.artwork), route: $0.route(title: item.name))
            }
        case .playlistFolder, .recommendation, .unknown:
            return nil
        }
    }

    /// Quién emite o, si no lo dice, de qué va.
    private static func subtitle(of station: Station) -> String? {
        station.stationProviderName ?? plainText(station.editorialNotes.flatMap { $0.tagline ?? $0.short })
    }

    /// Songs above this carry the mark. It is the limit, and the strict comparison, of Apple's own web player.
    static let popularityThreshold = 0.7

    static func isPopular(_ popularity: Double?) -> Bool { popularity.map { $0 > popularityThreshold } ?? false }

    /// Fila de canción. `showsArtwork` es `false` dentro de un álbum, donde todas comparten carátula.
    static func track(_ resource: Resource, showsArtwork: Bool, showsNumber: Bool) -> TrackRow? {
        switch resource {
        case .song(let song):
            guard !song.isReference else { return nil }
            return TrackRow(id: song.id, number: showsNumber ? song.trackNumber : nil, title: song.name, artist: song.artistName, album: song.albumName, durationMs: song.durationInMillis, artwork: showsArtwork ? artwork(song.artwork) : nil, isExplicit: song.contentRating == .explicit, isPlayable: song.playParams != nil, albumRoute: albumRoute(of: song), artists: links(song.artists), hasLyrics: song.hasLyrics, place: AlbumPlace(disc: song.discNumber, track: song.trackNumber), isPopular: isPopular(song.popularity))
        case .musicVideo(let video):
            return TrackRow(id: video.id, number: showsNumber ? video.trackNumber : nil, title: video.name, artist: video.artistName, album: video.albumName, durationMs: video.durationInMillis, artwork: showsArtwork ? artwork(video.artwork) : nil, isExplicit: video.contentRating == .explicit, isPlayable: playable(video) != nil, artists: links(video.artists), isVideo: true, place: AlbumPlace(disc: video.discNumber, track: video.trackNumber), isPopular: isPopular(video.popularity))
        default:
            return nil
        }
    }

    /// El álbum de una canción del catálogo. No hace falta pedirlo: está en su dirección,
    /// `…/album/berghain/1848167516?i=1848167528`.
    private static func albumRoute(of song: Song) -> Route? {
        guard !song.type.isLibrary, let url = song.url.flatMap(URL.init(string:)), url.pathComponents.contains("album") else { return nil }
        let id = url.lastPathComponent
        return MusicID.isCatalogNumber(id) ? .album(id: id, library: false) : nil
    }

    static func links(_ artists: Page<Artist>?) -> [ArtistLink] {
        (artists?.data ?? []).filter { !$0.isReference }.map { ArtistLink(name: $0.name, route: .artist(id: $0.id, library: $0.type.isLibrary)) }
    }

    // MARK: Páginas

    /// Inicio: una fila por recomendación, en el orden de Apple. Las que llegan vacías no se pintan.
    ///
    /// - Parameter concerts: la fila de Conciertos, que se pide aparte. Va donde Apple deja su hueco.
    static func home(_ recommendations: [Recommendation], concerts: Shelf? = nil, title: String) -> PageContent {
        var shelves = recommendations.compactMap { recommendation -> Shelf? in
            if recommendation.isConcertRow { return concerts }
            let items = (recommendation.contents?.data ?? []).compactMap { card($0, in: recommendation) }
            guard !items.isEmpty else { return nil }
            // La fila de una sola cosa no tiene título: Apple pone la frase de su tarjeta, «Exclusive DJ Mix».
            let tagline = recommendation.isSingleHighlight ? recommendation.placements[items[0].id]?.card?.notes?.tagline : nil
            let shelfTitle = recommendation.title ?? tagline ?? ""
            return Shelf(
                id: recommendation.id,
                title: shelfTitle,
                style: recommendation.isHighlighted ? .largeCards : .cards,
                items: items,
                seeAll: recommendation.hasSeeAll ? ShelfSource.recommendation(id: recommendation.id).route(title: shelfTitle) : nil
            )
        }
        // Sin hueco, al final: no hay otro sitio que sea suyo.
        if let concerts, !recommendations.contains(where: \.isConcertRow) { shelves.append(concerts) }
        return .shelves(title: title, shelves)
    }

    private static func card(_ resource: Resource, in row: Recommendation) -> MediaCard? {
        if row.isHighlighted { return largeCard(resource, in: row) }
        guard var card = card(resource) else { return nil }
        // On Home only the large cards move, as in Music. The others do not even ask for their video.
        card.motion = nil
        // Entre álbumes y playlists, una emisora con el nombre de un artista no se distingue de él.
        if row.kind == "recently-played", case .station = resource, card.subtitle == nil { card.subtitle = Strings.text("card.radioStation") }
        return card
    }

    /// Lo que se puede poner a esa hora: sin las emisiones que ya han acabado o que no han empezado. Se mira cada vez
    /// que se enseña la página, porque la guardada puede ser de antes o de después.
    static func onAir(_ content: PageContent, at date: Date) -> PageContent {
        guard case .shelves(let title, let shelves) = content, shelves.contains(where: { $0.items.contains { $0.isOffAir(at: date) } }) else { return content }
        return .shelves(title: title, shelves.compactMap { shelf in
            var shelf = shelf
            shelf.items.removeAll { $0.isOffAir(at: date) }
            return shelf.items.isEmpty ? nil : shelf
        })
    }

    /// Tarjeta destacada de Inicio, con las reglas del cliente web de Apple:
    /// - el antetítulo es el motivo que manda Apple con cada cosa, y solo en las filas que lo piden;
    /// - un mix personal, un Replay o una lista de éxitos enseña sus artistas en vez de su nombre;
    /// - si Apple ha hecho una imagen vertical para la tarjeta, va esa.
    private static func largeCard(_ resource: Resource, in row: Recommendation) -> MediaCard? {
        guard var card = card(resource) else { return nil }
        let placement = row.placements[resource.id]
        // Which of the large ones move, Apple says with the video itself: Music plays the one made for a vertical card
        // and leaves still what only has the video of its page, as the editorial playlists do.
        if case .station(let station) = resource { card.motion = MotionSource(.station, catalogID: station.id) }
        card.motion?.needsTallVideo = true
        if row.showsReasons { card.badge = placement?.reason }
        switch resource {
        case .playlist(let playlist):
            // Lo guardado por una versión anterior no trae los artistas: sin ellos se queda el nombre.
            if playlist.isChart || ["personal-mix", "replay"].contains(playlist.playlistType), let artists = playlist.artistNames {
                card.subtitle = artists
                card.showsTitle = false
            } else {
                card.subtitle = plainText(playlist.editorialNotes?.short) ?? card.subtitle
            }
        case .station(let station):
            card.subtitle = plainText(station.editorialNotes?.short) ?? station.stationProviderName
        default:
            break
        }
        if row.isSingleHighlight { card.subtitle = plainText(placement?.card?.notes?.short) ?? card.subtitle }
        card.artwork = artwork(placement?.card?.artwork) ?? card.artwork
        return card
    }

    static func grid(_ resources: [Resource], title: String) -> PageContent {
        .grid(title: title, resources.compactMap(card))
    }

    /// Lo que abre la ventana de vídeo. `nil` si no se puede ver: sin parámetros de reproducción, o subido por
    /// el artista y no un videoclip del catálogo.
    static func playable(_ video: MusicVideo) -> Playable? {
        guard video.playParams != nil, video.type == .musicVideos || video.type == .libraryMusicVideos else { return nil }
        let catalogID = video.type == .musicVideos ? video.id : video.catalog?.data.first?.id ?? video.playParams?.catalogId
        return .video(VideoItem(id: video.id, catalogID: catalogID, title: video.name, artist: video.artistName))
    }

    /// Vídeos de la biblioteca, con el fotograma apaisado.
    static func musicVideos(_ videos: [MusicVideo], title: String) -> PageContent {
        .grid(title: title, videos.filter { !$0.isReference }.map { video in
            MediaCard(id: video.id, title: video.name, subtitle: video.artistName.nilIfEmpty, artwork: artwork(video.catalog?.data.first?.artwork ?? video.artwork), shape: .wide, isExplicit: video.contentRating == .explicit, playable: playable(video))
        })
    }

    static func songs(_ songs: [Song], title: String) -> PageContent {
        .tracks(title: title, songs.compactMap { track(.song($0), showsArtwork: true, showsNumber: false) })
    }

    static func album(_ album: Album, tracks: [Resource]) -> PageContent {
        let rows = tracks.compactMap { track($0, showsArtwork: false, showsNumber: true) }
        // Los álbumes de la biblioteca no traen reseña ni color de fondo: salen del catálogo.
        let catalog = album.catalog?.data.first
        let caption = [mainGenre(album.genreNames), (album.releaseDate ?? catalog?.releaseDate).flatMap(APIDate.year).map(String.init)]
            .compactMap(\.self)
            .joined(separator: " · ")
        let header = DetailHeader(
            title: album.name,
            subtitle: album.artistName.nilIfEmpty,
            artists: artists(of: album),
            caption: caption.nilIfEmpty,
            artwork: artwork(album.artwork, catalog: catalog?.artwork),
            description: plainText((album.editorialNotes ?? catalog?.editorialNotes).flatMap { $0.short ?? $0.standard }),
            footnote: albumFootnote(album, rows: rows),
            motion: motion(album),
            hasAllTracks: rows.count == tracks.count
        )
        return .detail(header, tracks: rows, more: shelves(album.views, order: album.viewOrder) { .albumView(id: album.id, view: $0) })
    }

    /// Los artistas de un álbum y sus páginas. Mejor las del catálogo, que son las que tienen foto,
    /// botón de reproducir y toda su música; si solo se conocen los de la biblioteca, sus álbumes
    /// guardados.
    private static func artists(of album: Album) -> [ArtistLink] {
        let all = (album.catalog?.data.first?.artists?.data ?? []) + (album.artists?.data ?? [])
        let catalog = all.filter { !$0.type.isLibrary }
        return (catalog.isEmpty ? all : catalog).map { ArtistLink(name: $0.name, route: .artist(id: $0.id, library: $0.type.isLibrary)) }
    }

    static func playlist(_ playlist: Playlist, tracks: [Resource]) -> PageContent {
        let rows = tracks.compactMap { track($0, showsArtwork: true, showsNumber: false) }.countingRepeats()
        let catalog = playlist.catalog?.data.first
        let notes = playlist.description ?? playlist.editorialNotes ?? catalog?.description ?? catalog?.editorialNotes
        let header = DetailHeader(
            title: playlist.name,
            subtitle: (playlist.curatorName ?? catalog?.curatorName)?.nilIfEmpty,
            artwork: artwork(playlist.artwork, catalog: catalog?.artwork),
            description: plainText(notes.flatMap { $0.short ?? $0.standard }),
            footnote: footnote(rows),
            motion: motion(playlist),
            hasAllTracks: rows.count == tracks.count
        )
        return .detail(header, tracks: rows, more: shelves(playlist.views, order: playlist.viewOrder) { .playlistView(id: playlist.id, view: $0) })
    }

    /// Un fijado en la barra lateral. Como en la web de Apple Music, una canción o un vídeo llevan a su
    /// álbum; sin álbum no hay adónde ir y no salen.
    static func pin(_ resource: Resource) -> SidebarPin? {
        guard let card = anyCard(resource) else { return nil }
        let album: Album? = switch resource {
        case .song(let song): song.albums?.data.first
        case .musicVideo(let video): video.albums?.data.first
        default: nil
        }
        guard let route = card.route ?? album.map({ .album(id: $0.id, library: $0.type.isLibrary) }) else { return nil }
        return SidebarPin(
            id: card.id, title: card.title, artwork: card.artwork, shape: card.shape == .circle ? .circle : .square, route: route,
            track: card.route == nil ? track(resource, showsArtwork: true, showsNumber: false) : nil
        )
    }

    /// Contenido de una carpeta de playlists, con sus subcarpetas dentro.
    static func sidebar(folder: String, pages: [String: [Resource]], depth: Int = 0) -> [SidebarPlaylist] {
        guard depth < 8 else { return [] }
        return (pages[folder] ?? []).compactMap { resource in
            switch resource {
            case .playlist(let playlist):
                SidebarPlaylist(id: playlist.id, name: playlist.name, route: .playlist(id: playlist.id, library: playlist.type.isLibrary), artwork: artwork(playlist.artwork))
            case .playlistFolder(let child):
                SidebarPlaylist(id: child.id, name: child.name, children: sidebar(folder: child.id, pages: pages, depth: depth + 1))
            default:
                nil
            }
        }
    }

    // MARK: Textos

    /// Pie de un álbum, una línea por dato: fecha, canciones y duración, copyright y sello.
    private static func albumFootnote(_ album: Album, rows: [TrackRow]) -> String? {
        guard let tracks = footnote(rows) else { return nil }
        let catalog = album.catalog?.data.first
        let copyright = album.copyright ?? catalog?.copyright
        // El copyright casi siempre nombra ya al sello.
        let label = (album.recordLabel ?? catalog?.recordLabel).flatMap { copyright?.localizedCaseInsensitiveContains($0) == true ? nil : $0 }
        return [(album.releaseDate ?? catalog?.releaseDate).flatMap { Strings.releaseDate($0) }, tracks, copyright, label]
            .compactMap(\.self)
            .joined(separator: "\n")
    }

    /// Lo de un artista en la biblioteca según la API, que no da las canciones con los álbumes. `nil` si no trae ni el nombre.
    static func libraryArtist(_ artist: Artist) -> PageContent? {
        guard let person = card(.artist(artist)) else { return nil }
        let albums = (artist.albums?.data ?? []).compactMap { album in card(.album(album)).map { SavedArtist.Album(card: $0) } }
        return .libraryArtist(SavedArtist(card: person, summary: LibraryMapper.summary(albums), albums: albums))
    }

    static func footnote(_ rows: [TrackRow]) -> String? {
        guard !rows.isEmpty else { return nil }
        return Strings.footnote(songs: rows.count, milliseconds: rows.reduce(0) { $0 + ($1.durationMs ?? 0) })
    }

    /// Las reseñas de Apple traen etiquetas (`<i>`, `<b>`) y entidades HTML.
    static func plainText(_ html: String?) -> String? {
        guard var text = html, !text.isEmpty else { return nil }
        // Casi ningún texto los trae, y Radio tiene cientos: buscarlos primero ahorra varios milisegundos.
        if text.utf8.contains(UInt8(ascii: "<")) {
            text = text.replacing(/<br\s*\/?>/, with: "\n").replacing(/<[^>]+>/, with: "")
        }
        if text.utf8.contains(UInt8(ascii: "&")) {
            for (entity, character) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " ")] {
                text = text.replacingOccurrences(of: entity, with: character)
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
