import Foundation
import MusicAPI
import PrestoUI

/// Traducción de las páginas de catálogo: editoriales, artista, «Ver todo» y búsqueda.
extension DisplayMapper {
    // MARK: Editorial

    /// Novedades, un evento, una categoría o un programa.
    static func editorial(_ page: EditorialPage, title: String) -> PageContent {
        .shelves(title: title, page.shelves.compactMap(shelf))
    }

    /// Radio, con las emisoras del usuario donde Apple deja su hueco. Hoy no lo manda a los
    /// suscriptores; sin él van detrás de las emisoras en directo.
    static func radio(_ page: EditorialPage, recent: [Station], personal: [Station], title: String) -> PageContent {
        let hasLiveShelf = page.shelves.contains { $0.kind == .liveStationShelf }
        let hasMarker = page.shelves.contains { $0.kind == .recentlyPlayedStations }
        let own = ownStations(recent: recent, personal: personal)
        var shelves: [Shelf] = []
        for element in page.shelves {
            // La web de Apple tampoco enseña los destacados si hay fila en directo: son las mismas emisoras.
            if element.kind == .heroShelf, hasLiveShelf { continue }
            if let shelf = shelf(element) { shelves.append(shelf) }
            if element.kind == (hasMarker ? .recentlyPlayedStations : .liveStationShelf), let own { shelves.append(own) }
        }
        if let own, !shelves.contains(where: { $0.id == own.id }) { shelves.insert(own, at: 0) }
        return .shelves(title: title, shelves)
    }

    /// La emisora personal y, detrás, las escuchadas recientemente.
    private static func ownStations(recent: [Station], personal: [Station]) -> Shelf? {
        let personalIDs = Set(personal.map(\.id))
        let stations = personal + recent.filter { !personalIDs.contains($0.id) }
        let items = stations.compactMap { card(.station($0)) }
        return items.isEmpty ? nil : Shelf(id: "own-stations", title: Strings.text("shelf.ownStations"), items: items)
    }

    /// Una estantería editorial. `nil` si es de una clase desconocida o no tiene nada que enseñar.
    static func shelf(_ element: EditorialElement) -> Shelf? {
        let title = element.title ?? ""
        let items: [MediaCard]
        var style = Shelf.Style.cards
        switch element.kind {
        case .heroShelf:
            items = (element.children?.data ?? []).compactMap(hero)
            style = .largeCards
        case .liveStationShelf:
            items = (element.children?.data ?? []).compactMap { $0.contents?.data.first.flatMap(card) }
        case .shelf, .trackShelf, .roomShelf:
            items = (element.contents?.data ?? []).compactMap(card)
            if element.displayStyle == "large" { style = .largeCards }
        case .linkList:
            items = element.links.compactMap(card)
        case .tab, .hero, .customHero, .appleMusicOneHero, .recentlyPlayedStations, .liveStation, .paragraph, .unknown:
            return nil
        }
        guard !items.isEmpty else { return nil }
        return Shelf(id: element.id, title: title, style: style, items: items, seeAll: element.roomID.map { ShelfSource.room(id: $0).route(title: title) })
    }

    /// Tarjeta destacada: el recurso con el antetítulo, la frase y la imagen que le pone Apple.
    private static func hero(_ element: EditorialElement) -> MediaCard? {
        guard var card = element.contents?.data.first.flatMap(card) else { return nil }
        card.badge = element.badge
        card.subtitle = element.tagline ?? card.subtitle
        card.artwork = artwork(element.artwork) ?? card.artwork
        return card
    }

    /// Enlace a otra página. `nil` si solo se puede abrir en el navegador.
    private static func card(_ link: EditorialLink) -> MediaCard? {
        guard let title = link.label, let source = ShelfSource(link.destination) else { return nil }
        return MediaCard(id: link.url, title: title, route: source.route(title: title))
    }

    /// Sala entera.
    static func room(_ room: EditorialRoom, contents: [Resource], title: String) -> PageContent {
        list(contents, title: room.title ?? title)
    }

    // MARK: «Ver todo»

    /// Lista si todo son canciones; rejilla en los demás casos.
    static func list(_ resources: [Resource], title: String, view: String? = nil) -> PageContent {
        let songs = resources.compactMap { if case .song(let song) = $0 { song } else { nil } }
        if !songs.isEmpty, songs.count == resources.count { return self.songs(songs, title: title) }
        return .grid(title: title, resources.compactMap { card($0, in: view) })
    }

    /// Fila de Inicio entera, que puede venir dividida en secciones con título.
    static func seeAll(_ row: Recommendation, contents: [Resource], title: String) -> PageContent {
        let title = row.title ?? title
        guard !row.sections.isEmpty else { return list(contents, title: title) }
        return home(row.sections, title: title)
    }

    // MARK: Vistas

    static func artist(_ artist: Artist) -> PageContent {
        let shelves = shelves(artist.views.filter { !highlightViews.contains($0.key) }, order: artist.viewOrder) { .artistView(id: artist.id, view: $0) }
        let header = ArtistHeader(
            id: artist.type.isLibrary ? nil : artist.id, name: artist.name, artwork: heroArtwork(artist.wideArtwork ?? artist.artwork),
            playables: playables(artist), motion: MotionSource(.artist, catalogID: artist.id), highlights: highlights(artist)
        )
        return .artist(header, shelves)
    }

    /// Vistas que van en el primer bloque de la página y no en una fila.
    private static let highlightViews: Set<String> = [ViewName.featuredRelease, ViewName.latestRelease, ViewName.topSongs]

    /// Lo destacado y las canciones populares, como en la web de Apple: si Apple ha elegido algo
    /// (`featured-release`) va eso, y si no el último lanzamiento. Sin ninguno, solo las canciones.
    static func highlights(_ artist: Artist, now: Date = .now) -> ArtistHighlights? {
        let release = [ViewName.featuredRelease, ViewName.latestRelease].lazy.compactMap { artist.views[$0].flatMap { release($0, now: now) } }.first
        let songs = artist.views[ViewName.topSongs]
        let rows = (songs?.page.data ?? []).compactMap { resource in track(resource, showsArtwork: true, showsNumber: false).map { ($0, resource) } }
        guard release != nil || !rows.isEmpty else { return nil }
        let title = songs?.title ?? Strings.text("artist.topSongs")
        return ArtistHighlights(
            release: release, title: title, songs: rows.map(\.0), details: rows.map { songDetail($0.1) },
            seeAll: songs?.page.next == nil ? nil : ShelfSource.artistView(id: artist.id, view: ViewName.topSongs).route(title: title)
        )
    }

    private static func release(_ view: ResourceView, now: Date) -> ArtistHighlights.Release? {
        guard let resource = view.page.data.first, let card = card(resource) else { return nil }
        switch resource {
        case .album(let album):
            // Un álbum anunciado llega en la misma vista, con el mismo título, antes de salir.
            let isUpcoming = album.releaseDate.flatMap(Strings.day).map { $0 > now } == true
            return .init(
                heading: isUpcoming ? Strings.text("artist.upcomingRelease") : view.title ?? "", card: card,
                date: album.releaseDate.flatMap { Strings.releaseDate($0, style: .abbreviated) }, detail: album.trackCount.map { Strings.count("count.songs", $0) }
            )
        case .playlist(let playlist):
            return .init(heading: view.title ?? "", card: card, detail: plainText(playlist.description?.short) ?? playlist.curatorName)
        default:
            return nil
        }
    }

    /// El artista ya se sabe: se dice de qué álbum es y de cuándo.
    private static func songDetail(_ resource: Resource) -> String {
        guard case .song(let song) = resource else { return "" }
        return [song.albumName, song.releaseDate.flatMap(APIDate.year).map(String.init)].compactMap(\.self).joined(separator: " · ")
    }

    /// Lo que suena con el botón de reproducir de un artista: lo primero que llegue a sonar.
    ///
    /// Primero lo mismo que en la web de Apple, que es una emisora o un álbum. Esa relación no está
    /// documentada: detrás van su emisora, que sí lo está, y sus canciones más escuchadas, que ya
    /// vienen en la página.
    private static func playables(_ artist: Artist) -> [MediaCard] {
        var cards: [MediaCard] = []
        for content in [artist.playableContent?.data.first, artist.station?.data.first] {
            // Suelen ser la misma emisora: probarla dos veces no sirve de nada.
            if let card = content.flatMap(playable), !cards.contains(where: { $0.id == card.id }) { cards.append(card) }
        }
        let songs = (artist.views[ViewName.topSongs]?.page.data ?? []).compactMap { track($0, showsArtwork: true, showsNumber: false) }.filter(\.isPlayable)
        if !songs.isEmpty { cards.append(MediaCard(id: "top-songs:" + artist.id, title: artist.name, artwork: artwork(artist.artwork), playable: .tracks(songs))) }
        return cards
    }

    private static func playable(_ content: Resource) -> MediaCard? {
        switch content {
        case .station, .album: card(content)
        default: nil
        }
    }

    /// La foto para una cabecera apaisada. La plantilla suele pedir la imagen encajada (`bb`), que
    /// en un hueco ancho obliga a bajar una mucho mayor de lo que se ve; con `sr` el servidor la
    /// recorta y llega justo lo pedido.
    static func heroArtwork(_ artwork: Artwork?) -> ArtworkSpec? {
        guard var spec = self.artwork(artwork) else { return nil }
        for fitted in ["{w}x{h}bb", "{w}x{h}{c}"] {
            spec.urlTemplate = spec.urlTemplate.replacingOccurrences(of: fitted, with: "{w}x{h}sr")
        }
        return spec
    }

    /// Vistas de un artista o del pie de un álbum o playlist, en el orden de Apple. Las vacías se
    /// saltan, y solo hay «Ver todo» si queda algo por ver.
    static func shelves(_ views: [String: ResourceView], order: [String], source: (String) -> ShelfSource) -> [Shelf] {
        let unordered = views.keys.filter { !order.contains($0) }.sorted()
        return (order + unordered).compactMap { name in
            guard let view = views[name] else { return nil }
            let items = view.page.data.compactMap { card($0, in: name) }
            guard !items.isEmpty else { return nil }
            let title = view.title ?? ""
            return Shelf(id: name, title: title, items: items, seeAll: view.page.next == nil ? nil : source(name).route(title: title))
        }
    }

    /// Vistas en las que todo es del mismo artista: repetir su nombre no dice nada.
    private static let sameArtistViews: Set<String> = [
        ViewName.latestRelease, ViewName.topSongs, ViewName.fullAlbums, ViewName.singles, ViewName.moreByArtist,
    ]

    /// Tarjeta dentro de una vista: el subtítulo es el año o el álbum cuando el artista ya se sabe.
    static func card(_ resource: Resource, in view: String?) -> MediaCard? {
        guard var card = card(resource), let view, sameArtistViews.contains(view) else { return card(resource) }
        switch resource {
        case .album(let album): card.subtitle = album.releaseDate.flatMap(APIDate.year).map(String.init) ?? card.subtitle
        case .song(let song): card.subtitle = song.albumName ?? card.subtitle
        default: break
        }
        return card
    }

    // MARK: Listas de éxitos

    static func charts(_ charts: Charts, title: String) -> PageContent {
        let shelves = [ResourceType.songs, .albums, .playlists].flatMap { type in
            charts[type].enumerated().compactMap { index, chart -> Shelf? in
                let items = chart.page.data.compactMap(card)
                return items.isEmpty ? nil : Shelf(id: "\(type.rawValue)-\(index)", title: chart.name, items: items)
            }
        }
        return .shelves(title: title, shelves)
    }

    // MARK: Búsqueda

    /// Categorías que se ven antes de escribir nada, en fichas. Apple las manda en varias secciones, una por
    /// categoría, y solo pone título a la primera: las que no lo traen van con la anterior.
    static func landing(_ landing: SearchLanding, title: String) -> PageContent {
        var shelves: [Shelf] = []
        for section in landing.sections {
            let tiles = section.contents.data.compactMap(tile)
            guard !tiles.isEmpty else { continue }
            if shelves.isEmpty || section.title?.nilIfEmpty != nil {
                shelves.append(Shelf(id: section.id, title: section.title?.nilIfEmpty ?? Strings.text("search.browseCategories"), style: .tiles, items: tiles))
            } else {
                shelves[shelves.count - 1].items += tiles
            }
        }
        return .shelves(title: title, shelves)
    }

    /// Una categoría. Su imagen es cuadrada y la ficha apaisada: la recorta el servidor.
    private static func tile(_ item: SearchLanding.Item) -> MediaCard? {
        switch item {
        case .curator(let curator):
            guard var card = card(.curator(curator)) else { return nil }
            card.artwork = heroArtwork(curator.artwork)
            return card
        case .link(let link):
            return link.link.flatMap { ShelfSource($0.destination) }.map {
                MediaCard(id: link.id, title: link.name, artwork: heroArtwork(link.artwork), route: $0.route(title: link.name))
            }
        }
    }

    /// Una fila por tipo de resultado, en el orden que recomienda Apple.
    static func results(_ results: SearchResults, term: String) -> PageContent {
        let shelves = results.sections.compactMap { section -> Shelf? in
            let isMixed = section.id == "topResults"
            let items = section.page.data.compactMap { isMixed ? cardWithKind($0) : card($0) }
            guard !items.isEmpty else { return nil }
            let title = Strings.text("search." + section.id)
            let seeAll = section.page.next == nil || isMixed ? nil : ShelfSource.searchType(ResourceType(rawValue: section.id), term: term).route(title: title)
            return Shelf(id: section.id, title: title, style: isMixed ? .compact : .cards, items: items, seeAll: seeAll)
        }
        guard !shelves.isEmpty else { return .placeholder(title: term, message: Strings.text("search.empty")) }
        return .shelves(title: term, shelves)
    }

    static func suggestions(_ response: SearchSuggestions) -> [SearchSuggestion] {
        response.suggestions.compactMap { suggestion in
            switch suggestion {
            case .term(let search, let display): .term(search: search, display: display)
            case .resource(let resource): cardWithKind(resource).map(SearchSuggestion.item)
            }
        }
    }

    /// Tarjeta para listas que mezclan tipos: el subtítulo empieza por lo que es, «Canción · ROSALÍA».
    static func cardWithKind(_ resource: Resource) -> MediaCard? {
        guard var card = card(resource) else { return nil }
        let key: String? = switch resource {
        case .song: "kind.song"
        case .album: "kind.album"
        case .artist: "kind.artist"
        case .playlist: "kind.playlist"
        case .station: "kind.station"
        case .musicVideo: "kind.musicVideo"
        default: nil
        }
        card.subtitle = [key.map(Strings.text), card.subtitle].compactMap(\.self).joined(separator: " · ").nilIfEmpty
        return card
    }
}

extension ShelfSource {
    /// `nil` si el enlace no lleva a ninguna página que sepamos pintar.
    init?(_ destination: EditorialLink.Destination) {
        switch destination {
        case .room(let id): self = .room(id: id)
        case .multiroom(let id): self = .multiroom(id: id)
        case .page(let id): self = .editorialPage(id: id)
        case .charts(let genre): self = .charts(genre: genre)
        case .web: return nil
        }
    }
}
