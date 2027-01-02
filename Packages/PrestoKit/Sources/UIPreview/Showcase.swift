import AppKit
import PrestoUI

/// El escaparate: lo que se ve en las capturas del README. Un catálogo inventado de principio a fin,
/// en inglés o en español según el idioma de la app, con carátulas de `GeneratedArtwork`.
///
/// Solo existe con `PRESTO_PREVIEW_ARTWORK=generated`. Los datos de `PreviewData` son para probar
/// (títulos que no caben, canciones repetidas, carátulas que faltan); estos, para enseñar.
///
///     PRESTO_PREVIEW_ARTWORK=generated PRESTO_SNAPSHOT=/tmp/inicio.png PRESTO_ROUTE=home swift run UIPreview
///
/// `PRESTO_SEARCH=night`, con `PRESTO_ROUTE=search`: la captura sale con esos resultados.
@MainActor
enum Showcase {
    nonisolated static let isOn = GeneratedArtwork.isOn
    nonisolated static let isSpanish = Bundle.preferredLocalizations(from: ["en", "es"], forPreferences: Locale.preferredLanguages).first == "es"

    nonisolated static func text(_ english: String, _ spanish: String) -> String { isSpanish ? spanish : english }

    // MARK: Piezas

    static func card(_ index: Int, subtitle: String? = nil, library: Bool = false) -> MediaCard {
        let album = albums[index % albums.count]
        return MediaCard(id: "album-\(index)", title: album.title, subtitle: subtitle ?? album.artistName, artwork: GeneratedArtwork.spec(.cover(index)), route: .album(id: "\(index)", library: library))
    }

    static func artistCard(_ index: Int, library: Bool = false) -> MediaCard {
        MediaCard(id: "artist-\(index)", title: artists[index % artists.count].name, artwork: GeneratedArtwork.spec(.portrait(index)), shape: .circle, route: .artist(id: "\(index)", library: library))
    }

    static func playlistCard(_ index: Int, library: Bool = true) -> MediaCard {
        let playlist = playlists[index % playlists.count]
        return MediaCard(id: "p-\(index)", title: playlist.name, subtitle: playlist.owner, artwork: GeneratedArtwork.spec(.mix(index)), route: .playlist(id: "\(index)", library: library))
    }

    /// El número de la canción decide su letra de mentira (ver `PreviewLyrics.kind`).
    static func track(album index: Int, number: Int, inAlbum: Bool = false) -> TrackRow {
        let album = albums[index % albums.count], serial = index * 100 + number
        return TrackRow(
            id: "track-\(serial)", number: inAlbum ? number : nil, title: songTitle(album: index, number: number), artist: album.artistName, album: album.title,
            durationMs: 152_000 + (serial * 37_123) % 128_000, artwork: inAlbum ? nil : GeneratedArtwork.spec(.cover(index)), isExplicit: serial % 11 == 4,
            albumRoute: .album(id: "\(index)", library: false), artists: [ArtistLink(name: album.artistName, route: .artist(id: "\(album.artist)", library: false))],
            isPopular: inAlbum && number % 5 == 2
        )
    }

    static func songTitle(album index: Int, number: Int) -> String {
        if index % albums.count == 0 { return firstAlbumSongs[(number - 1) % firstAlbumSongs.count] }
        return songs[(index * 11 + number * 5) % songs.count]
    }

    private static func albumIndices(of artist: Int) -> [Int] { albums.indices.filter { albums[$0].artist == artist } }

    private static func shelf(_ id: String, _ title: String, _ indices: some Sequence<Int>) -> Shelf {
        Shelf(id: id, title: title, items: indices.map { card($0) }, seeAll: .shelf(id: id, title: title))
    }

    private static func duration(_ tracks: [TrackRow]) -> String {
        let minutes = tracks.reduce(0) { $0 + ($1.durationMs ?? 0) } / 60_000, hours = minutes / 60
        return hours > 0 ? text("\(hours) hr \(minutes % 60) min", "\(hours) h \(minutes % 60) min") : text("\(minutes) minutes", "\(minutes) minutos")
    }

    // MARK: Páginas

    static func content(for route: Route) -> PageContent {
        switch route {
        case .home: home
        case .browse: .shelves(title: PreviewText.browse, [
            shelf("new", text("New Releases", "Lanzamientos"), 0..<12), shelf("week", text("Albums of the Week", "Los álbumes de la semana"), 12..<24),
            shelf("loved", text("Loved by Listeners", "Los que más gustan"), 24..<36),
        ])
        case .radio: .shelves(title: PreviewText.radio, [Shelf(id: "stations", title: text("Stations for You", "Emisoras para ti"), items: (0..<12).map {
            MediaCard(id: "station-\($0)", title: text("\(artists[$0].name) Station", "Emisora de \(artists[$0].name)"), subtitle: text("Station", "Emisora"), artwork: GeneratedArtwork.spec(.portrait($0)), route: .station(id: "\($0)"))
        })])
        case .search: .shelves(title: PreviewText.search, [Shelf(id: "categories", title: PreviewText.browseCategories, style: .tiles, items: genres.enumerated().map { index, genre in
            MediaCard(id: "genre-\(index)", title: genre, artwork: GeneratedArtwork.spec(.mix(index + 20)), route: .shelf(id: "genre-\(index)", title: genre))
        })])
        case .recentlyAdded: .grid(title: PreviewText.recentlyAdded, albums.indices.map { card($0, library: true) })
        case .libraryArtists: .grid(title: PreviewText.artists, artists.indices.map { artistCard($0, library: true) })
        case .libraryAlbums: .grid(title: PreviewText.albums, albums.indices.sorted { albums[$0].title < albums[$1].title }.map { card($0, library: true) })
        case .librarySongs: .tracks(title: PreviewText.songs, albums.indices.flatMap { album in (1...10).map { track(album: album, number: $0) } }.sorted { $0.title < $1.title })
        case .libraryPlaylists: .grid(title: PreviewText.allPlaylists, playlists.indices.map { playlistCard($0) })
        case .pins: .grid(title: PreviewText.pins, pins)
        case .libraryMusicVideos: .grid(title: PreviewText.musicVideos, (0..<9).map { index in
            let title = songTitle(album: index, number: 2), artist = albums[index].artistName
            return MediaCard(id: "video-\(index)", title: title, subtitle: artist, artwork: GeneratedArtwork.spec(.portrait(albums[index].artist)), shape: .wide, playable: .video(VideoItem(id: "video-\(index)", title: title, artist: artist)))
        })
        case .concert(let id): PreviewConcerts.page(id)
        case .madeForYou: .grid(title: PreviewText.madeForYou, mixes)
        case .album(let id, _): albumPage(Int(id) ?? 0)
        case .playlist(let id, _): playlistPage(Int(id) ?? 0)
        case .artist(let id, library: false): artistPage((Int(id) ?? 0) % artists.count)
        case .artist(let id, library: true):
            .grid(title: artists[(Int(id) ?? 0) % artists.count].name, albumIndices(of: (Int(id) ?? 0) % artists.count).map { card($0, library: true) })
        case .station: .placeholder(title: text("Station", "Emisora"), message: "")
        case .shelf(let id, _) where id.hasPrefix("search:"): searchResults(String(id.dropFirst("search:".count)))
        case .shelf(_, let title): .grid(title: title, albums.indices.map { card($0) })
        }
    }

    private static var mixes: [MediaCard] {
        mixNames.enumerated().map { index, mix in
            MediaCard(id: "mix-\(index)", title: mix.name, subtitle: mix.detail, artwork: GeneratedArtwork.spec(.mix(index)), route: .playlist(id: "\(index)", library: false), badge: mix.badge)
        }
    }

    private static var home: PageContent {
        .shelves(title: PreviewText.home, [
            Shelf(id: "picks", title: text("Top Picks for You", "Recomendaciones"), style: .largeCards, items: mixes),
            shelf("recent", text("Recently Played", "Escuchado recientemente"), [0, 13, 5, 21, 8, 2, 17, 30, 11, 26]),
            shelf("because", text("More Like Night Tram", "Porque escuchas Night Tram"), [1, 9, 15, 23, 29, 33, 12, 6]),
            shelf("new", text("New Releases for You", "Novedades para ti"), [3, 7, 10, 14, 18, 22, 27, 34]),
        ])
    }

    private static func albumPage(_ index: Int) -> PageContent {
        let album = albums[index % albums.count]
        let tracks = (1...12).map { track(album: index, number: $0, inAlbum: true) }
        let own = albumIndices(of: album.artist).filter { $0 != index % albums.count }
        return .detail(
            DetailHeader(
                title: album.title, subtitle: album.artistName, artists: [ArtistLink(name: album.artistName, route: .artist(id: "\(album.artist)", library: false))],
                caption: "\(genres[album.genre]) · \(album.year)", artwork: GeneratedArtwork.spec(.cover(index)),
                footnote: text("12 songs, ", "12 canciones, ") + duration(tracks) + "\n℗ \(album.year) " + text("Imaginary Records", "Discos Inventados")
            ),
            tracks: tracks,
            more: [shelf("more-\(album.artist)", text("More by \(album.artistName)", "Más de \(album.artistName)"), own), shelf("also", text("You Might Also Like", "También te puede gustar"), (1...10).map { (index + $0 * 5) % albums.count })]
        )
    }

    /// Lo que suena al abrir va en cuarto lugar: el reproductor de mentira empieza por ahí.
    private static func playlistTracks(_ index: Int) -> [TrackRow] {
        (0..<40).map { $0 == 4 && index == 0 ? track(album: 0, number: 2) : track(album: ($0 * 7 + index * 3 + 1) % albums.count, number: 1 + ($0 + index) % 10) }
    }

    /// Con qué se abre el reproductor. `nil` si no se está enseñando el escaparate.
    static var playingPage: PageContent? { isOn ? playlistPage(0) : nil }

    private static func playlistPage(_ index: Int) -> PageContent {
        let playlist = playlists[index % playlists.count], tracks = playlistTracks(index)
        return .detail(
            DetailHeader(
                title: playlist.name, subtitle: playlist.owner, caption: text("Updated Tuesday", "Actualizada el martes"), artwork: GeneratedArtwork.spec(.mix(index)),
                description: text("Songs that never existed, in an order that makes sense after dark.", "Canciones que nunca existieron, en un orden que tiene sentido de noche."),
                footnote: text("\(tracks.count) songs, ", "\(tracks.count) canciones, ") + duration(tracks)
            ),
            tracks: tracks, more: []
        )
    }

    private static func artistPage(_ index: Int) -> PageContent {
        let own = albumIndices(of: index).sorted { albums[$0].year > albums[$1].year }
        let songs = (0..<24).map { track(album: own[$0 % own.count], number: 2 + $0 / own.count) }
        let latest = own[0]
        let highlights = ArtistHighlights(
            release: .init(heading: text("Latest Release", "Último lanzamiento"), card: card(latest), date: text("Nov 13, 2026", "13 nov 2026"), detail: text("12 songs", "12 canciones")),
            title: text("Top Songs", "Canciones más populares"), songs: songs,
            details: songs.enumerated().map { "\($1.album ?? "") · \(albums[own[$0 % own.count]].year)" }, seeAll: .shelf(id: "top-songs", title: text("Top Songs", "Canciones más populares"))
        )
        let station = MediaCard(id: "ra.\(index)", title: artists[index].name, artwork: GeneratedArtwork.spec(.portrait(index)), route: .station(id: "ra.\(index)"))
        return .artist(
            ArtistHeader(id: "\(index)", name: artists[index].name, artwork: GeneratedArtwork.spec(.portrait(index)), playables: [station], highlights: highlights),
            [
                Shelf(id: "albums", title: PreviewText.albums, items: own.map { card($0, subtitle: "\(albums[$0].year)") }),
                Shelf(id: "similar", title: text("Similar Artists", "Artistas similares"), items: (1..<artists.count).map { artistCard((index + $0) % artists.count) }),
                shelf("also", text("You Might Also Like", "También te puede gustar"), (1...10).map { (index + $0 * 5) % albums.count }),
            ]
        )
    }

    private static func searchResults(_ term: String) -> PageContent {
        func matches(_ value: String) -> Bool { value.localizedStandardContains(term) }
        var titles = Set<String>(), sources = Set<String>()
        // Cada canción una vez, y cada una de un disco distinto.
        let found = (1...12).flatMap { number in albums.indices.map { track(album: $0, number: number) } }.filter {
            (matches($0.title) || matches($0.artist)) && !titles.contains($0.title) && !sources.contains($0.album ?? "") && titles.insert($0.title).inserted && sources.insert($0.album ?? "").inserted
        }
        // Primero las canciones que se llaman así y después las del artista.
        let tracks = (found.filter { matches($0.title) } + found.filter { !matches($0.title) }).prefix(12)
        let foundAlbums = albums.indices.filter { matches(albums[$0].title) || matches(albums[$0].artistName) }
        let foundArtists = artists.indices.filter { matches(artists[$0].name) }
        guard !tracks.isEmpty || !foundAlbums.isEmpty else { return .placeholder(title: term, message: text("No results.", "Sin resultados.")) }
        let similar = artists.indices.filter { !foundArtists.contains($0) }
        return .shelves(title: term, [
            Shelf(id: "topResults", title: text("Top Results", "Mejores resultados"), items: foundArtists.prefix(1).map { artistCard($0) } + foundAlbums.prefix(4).map { card($0) }),
            Shelf(id: "songs", title: PreviewText.songs, items: tracks.map { MediaCard(id: "catalog-\($0.id)", title: $0.title, subtitle: $0.artist, artwork: $0.artwork, playable: .track($0)) }, seeAll: .shelf(id: "search-songs", title: PreviewText.songs)),
            Shelf(id: "albums", title: PreviewText.albums, items: foundAlbums.map { card($0) }),
            Shelf(id: "artists", title: PreviewText.artists, items: (foundArtists + similar).map { artistCard($0) }),
        ])
    }

    // MARK: Barra lateral

    private static var pins: [MediaCard] { [card(5, library: true), artistCard(1, library: true), playlistCard(1)] }

    static var sidebar: SidebarContents {
        func row(_ index: Int) -> SidebarPlaylist {
            SidebarPlaylist(id: "p\(index)", name: playlists[index].name, route: .playlist(id: "\(index)", library: true), artwork: GeneratedArtwork.spec(.mix(index)))
        }
        let favorites = SidebarPlaylist(id: "favorites", name: text("Favorite Songs", "Canciones favoritas"), route: .playlist(id: "9", library: true), isFavorites: true)
        let folder = SidebarPlaylist(id: "folder", name: text("Work", "Trabajo"), children: [row(2), row(3)])
        return SidebarContents(
            playlists: [favorites, folder] + [0, 1, 4, 5, 6, 7, 8].map(row),
            pins: pins.compactMap { card in card.route.map { SidebarPin(id: card.id, title: card.title, artwork: card.artwork, shape: card.shape, route: $0) } },
            account: SidebarAccount(name: "Alex Rivera", artwork: GeneratedArtwork.spec(.portrait(10)))
        )
    }

    // MARK: Capturas

    /// Pinta las ventanas como si la app estuviera delante, con sus botones de color y la barra lateral
    /// sin atenuar. Solo cambia el dibujo: ni activa la app ni le quita el foco a la que se esté usando.
    /// No hay forma pública de pedirlo; si un día falta, las capturas salen con la ventana inactiva.
    static func paintAsActive() {
        for window in NSApp.windows where window.styleMask.contains(.titled) {
            // Sin el teclado en la barra lateral, que si no se pinta la sección elegida en azul fuerte. El
            // campo de Buscar sí lo conserva.
            if !(window.firstResponder is NSText) { window.makeFirstResponder(nil) }
            for name in ["acquireMainAppearance", "acquireKeyAppearance"] {
                let selector = NSSelectorFromString(name)
                if window.responds(to: selector) { window.perform(selector) }
            }
        }
    }

    /// Lo que hay que hacer en la ventana antes de fotografiarla.
    static func prepareSnapshot() async {
        // Los botones de las tarjetas y de las filas, como con el ratón encima de todas.
        if ProcessInfo.processInfo.environment["PRESTO_HOVER"] == "1" { UIAutomation.simulatesHover = true }
        guard isOn else { return }
        while UIAutomation.currentRoute == nil { try? await Task.sleep(for: .milliseconds(25)) }
        paintAsActive()
        if let term = ProcessInfo.processInfo.environment["PRESTO_SEARCH"], !term.isEmpty {
            UIAutomation.isSearchingLibrary = false
            UIAutomation.search(term, showsResults: true)
        }
    }
}
