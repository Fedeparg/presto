import Foundation
import MusicAPI
import Store

// De los recursos de la API a lo que guarda la biblioteca.

extension LibrarySongRecord {
    /// - Parameter addedOrder: puesto por fecha de añadido, o `nil` para conservar el guardado.
    init(librarySong song: Song, addedOrder: Int?) {
        self.init(
            id: song.id, title: song.name, artist: song.artistName, album: song.albumName, albumID: song.albums?.data.first?.id,
            artistIDs: song.artists?.data.map(\.id) ?? [], artwork: song.artwork.map(LibraryArtwork.init), isExplicit: song.contentRating == .explicit,
            discNumber: song.discNumber, trackNumber: song.trackNumber, durationInMillis: song.durationInMillis, genre: mainGenre(song.genreNames),
            releaseDate: song.releaseDate, addedOrder: addedOrder, catalogID: song.catalogID, playParameters: song.playParams.map(LibraryPlayParameters.init)
        )
    }

    /// Pista de una playlist. `nil` si no es una canción ni un vídeo, o si llegó sin datos.
    package init?(playlistTrack resource: Resource) {
        switch resource {
        case .song(let song) where !song.isReference:
            self.init(librarySong: song, addedOrder: nil)
            isInLibrary = false
        case .musicVideo(let video) where !video.isReference:
            self.init(
                id: video.id, isInLibrary: false, title: video.name, artist: video.artistName, album: video.albumName, artwork: video.artwork.map(LibraryArtwork.init),
                isExplicit: video.contentRating == .explicit, discNumber: video.discNumber, trackNumber: video.trackNumber, durationInMillis: video.durationInMillis,
                genre: mainGenre(video.genreNames), releaseDate: video.releaseDate, catalogID: video.playParams?.catalogId,
                playParameters: video.playParams.map(LibraryPlayParameters.init)
            )
        default:
            return nil
        }
    }
}

extension LibraryAlbumRecord {
    init(_ album: Album) {
        let catalog = album.catalog?.data.first
        self.init(
            id: album.id, title: album.name, artist: album.artistName,
            artwork: LibraryArtwork(album.artwork, catalog: catalog?.artwork),
            isExplicit: (album.contentRating ?? catalog?.contentRating) == .explicit, trackCount: album.trackCount, genre: mainGenre(album.genreNames),
            releaseDate: album.releaseDate ?? catalog?.releaseDate, dateAdded: album.dateAdded.flatMap(APIDate.timestamp), catalogID: album.playParams?.catalogId ?? catalog?.id,
            playParameters: album.playParams.map(LibraryPlayParameters.init), notes: (album.editorialNotes ?? catalog?.editorialNotes)?.brief
        )
    }
}

extension LibraryArtistRecord {
    init(_ artist: Artist) {
        let catalog = artist.catalog?.data.first
        self.init(id: artist.id, name: artist.name, catalogID: catalog?.id, artwork: (artist.artwork ?? catalog?.artwork).map(LibraryArtwork.init))
    }
}

extension LibraryPlaylistRecord {
    init(_ playlist: Playlist) {
        let catalog = playlist.catalog?.data.first
        self.init(
            id: playlist.id, name: playlist.name,
            description: (playlist.description ?? playlist.editorialNotes ?? catalog?.description ?? catalog?.editorialNotes)?.brief,
            curator: playlist.curatorName ?? catalog?.curatorName,
            artwork: LibraryArtwork(playlist.artwork, catalog: catalog?.artwork), canEdit: playlist.canEdit, dateAdded: playlist.dateAdded.flatMap(APIDate.timestamp),
            lastModified: playlist.lastModifiedDate, catalogID: playlist.playParams?.globalId, playParameters: playlist.playParams.map(LibraryPlayParameters.init)
        )
    }
}

extension EditorialNotes {
    /// La versión corta si la hay: en pantalla solo caben tres líneas.
    var brief: String? { short ?? standard }
}

extension LibraryArtwork {
    convenience init(_ artwork: Artwork) {
        self.init(urlTemplate: artwork.urlTemplate, width: artwork.width, height: artwork.height, backgroundHex: artwork.bgColor)
    }

    /// La de la biblioteca llega sin el color: lo pone la del catálogo.
    convenience init?(_ own: Artwork?, catalog: Artwork?) {
        guard let artwork = own ?? catalog else { return nil }
        self.init(urlTemplate: artwork.urlTemplate, width: artwork.width, height: artwork.height, backgroundHex: artwork.bgColor ?? catalog?.bgColor)
    }
}

extension LibraryPlayParameters {
    init(_ parameters: PlayParams) {
        self.init(id: parameters.id, kind: parameters.kind, isLibrary: parameters.isLibrary ?? false, catalogID: parameters.catalogId ?? parameters.globalId)
    }
}

/// El género que se enseña. Apple añade a casi todo «Música», que no dice nada.
package func mainGenre(_ names: [String]) -> String? { names.first { $0 != "Music" && $0 != "Música" } ?? names.first }
