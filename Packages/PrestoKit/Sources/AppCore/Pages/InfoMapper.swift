import Foundation
import MusicAPI
import PrestoUI
import Store

/// Lo que la biblioteca local y las respuestas ya guardadas añaden a «Obtener información». Son funciones
/// puras salvo `saved`, que lee de la caché: ninguna le pide nada a Apple.
enum InfoMapper {
    /// De qué se informa, con lo que hace falta para buscarlo.
    enum Subject: Hashable, Sendable {
        case track(TrackRow)
        case album(id: String, isLibrary: Bool)
        case playlist(id: String, isLibrary: Bool)
    }

    /// `nil` para lo que no tiene información: un artista, una emisora, una lista.
    static func subject(of target: LibraryTarget) -> Subject? {
        switch target {
        case .track(let track, _):
            return .track(track)
        case .card(let card):
            if card.route == nil {
                switch card.playable {
                case .track(let track): return .track(track)
                // Como su fila en una lista: se busca por el identificador del catálogo si se sabe.
                case .video(let item): return .track(TrackRow(id: item.catalogID ?? item.id, title: item.title, artist: item.artist, isVideo: true))
                default: return nil
                }
            }
            switch card.route {
            case .album(let id, let isLibrary): return .album(id: id, isLibrary: isLibrary)
            case .playlist(let id, let isLibrary): return .playlist(id: id, isLibrary: isLibrary)
            default: return nil
            }
        }
    }

    // MARK: Biblioteca local

    /// Una canción guardada. Cuántas tiene su disco no se sabe por aquí: `LibraryAlbum.trackCount` solo cuenta
    /// las que están en la biblioteca.
    static func adding(_ song: LibrarySong, to known: ItemInfo) -> ItemInfo {
        var info = known
        info.album = info.album ?? song.album?.nilIfEmpty
        info.trackNumber = info.trackNumber ?? song.trackNumber
        info.discNumber = info.discNumber ?? song.discNumber
        info.durationMs = info.durationMs ?? song.durationInMillis
        info.genre = info.genre ?? song.genre?.nilIfEmpty
        info.releaseDate = info.releaseDate ?? song.releaseDate?.nilIfEmpty
        info.isExplicit = info.isExplicit || song.isExplicit
        info.isInLibrary = info.isInLibrary ?? song.isInLibrary
        return info
    }

    static func adding(_ album: LibraryAlbum, tracks: [LibrarySong], to known: ItemInfo) -> ItemInfo {
        var info = known
        info.artist = info.artist ?? album.artist.nilIfEmpty
        info.trackCount = info.trackCount ?? album.trackCount ?? (tracks.isEmpty ? nil : tracks.count)
        // Con canciones aún sin descargar, la suma se quedaría corta.
        if info.durationMs == nil, !tracks.isEmpty, tracks.count >= album.trackCount ?? 0 { info.durationMs = total(tracks.map(\.durationInMillis)) }
        info.genre = info.genre ?? album.genre?.nilIfEmpty
        info.releaseDate = info.releaseDate ?? album.releaseDate?.nilIfEmpty
        info.dateAdded = info.dateAdded ?? album.dateAdded
        info.isExplicit = info.isExplicit || album.isExplicit
        info.isInLibrary = info.isInLibrary ?? true
        return info
    }

    static func adding(_ playlist: LibraryPlaylist, to known: ItemInfo) -> ItemInfo {
        var info = known
        info.artist = info.artist ?? playlist.curator?.nilIfEmpty
        info.trackCount = info.trackCount ?? playlist.trackCount
        info.dateAdded = info.dateAdded ?? playlist.dateAdded
        info.lastModified = info.lastModified ?? playlist.lastModified.flatMap(APIDate.timestamp)
        info.isInLibrary = info.isInLibrary ?? true
        return info
    }

    // MARK: Páginas del catálogo ya guardadas

    /// La página de un álbum del catálogo. A un álbum le da todo lo suyo; a una canción, su puesto, su disco y lo
    /// de su edición: fecha, sello y copyright. El género también, salvo en una recopilación, que mezcla varios.
    ///
    /// - Parameter trackID: la canción, por su identificador de catálogo.
    static func adding(_ album: Album, to known: ItemInfo, trackID: String?) -> ItemInfo {
        var info = known
        let tracks = album.tracks?.data ?? []
        info.recordLabel = info.recordLabel ?? album.recordLabel
        info.copyright = info.copyright ?? album.copyright
        switch info.kind {
        case .album:
            info.genre = info.genre ?? mainGenre(album.genreNames)
            info.releaseDate = info.releaseDate ?? album.releaseDate
            info.artist = info.artist ?? album.artistName.nilIfEmpty
            info.trackCount = info.trackCount ?? album.trackCount ?? (tracks.isEmpty ? nil : tracks.count)
            info.upc = info.upc ?? album.upc
            if info.audioTraits.isEmpty { info.audioTraits = album.audioTraits }
            info.isSingle = info.isSingle || album.isSingle
            info.isCompilation = info.isCompilation || album.isCompilation
            info.isExplicit = info.isExplicit || album.contentRating == .explicit
            // Solo si están todas: a un álbum muy largo le faltarían las de la página siguiente.
            if info.durationMs == nil, album.tracks?.next == nil, !tracks.isEmpty { info.durationMs = total(tracks.map(duration)) }
        case .song, .musicVideo:
            info.album = info.album ?? album.name.nilIfEmpty
            info.albumReleaseDate = info.albumReleaseDate ?? album.releaseDate
            if !album.isCompilation { info.genre = info.genre ?? mainGenre(album.genreNames) }
            info.composer = info.composer ?? composer(of: trackID, in: tracks)
            let places = tracks.compactMap(place)
            if let trackID, let own = places.first(where: { $0.id == trackID }) {
                info.trackNumber = info.trackNumber ?? own.track
                info.discNumber = info.discNumber ?? own.disc
                if album.tracks?.next == nil { info.trackCount = info.trackCount ?? places.count { $0.disc == own.disc } }
            }
        case .playlist:
            break
        }
        return info
    }

    /// - Parameter trackID: si es de una de sus canciones, cuál: solo da su compositor.
    static func adding(_ playlist: Playlist, to known: ItemInfo, trackID: String? = nil) -> ItemInfo {
        if let trackID {
            var info = known
            info.composer = info.composer ?? composer(of: trackID, in: playlist.tracks?.data ?? [])
            return info
        }
        var info = known
        info.artist = info.artist ?? playlist.curatorName?.nilIfEmpty
        info.trackCount = info.trackCount ?? playlist.trackCount
        info.lastModified = info.lastModified ?? playlist.lastModifiedDate.flatMap(APIDate.timestamp)
        return info
    }

    /// Lo primero de una respuesta guardada, leído y decodificado fuera del hilo principal. `nil` si no está
    /// guardada: no se pide.
    @concurrent
    static func saved<Head: Decodable & Sendable>(_ request: APIRequest<Page<Head>>, context: APIContext, in cache: ResponseCache) async -> Head? {
        guard let hit = try? await cache.loadResponse(forKey: RawRequest(request, context: context).cacheKey) else { return nil }
        return try? request.decode(hit.body).data.first
    }

    // MARK: Piezas

    /// Apple añade a casi todo el género «Música», que no dice nada.
    private static func mainGenre(_ names: [String]) -> String? { names.first { $0 != "Music" && $0 != "Música" } ?? names.first }

    /// La suma, o `nil` si falta alguna: se quedaría corta.
    private static func total(_ durations: [Int?]) -> Int? {
        let known = durations.compactMap(\.self)
        return known.count == durations.count && !known.isEmpty ? known.reduce(0, +) : nil
    }

    private static func composer(of trackID: String?, in tracks: [Resource]) -> String? {
        tracks.lazy.compactMap { if case .song(let song) = $0, song.id == trackID { song.composerName?.nilIfEmpty } else { nil } }.first
    }

    private static func duration(_ resource: Resource) -> Int? {
        switch resource {
        case .song(let song): song.durationInMillis
        case .musicVideo(let video): video.durationInMillis
        default: nil
        }
    }

    private static func place(of resource: Resource) -> (id: String, track: Int?, disc: Int?)? {
        switch resource {
        case .song(let song): (song.id, song.trackNumber, song.discNumber)
        case .musicVideo(let video): (video.id, video.trackNumber, video.discNumber)
        default: nil
        }
    }
}

// MARK: - Créditos

extension InfoMapper {
    /// Los grupos de Apple, en su orden. Sin los que llegan vacíos.
    static func credits(_ groups: [CreditGroup]) -> [CreditSection] {
        groups.filter { !$0.people.isEmpty }.map { group in
            let kind: CreditSection.Kind = switch group.kind {
            case .performers: .performers
            case .writers: .writers
            case .production: .production
            case .other: .other(group.title?.nilIfEmpty)
            }
            // Dos veces la misma persona con lo mismo no dice nada nuevo.
            var seen: Set<CreditSection.Person> = []
            let people = group.people.map { CreditSection.Person(name: $0.name, roles: $0.roles) }.filter { seen.insert($0).inserted }
            return CreditSection(id: group.id, kind: kind, people: people)
        }
    }
}
