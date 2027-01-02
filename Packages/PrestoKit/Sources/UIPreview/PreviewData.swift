import Foundation
import PrestoUI

/// Datos inventados. Los títulos no corresponden a las carátulas, que son imágenes
/// públicas del catálogo elegidas al azar.
enum PreviewData {
    // MARK: Carátulas

    static func artwork(_ index: Int) -> ArtworkSpec? {
        if GeneratedArtwork.isOn { return GeneratedArtwork.spec(.cover(index)) }
        // Una de cada once no tiene carátula y una de cada trece solo tiene color.
        if index % 11 == 7 { return nil }
        let (path, hex) = covers[index % covers.count]
        if index % 13 == 9 { return ArtworkSpec(urlTemplate: "", backgroundHex: hex) }
        return ArtworkSpec(urlTemplate: "https://is1-ssl.mzstatic.com/image/thumb/\(path)/{w}x{h}{c}.{f}", width: 3000, height: 3000, backgroundHex: hex)
    }

    // MARK: Textos

    static let titles = [
        "Neón de madrugada", "Cassette", "La ciudad que no duerme (Edición de aniversario) [Remasterizado 2026]", "Vértigo",
        "Northern Lines", "Azotea", "Un título larguísimo que no cabe de ninguna manera en una tarjeta y tiene que cortarse", "Ámbar",
        "Late Checkout", "Marea baja", "Polaroid", "Sin cobertura", "Glasshouse", "Kilómetro cero", "Ñandú", "Low Battery",
    ]
    static let artists = [
        "Los Faros", "Marta Quiroga", "The Paper Satellites", "Orquesta Imaginaria del Mediterráneo Occidental", "DJ Persiana",
        "Violeta & The Fuses", "Hotel Norte", "Óscar Lindes",
    ]
    static let genres = ["Pop", "Electrónica", "Jazz", "Alternativa", "Clásica"]

    static func title(_ index: Int) -> String { titles[(index * 7 + index / titles.count) % titles.count] }
    static func artist(_ index: Int) -> String { artists[(index * 5 + index / artists.count) % artists.count] }

    // MARK: Tarjetas

    static func album(_ index: Int, library: Bool = false) -> MediaCard {
        MediaCard(id: "album-\(index)", title: title(index), subtitle: artist(index), artwork: artwork(index), isExplicit: index % 5 == 2, route: .album(id: "\(index)", library: library), motion: PreviewMotion.coversEverything ? MotionSource(kind: .album, id: PreviewMotion.cardPrefix + "\(index)") : nil)
    }

    static func artistCard(_ index: Int) -> MediaCard {
        MediaCard(id: "artist-\(index)", title: "\(artist(index)) \(index)", artwork: artwork(index), shape: .circle, route: .artist(id: "\(index)", library: true))
    }

    static func station(_ index: Int) -> MediaCard {
        MediaCard(id: "station-\(index)", title: "Emisora \(index + 1)", subtitle: genres[index % genres.count], artwork: artwork(index + 2), route: .station(id: "\(index)"))
    }

    static func shelf(_ index: Int, title: String, count: Int = 20, seeAll: Bool = true) -> Shelf {
        Shelf(id: "shelf-\(index)", title: title, items: (0..<count).map { album(index * 31 + $0) }, seeAll: seeAll ? .shelf(id: "\(index)", title: title) : nil)
    }

    static var home: PageContent {
        let picks = (0..<8).map { index in
            // Como en la portada de verdad: una mezcla lleva su nombre en la imagen, y una emisora puede estar en directo.
            MediaCard(
                id: "pick-\(index)", title: ["Hecho para ti", "Energía", "Marta Quiroga y artistas similares", "Lo mejor de 2026"][index % 4],
                subtitle: ["Los Faros, Hotel Norte, DJ Persiana, Óscar Lindes, Violeta & The Fuses y más", "No bajes el ritmo.", nil, "Las canciones del año."][index % 4],
                artwork: artwork(index * 3 + 1), route: .playlist(id: PreviewMotion.mixPrefix + "\(index)", library: false),
                badge: ["Mix personal", "Para tu estado de ánimo", "Emisora", nil][index % 4],
                motion: MotionSource(kind: .playlist, id: PreviewMotion.mixPrefix + "\(index)"),
                showsTitle: index % 4 != 0, airing: index == 2 ? DateInterval(start: .now - 3600, duration: 86400) : nil
            )
        }
        // La primera fila repite elementos a propósito: la API real también lo hace.
        var recent = shelf(1, title: "Escuchado recientemente")
        recent.items.insert(recent.items[2], at: 0)
        // Una mezcla puede estar en una fila normal.
        recent.items[1].route = .playlist(id: PreviewMotion.smallMix, library: false)
        recent.items[1].motion = MotionSource(kind: .playlist, id: PreviewMotion.smallMix)
        return .shelves(title: PreviewText.home, [Shelf(id: "picks", title: "Recomendaciones", style: .largeCards, items: picks), recent, PreviewConcerts.shelf]
            + (2..<14).map { shelf($0, title: ["Novedades para ti", "Más de Los Faros", "Para concentrarse", "Porque escuchas jazz"][$0 % 4], seeAll: $0 % 3 != 0) })
    }

    // MARK: Canciones

    static func track(_ index: Int, number: Int? = nil, artist: String? = nil, artists: [Int]? = nil, album: String? = nil, hasArtwork: Bool = true) -> TrackRow {
        TrackRow(
            id: "track-\(index)", number: number, title: title(index + 3), artist: artist ?? self.artist(index), album: title(index / 9),
            durationMs: index % 97 == 50 ? 4_329_000 : 121_000 + (index * 37_123) % 240_000,
            artwork: hasArtwork ? artwork(index / 9) : nil, isExplicit: index % 6 == 1, isPlayable: index % 17 != 11,
            // De una de cada siete no se sabe hasta que se pregunta (ver `PreviewSource.findLinks`).
            albumRoute: index % 7 == 3 && album == nil ? nil : .album(id: album ?? "\(index / 9)", library: false),
            artists: index % 7 == 3 && album == nil ? [] : (artists ?? [index]).map { ArtistLink(name: self.artist($0), route: .artist(id: "\($0)", library: false)) },
            genre: index % 23 == 5 ? nil : genres[index / 9 % genres.count],
            // Only in an album, as Apple sends it.
            isPopular: number != nil && !hasArtwork && index % 14 % 5 == 2
        )
    }

    /// Alguna no ha sonado nunca.
    static func plays(_ index: Int) -> Int { index * 7_919 % 163 }

    static func songs(_ count: Int) -> PageContent { .tracks(title: PreviewText.songs, (0..<count).map { track($0) }) }

    /// Uno de cada diez lo firman dos artistas.
    static func albumPage(_ id: String) -> PageContent {
        if id == "doble" { return doubleAlbumPage }
        let index = Int(id) ?? 0
        var more = [shelf(40 + index % 7, title: "Más de \(artist(index))"), shelf(50 + index % 7, title: "También te puede gustar", seeAll: false)]
        if id == PreviewMotion.shelfAlbum {
            for item in more[0].items.indices { more[0].items[item].motion = MotionSource(kind: .album, id: PreviewMotion.cardPrefix + "\(item)") }
        }
        let artists = index % 10 == 9 ? [index, index + 1] : [index]
        let signature = artists.map(artist).joined(separator: " y ")
        let tracks = (0..<14).map { track(index * 14 + $0, number: $0 + 1, artist: $0 == 4 ? "\(artist(index)) y \(artist(index + 1))" : artist(index), artists: $0 == 4 ? [index, index + 1] : [index], album: id, hasArtwork: false) }
        return .detail(
            DetailHeader(title: title(index), subtitle: signature, artists: artists.map { ArtistLink(name: artist($0), route: .artist(id: "\($0)", library: false)) }, caption: "\(genres[index % genres.count]) · \(1998 + index % 28)", artwork: artwork(index), footnote: "14 canciones, 53 minutos\n℗ \(1998 + index % 28) Discos Inventados", motion: MotionSource(kind: .album, id: id)),
            tracks: tracks,
            more: more
        )
    }

    /// Un artista de la biblioteca, con de uno a siete álbumes. Uno de cada cinco no está en el catálogo.
    static func savedArtist(_ id: String) -> PageContent {
        let index = Int(id) ?? 0, name = "\(artist(index)) \(index)"
        let albums = (0..<1 + index % 7).map { place in
            let number = index * 7 + place
            var card = album(number, library: true)
            card.subtitle = name
            let songs = (0..<[14, 5, 1][place % 3]).map { track(number * 14 + $0, number: $0 + 1, artist: $0 == 4 ? "\(name) y \(artist(number + 1))" : name, artists: [index], album: "\(number)") }
            return SavedArtist.Album(card: card, caption: "\(genres[number % genres.count]) · \(2026 - place * 2)", tracks: songs)
        }
        let songs = albums.reduce(0) { $0 + $1.tracks.count }
        return .libraryArtist(SavedArtist(
            card: MediaCard(id: id, title: name, artwork: artwork(index), shape: .circle, route: .artist(id: id, library: index % 5 == 4)),
            summary: "\(albums.count) \(albums.count == 1 ? "álbum" : "álbumes"), \(songs) canciones", albums: albums
        ))
    }

    /// Dos discos, con una descripción larga y alguna canción explícita.
    private static var doubleAlbumPage: PageContent {
        let tracks = [(1, 0..<9), (2, 0..<7)].flatMap { disc, songs in
            songs.map { song in
                var row = track(3_000 + disc * 20 + song, number: song + 1, artist: artist(28), artists: [28], album: "doble", hasArtwork: false)
                row.place = AlbumPlace(disc: disc, track: song + 1)
                return row
            }
        }
        return .detail(
            DetailHeader(
                title: "Marea baja (Edición de aniversario)", subtitle: artist(28), artists: [ArtistLink(name: artist(28), route: .artist(id: "28", library: false))], caption: "Pop · 2019", artwork: artwork(28),
                description: Array(repeating: "Un álbum inventado que cuenta, canción a canción, una temporada en un pueblo sin mar que se empeña en tenerlo.", count: 9).joined(separator: " "),
                footnote: "16 canciones, 58 minutos"
            ),
            tracks: tracks, more: []
        )
    }

    static func playlistPage(_ id: String) -> PageContent {
        if id == "vacia" { return .detail(DetailHeader(title: "Para el viaje", subtitle: "Laura Ejemplo"), tracks: [], more: []) }
        let index = Int(id) ?? 0
        return .detail(
            DetailHeader(title: "Lista \(id)", subtitle: "Apple Music", caption: "Actualizada el martes", artwork: artwork(index * 3 + 1), description: "Una selección inventada con canciones que no existen, en un orden pensado para comprobar que la descripción ocupa varias líneas y se corta cuando ya no cabe en la cabecera de la página.", footnote: "100 canciones, 6 horas 12 minutos", motion: MotionSource(kind: .playlist, id: id)),
            // La canción 5 está repetida: en una playlist es legal.
            tracks: (0..<100).map { track($0 == 8 ? 5 : $0 * 9) }, more: []
        )
    }

    // MARK: Búsqueda

    /// Las categorías que se ven antes de escribir.
    static var searchLanding: PageContent {
        .shelves(title: PreviewText.search, [Shelf(id: "categories", title: PreviewText.browseCategories, style: .tiles, items: (0..<22).map { index in
            MediaCard(id: "genre-\(index)", title: genres[index % genres.count], artwork: artwork(index * 4 + 2), route: .shelf(id: "\(index)", title: genres[index % genres.count]))
        })])
    }

    static func searchResults(_ term: String) -> PageContent {
        if term.contains("zzz") { return .placeholder(title: term, message: "Sin resultados.") }
        let songs = (0..<12).map { index in
            let row = track(5000 + index)
            return MediaCard(id: "catalog-\(row.id)", title: row.title, subtitle: row.artist, artwork: row.artwork, playable: .track(row))
        }
        return .shelves(title: term, [
            Shelf(id: "topResults", title: "Resultados principales", style: .compact, items: [
                topResult(artistCard(3), PreviewText.artist), topResult(album(70), PreviewText.album),
                topResult(MediaCard(id: "top-song", title: songs[0].title, subtitle: songs[0].subtitle, artwork: songs[0].artwork, isExplicit: true, playable: songs[0].playable), PreviewText.song),
                topResult(album(71), PreviewText.album),
            ]),
            Shelf(id: "songs", title: songsTitle, items: songs, seeAll: .shelf(id: "search-songs:\(term)", title: songsTitle)),
            shelf(71, title: PreviewText.albums),
            Shelf(id: "artists", title: PreviewText.artists, items: (10..<22).map(artistCard)),
        ])
    }

    private static func topResult(_ card: MediaCard, _ kind: String) -> MediaCard {
        var card = card
        card.subtitle = [kind, card.subtitle].compactMap(\.self).joined(separator: " · ")
        return card
    }

    private static var songsTitle: String { PreviewText.songs }

    // MARK: Artista

    /// Con qué se llena el botón de un artista: su emisora, un álbum (`con-album`) o, sin ninguna de
    /// las dos cosas, sus canciones (`sin-emisora`).
    private static func artistPlayable(_ id: String, _ index: Int) -> MediaCard {
        switch id {
        case "con-album": album(5)
        case "sin-emisora": MediaCard(id: "top-songs:\(id)", title: artist(index), playable: .tracks((0..<10).map { track(500 + $0) }))
        default: MediaCard(id: "ra.a-\(id)", title: artist(index), artwork: artwork(index), route: .station(id: "ra.a-\(id)"))
        }
    }

    /// Un lanzamiento y 24 canciones. `sin-lanzamiento`: solo canciones; `con-playlist`: lo destacado es
    /// una playlist; `con-2`: dos canciones; `sin-foto`: ni una cosa ni la otra.
    private static func highlights(_ id: String, _ index: Int) -> ArtistHighlights? {
        guard id != "sin-foto" else { return nil }
        let songs = (0..<(id == "con-2" ? 2 : 24)).map { track(700 + index * 30 + $0 * 9, artist: artist(index)) }
        let release: ArtistHighlights.Release? = switch id {
        case "sin-lanzamiento": nil
        case "con-playlist":
            .init(heading: "Playlist destacada", card: MediaCard(id: "pl.3", title: "\(artist(index)): imprescindibles", artwork: artwork(44), route: .playlist(id: "3", library: false)), detail: "Una selección inventada con lo mejor de una carrera que nunca existió.")
        default:
            .init(heading: "Último lanzamiento", card: album(90 + index), date: "24 sept 2026", detail: "16 canciones")
        }
        return ArtistHighlights(
            release: release, title: "Top canciones", songs: songs, details: songs.enumerated().map { "\($1.album ?? "") · \(2026 - $0)" },
            seeAll: songs.count < 24 ? nil : .shelf(id: "top-songs", title: "Top canciones")
        )
    }

    /// Artista del catálogo, con foto apaisada: una carátula que el servidor recorta.
    static func artistPage(_ id: String) -> PageContent {
        let index = Int(id) ?? 0
        let (path, hex) = covers[(index * 7 + 3) % covers.count]
        let photo = ArtworkSpec(urlTemplate: "https://is1-ssl.mzstatic.com/image/thumb/\(path)/{w}x{h}sr.{f}", width: 3000, height: 3000, backgroundHex: hex)
        return .artist(ArtistHeader(id: id, name: artist(index), artwork: id == "sin-foto" ? nil : photo, playables: [artistPlayable(id, index)], motion: MotionSource(kind: .artist, id: id), highlights: highlights(id, index)), (60..<64).map { shelf($0, title: ["Álbumes", "Sencillos", "Apariciones", "Artistas similares"][$0 % 4]) }
            + [Shelf(id: "videos", title: "Videoclips", items: (0..<8).map(video))])
    }

    // MARK: Barra lateral

    /// La primera es una de las playlists de más abajo: las dos filas abren la misma página.
    static let pins: [MediaCard] = [playlistCard(24), album(12, library: true), artistCard(5), album(31, library: true)]

    static let sidebarPins = pins.compactMap { card in card.route.map { SidebarPin(id: card.id, title: card.title, artwork: card.artwork, shape: card.shape, route: $0) } }

    static func video(_ index: Int) -> MediaCard {
        // El 4 no se puede ver, como los que están en la biblioteca y ya no en el catálogo; el 5 falla al abrirlo.
        MediaCard(
            id: "video-\(index)", title: title(index), subtitle: artist(index), artwork: index == 3 ? nil : artwork(index + 7), shape: .wide, isExplicit: index % 5 == 2,
            playable: index == 4 ? nil : .video(VideoItem(id: index == 5 ? PreviewVideo.failingID : "video-\(index)", title: title(index), artist: artist(index)))
        )
    }

    static func playlistCard(_ index: Int) -> MediaCard {
        MediaCard(id: "p-\(index)", title: String(titles[index % titles.count].prefix(18)), subtitle: artist(index), artwork: artwork(index), route: .playlist(id: "\(index)", library: true))
    }

    static let account = SidebarAccount(name: "Laura Ejemplo")
    /// Como en la biblioteca de verdad, cada playlist se llama igual aquí que en su ruta. Del usuario es una de cada tres.
    static let playlists: [SidebarPlaylist] = [
        SidebarPlaylist(id: "20", name: "Canciones favoritas", route: .playlist(id: "20", library: true), artwork: artwork(20), isFavorites: true),
        SidebarPlaylist(id: "f1", name: "Trabajo", children: [
            SidebarPlaylist(id: "21", name: "Concentración", route: .playlist(id: "21", library: true), artwork: artwork(21)),
            SidebarPlaylist(id: "f2", name: "Reuniones", children: [SidebarPlaylist(id: "22", name: "Espera telefónica", route: .playlist(id: "22", library: true))]),
        ]),
        SidebarPlaylist(id: "23", name: "Una playlist con un nombre demasiado largo para la barra", route: .playlist(id: "23", library: true), canEdit: true),
    ] + (4..<30).map { SidebarPlaylist(id: "\(20 + $0)", name: "\(titles[$0 % titles.count].prefix(18))", route: .playlist(id: "\(20 + $0)", library: true), artwork: $0 % 5 == 0 ? nil : artwork(20 + $0), canEdit: $0 % 3 == 0) }
        + [SidebarPlaylist(id: "f3", name: "Carpeta vacía")]

    // MARK: Imágenes públicas del catálogo

    private static let covers: [(path: String, hex: String)] = [
        ("Features115/v4/34/8d/c7/348dc71c-d75e-9baf-671a-994e9e74b018/dj.pimdxdmf.jpg", "392427"),
        ("Music/de/6b/6b/mzi.ecxzkvwj.jpg", "673e0f"),
        ("Music/de/e6/84/mzi.psswyxnl.jpg", "2f0d16"),
        ("Music1/v4/5d/24/82/5d2482e3-ed67-d783-c93e-b0777ae6112a/dj.lrxacdeu.jpg", "31332d"),
        ("Music112/v4/21/08/b3/2108b3bd-bea0-5a50-a46c-593de28b95c9/8445162793599.jpg", "8e211d"),
        ("Music112/v4/ab/d1/b4/abd1b4e7-4bea-812e-a198-0e9544e6218a/196589240620.jpg", "5e3530"),
        ("Music112/v4/e9/cd/67/e9cd6706-53de-06bd-f604-e6076a6ca6e6/cover.jpg", "1a68c1"),
        ("Music114/v4/eb/83/55/eb8355a8-bbf2-be7c-24a0-1794f18c6018/0724356356252_1401x1401_300dpi.tif", "484e4e"),
        ("Music115/v4/25/ca/5d/25ca5d71-5cd3-b249-8ddf-e8e3b8b761a3/stranger-things-volume-one_3000.jpg", "403b43"),
        ("Music115/v4/8e/d0/68/8ed068f1-0309-f6cb-27da-0fb10a4b8b0f/cover.jpg", "2f2369"),
        ("Music115/v4/ad/8c/1c/ad8c1cf2-e8d9-8bdd-13cc-7532736484a3/20UM1IM11916.rgb.jpg", "0b222b"),
        ("Music115/v4/e8/43/5f/e8435ffa-b6b9-b171-40ab-4ff3959ab661/886443919266.jpg", "282a2b"),
        ("Music116/v4/86/b1/92/86b192cf-ceb6-6e51-9361-dc4a35e95d22/196589921154.jpg", "242630"),
        ("Music116/v4/a0/68/f1/a068f1c4-4f74-75ca-84be-241e74dcff04/8447053004142.jpg", "674e43"),
        ("Music116/v4/a2/2e/1d/a22e1d4a-7ead-1984-11b0-47c6f9bbfe2f/cover.jpg", "2d2750"),
        ("Music116/v4/aa/68/5d/aa685d79-3be2-21c1-07ee-1c6ca91db66f/8445162513371.jpg", "58111a"),
        ("Music116/v4/dc/68/45/dc684589-af57-6895-1177-4f2acbb93e47/190296240911.jpg", "372b2c"),
        ("Music116/v4/e9/a6/6b/e9a66bc9-b3cb-bb45-dcc8-8c9b5ad50a41/3149028144499_cover.jpg", "928f84"),
        ("Music118/v4/00/e1/4c/00e14c7d-5c1c-3e3a-fe88-1623050f57ac/192562332887.jpg", "453052"),
        ("Music118/v4/f3/ff/7d/f3ff7d57-3d4c-4ca6-45df-11dcd1fcfe3a/00050087237196.rgb.jpg", "0b1b21"),
        ("Music118/v4/f7/58/57/f75857a3-0c71-0e66-c5f3-b16495347c5d/192650423930_cover.jpg", "2a2b37"),
        ("Music122/v4/b7/b0/a5/b7b0a5d5-e487-4dcb-f0b5-04d16c78f693/22UMGIM89320.rgb.jpg", "403c11"),
        ("Music122/v4/e3/e8/a8/e3e8a811-eea0-302f-97ea-44dbeca77034/197187341771.jpg", "2e3248"),
        ("Music124/v4/a1/35/fe/a135fe18-654d-9f23-4235-c06614add855/886447942017.jpg", "2d322c"),
        ("Music124/v4/e3/be/4e/e3be4e3c-f351-f1ff-66a8-5f322b1660cd/cover.jpg", "475857"),
        ("Music124/v4/fd/c3/66/fdc36632-b2b6-b235-f8e2-1b409f281a24/190295642181.jpg", "383025"),
        ("Music125/v4/44/80/dd/4480dd33-d081-c6ed-6999-d656e1dff043/889845978152.jpg", "c28145"),
        ("Music125/v4/65/03/f6/6503f609-b869-ced5-f385-1151cf5573dd/190394394837.jpg", "436989"),
        ("Music125/v4/94/0d/53/940d5399-cd11-e79a-a85a-74a968cb515e/cover.jpg", "f16e70"),
        ("Music125/v4/a2/ec/c0/a2ecc085-c351-32f1-5688-82d34053d52a/6637.jpg", "45234d"),
        ("Music126/v4/24/48/5f/24485f93-6a25-4695-f45e-f8d506e62dca/8445162613989.jpg", "c8b3b1"),
        ("Music126/v4/25/4e/a6/254ea699-44f9-ac13-9d47-866eca8fb766/23UMGIM16072.rgb.jpg", "685953"),
        ("Music128/v4/0e/4e/60/0e4e604b-d28f-bf71-03e8-2ed4a096047b/artwork.jpg", "eda8b0"),
        ("Music128/v4/ce/c6/9e/cec69efe-daa4-b308-905d-ec43844202e4/00028943900621.rgb.jpg", "554f41"),
        ("Music128/v4/d2/30/e3/d230e3b9-e3ad-026a-ee3b-3d83002907ae/artwork.jpg", "5b3c75"),
        ("Music211/v4/0f/48/04/0f480457-2db6-2f95-f81c-5ca241b386fb/26UM1IM26613.rgb.jpg", "5c4e20"),
        ("Music211/v4/3a/37/1a/3a371a7e-33fe-85db-0616-0c57ef26fb42/13UAEIM06265.rgb.jpg", "497894"),
        ("Music211/v4/69/9c/b5/699cb5d6-115c-ff73-9d26-e57ea4350d72/887828031795.png", "202729"),
        ("Music211/v4/8e/e2/89/8ee28904-0821-610d-5011-a61845f62756/075679926951.jpg", "1a1717"),
        ("Music211/v4/94/13/ff/9413ffa2-c0a0-9a6c-d0a2-ca17672e472b/8436548899509.jpg", "633756"),
    ]
}

/// Títulos de página en el idioma del sistema, como los daría la app real.
enum PreviewText {
    static let isSpanish = Bundle.preferredLocalizations(from: ["en", "es"], forPreferences: Locale.preferredLanguages).first == "es"
    static let home = isSpanish ? "Inicio" : "Home"
    static let browse = isSpanish ? "Novedades" : "New"
    static let radio = "Radio"
    static let search = isSpanish ? "Buscar" : "Search"
    static let recentlyAdded = isSpanish ? "Añadido recientemente" : "Recently Added"
    static let artists = isSpanish ? "Artistas" : "Artists"
    static let albums = isSpanish ? "Álbumes" : "Albums"
    static let songs = isSpanish ? "Canciones" : "Songs"
    static let libraryMix = isSpanish ? "Mezcla de tu biblioteca" : "Library Mix"
    static let pins = isSpanish ? "Fijados" : "Pins"
    static let musicVideos = isSpanish ? "Videoclips" : "Music Videos"
    static let madeForYou = isSpanish ? "Hecho para ti" : "Made for You"
    static let browseCategories = isSpanish ? "Explorar categorías" : "Browse Categories"
    static let artist = isSpanish ? "Artista" : "Artist"
    static let album = isSpanish ? "Álbum" : "Album"
    static let song = isSpanish ? "Canción" : "Song"
    static let allPlaylists = isSpanish ? "Todas las playlists" : "All Playlists"
}
