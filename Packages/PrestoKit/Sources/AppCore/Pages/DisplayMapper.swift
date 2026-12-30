import Foundation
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

    /// Tarjeta de un recurso. `nil` para lo que no se sabe pintar.
    static func card(_ resource: Resource) -> MediaCard? {
        switch resource {
        case .album(let album):
            guard !album.isReference else { return nil }
            return MediaCard(id: album.id, title: album.name, subtitle: album.artistName.nilIfEmpty, artwork: artwork(album.artwork), isExplicit: album.contentRating == .explicit, route: .album(id: album.id, library: album.type.isLibrary))
        case .playlist(let playlist):
            guard !playlist.isReference else { return nil }
            return MediaCard(id: playlist.id, title: playlist.name, subtitle: playlist.curatorName?.nilIfEmpty, artwork: artwork(playlist.artwork), route: .playlist(id: playlist.id, library: playlist.type.isLibrary))
        case .station(let station):
            guard !station.isReference else { return nil }
            return MediaCard(id: station.id, title: station.name, subtitle: station.stationProviderName?.nilIfEmpty, artwork: artwork(station.artwork), isExplicit: station.contentRating == .explicit, route: .station(id: station.id))
        case .artist(let artist):
            guard !artist.isReference else { return nil }
            return MediaCard(id: artist.id, title: artist.name, artwork: artwork(artist.artwork ?? artist.catalog?.data.first?.artwork), shape: .circle, route: .artist(id: artist.id, library: artist.type.isLibrary))
        case .song(let song):
            guard !song.isReference else { return nil }
            return MediaCard(id: song.id, title: song.name, subtitle: song.artistName.nilIfEmpty, artwork: artwork(song.artwork), isExplicit: song.contentRating == .explicit)
        case .musicVideo(let video):
            return MediaCard(id: video.id, title: video.name, subtitle: video.artistName.nilIfEmpty, artwork: artwork(video.artwork), isExplicit: video.contentRating == .explicit)
        case .curator(let curator):
            return MediaCard(id: curator.id, title: curator.name, artwork: artwork(curator.artwork))
        case .playlistFolder, .recommendation, .unknown:
            return nil
        }
    }

    /// Fila de canción. `showsArtwork` es `false` dentro de un álbum, donde todas comparten carátula.
    static func track(_ resource: Resource, showsArtwork: Bool, showsNumber: Bool) -> TrackRow? {
        switch resource {
        case .song(let song):
            guard !song.isReference else { return nil }
            return TrackRow(id: song.id, number: showsNumber ? song.trackNumber : nil, title: song.name, artist: song.artistName, album: song.albumName, durationMs: song.durationInMillis, artwork: showsArtwork ? artwork(song.artwork) : nil, isExplicit: song.contentRating == .explicit, isPlayable: song.playParams != nil)
        case .musicVideo(let video):
            return TrackRow(id: video.id, number: showsNumber ? video.trackNumber : nil, title: video.name, artist: video.artistName, album: video.albumName, durationMs: video.durationInMillis, artwork: showsArtwork ? artwork(video.artwork) : nil, isExplicit: video.contentRating == .explicit, isPlayable: video.playParams != nil)
        default:
            return nil
        }
    }

    // MARK: Páginas

    /// Inicio: una fila por recomendación. Las que llegan vacías no se pintan.
    static func home(_ recommendations: [Recommendation], title: String) -> PageContent {
        let shelves = recommendations.compactMap { recommendation -> Shelf? in
            let items = (recommendation.contents?.data ?? []).compactMap(card)
            guard !items.isEmpty else { return nil }
            let shelfTitle = recommendation.title ?? ""
            return Shelf(
                id: recommendation.id,
                title: shelfTitle,
                style: recommendation.displayKind == "MusicNotesHeroShelf" ? .largeCards : .cards,
                items: items,
                seeAll: recommendation.hasSeeAll ? .shelf(id: recommendation.id, title: shelfTitle) : nil
            )
        }
        return .shelves(title: title, shelves)
    }

    static func grid(_ resources: [Resource], title: String) -> PageContent {
        .grid(title: title, resources.compactMap(card))
    }

    static func songs(_ songs: [Song], title: String) -> PageContent {
        .tracks(title: title, songs.compactMap { track(.song($0), showsArtwork: true, showsNumber: false) })
    }

    static func album(_ album: Album, tracks: [Resource]) -> PageContent {
        let rows = tracks.compactMap { track($0, showsArtwork: false, showsNumber: true) }
        // Los álbumes de la biblioteca no traen reseña ni color de fondo: salen del catálogo.
        let catalog = album.catalog?.data.first
        let caption = [album.genreNames.first { $0 != "Music" && $0 != "Música" } ?? album.genreNames.first, (album.releaseDate ?? catalog?.releaseDate).flatMap(APIDate.year).map(String.init)]
            .compactMap(\.self)
            .joined(separator: " · ")
        let header = DetailHeader(
            title: album.name,
            subtitle: album.artistName.nilIfEmpty,
            caption: caption.nilIfEmpty,
            artwork: artwork(album.artwork ?? catalog?.artwork),
            description: plainText((album.editorialNotes ?? catalog?.editorialNotes).flatMap { $0.short ?? $0.standard }),
            footnote: footnote(rows)
        )
        return .detail(header, tracks: rows, more: [])
    }

    static func playlist(_ playlist: Playlist, tracks: [Resource]) -> PageContent {
        let rows = tracks.compactMap { track($0, showsArtwork: true, showsNumber: false) }
        let catalog = playlist.catalog?.data.first
        let notes = playlist.description ?? playlist.editorialNotes ?? catalog?.description ?? catalog?.editorialNotes
        let header = DetailHeader(
            title: playlist.name,
            subtitle: (playlist.curatorName ?? catalog?.curatorName)?.nilIfEmpty,
            artwork: artwork(playlist.artwork ?? catalog?.artwork),
            description: plainText(notes.flatMap { $0.short ?? $0.standard }),
            footnote: footnote(rows)
        )
        return .detail(header, tracks: rows, more: [])
    }

    /// Contenido de una carpeta de playlists, con sus subcarpetas dentro.
    static func sidebar(folder: String, pages: [String: [Resource]], depth: Int = 0) -> [SidebarPlaylist] {
        guard depth < 8 else { return [] }
        return (pages[folder] ?? []).compactMap { resource in
            switch resource {
            case .playlist(let playlist):
                SidebarPlaylist(id: playlist.id, name: playlist.name, route: .playlist(id: playlist.id, library: playlist.type.isLibrary))
            case .playlistFolder(let child):
                SidebarPlaylist(id: child.id, name: child.name, children: sidebar(folder: child.id, pages: pages, depth: depth + 1))
            default:
                nil
            }
        }
    }

    // MARK: Textos

    private static func footnote(_ rows: [TrackRow]) -> String? {
        guard !rows.isEmpty else { return nil }
        return Strings.footnote(songs: rows.count, milliseconds: rows.reduce(0) { $0 + ($1.durationMs ?? 0) })
    }

    /// Las reseñas de Apple traen etiquetas (`<i>`, `<b>`) y entidades HTML.
    static func plainText(_ html: String?) -> String? {
        guard var text = html, !text.isEmpty else { return nil }
        text = text.replacing(/<br\s*\/?>/, with: "\n").replacing(/<[^>]+>/, with: "")
        for (entity, character) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " ")] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
