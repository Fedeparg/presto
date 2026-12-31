import Foundation

// Peticiones que cambian la biblioteca. Las formas salen de la documentación de la Apple Music API
// y del JavaScript del cliente web de Apple Music. Se probaron contra la API real el 30-12-2026
// (`docs/fases/fase-5-letras.md`), menos marcar como favorito algo que no sea una canción: eso
// está **sin probar**. Los vídeos se añadieron y se quitaron de verdad el 31-12-2026.

/// Tipos que se pueden añadir a la biblioteca, quitar de ella o marcar como favoritos. Los artistas,
/// solo marcar: a la biblioteca llegan con su música.
public enum LibraryItemType: String, Sendable, Hashable, CaseIterable {
    case songs, albums, playlists, artists
    case musicVideos = "music-videos"
}

/// Una canción o un vídeo al que apunta una playlist.
public struct TrackReference: Sendable, Hashable, Encodable {
    public enum Kind: String, Sendable, Hashable, Encodable {
        case songs
        case librarySongs = "library-songs"
        case musicVideos = "music-videos"
        case libraryMusicVideos = "library-music-videos"
    }

    public let id: String
    public let type: Kind

    public init(id: String, type: Kind) {
        self.id = id
        self.type = type
    }
}

private struct PlaylistBody: Encodable {
    struct Attributes: Encodable {
        var name: String
        var description: String?
        var isPublic: Bool?
    }

    struct Relationships: Encodable {
        struct Tracks: Encodable { var data: [TrackReference] }
        var tracks: Tracks?
        var parent: FolderBody?
    }

    var attributes: Attributes
    var relationships: Relationships?
}

/// La carpeta en la que va algo. Tiene la misma forma al crearlo dentro que al moverlo a ella.
private struct FolderBody: Encodable {
    struct Folder: Encodable {
        var id: String
        var type = "library-playlist-folders"
    }

    var data: [Folder]

    init(_ id: String) { data = [Folder(id: id)] }
}

private struct TracksBody: Encodable {
    var data: [TrackReference]
}

/// Recurso tal como lo nombran las respuestas de las escrituras.
public struct ResourceReference: Decodable, Sendable, Hashable {
    public let id: String
    public let type: String

    public init(id: String, type: String) {
        self.id = id
        self.type = type
    }
}

/// Respuesta de añadir a la biblioteca con `representation=ids`. No está documentada: si no llega
/// así, quien la use se apaña sin ella.
public struct ResourceReferences: Decodable, Sendable, Hashable {
    public let data: [ResourceReference]
}

extension APIWriteRequest where Response == ResourceReferences {
    /// Añade del catálogo a la biblioteca.
    public static func addToLibrary(_ type: LibraryItemType, catalogIDs: [String]) -> Self {
        Self(.post, path: APIPath.library(), parameters: ["ids[\(type.rawValue)]": catalogIDs.joined(separator: ","), "representation": "ids"])
    }
}

extension APIWriteRequest where Response == NoContent {
    /// Quita de la biblioteca. `id` es el de biblioteca (`i.…`, `l.…`, `p.…`), no el de catálogo.
    /// Borrar una playlist propia es esta misma petición.
    public static func removeFromLibrary(_ type: LibraryItemType, id: String) -> Self {
        Self(.delete, path: APIPath.library(type.rawValue, id))
    }

    /// - Parameter isLibraryID: si `id` es de biblioteca y no de catálogo.
    public static func addFavorite(_ type: LibraryItemType, id: String, isLibraryID: Bool) -> Self {
        Self(.post, path: "/v1/me/favorites", parameters: favorite(type, id: id, isLibraryID: isLibraryID))
    }

    public static func removeFavorite(_ type: LibraryItemType, id: String, isLibraryID: Bool) -> Self {
        Self(.delete, path: "/v1/me/favorites", parameters: favorite(type, id: id, isLibraryID: isLibraryID))
    }

    private static func favorite(_ type: LibraryItemType, id: String, isLibraryID: Bool) -> [String: String] {
        ["ids[\(isLibraryID ? "library-" : "")\(type.rawValue)]": id]
    }

    public static func renamePlaylist(id: String, name: String) -> Self {
        Self(.patch, path: APIPath.library("playlists", id), body: PlaylistBody(attributes: .init(name: name)))
    }

    /// Añade al final, en el orden dado.
    public static func addTracks(toPlaylist id: String, _ tracks: [TrackReference]) -> Self {
        Self(.post, path: APIPath.library("playlists", id, "tracks"), parameters: ["representation": "resources"], body: TracksBody(data: tracks))
    }

    /// Sustituye la lista entera de una playlist por la dada, en ese orden: así reordena la web.
    /// Lo que no vaya en la lista sale de la playlist.
    public static func replaceTracks(ofPlaylist id: String, _ tracks: [TrackReference]) -> Self {
        Self(.put, path: APIPath.library("playlists", id, "tracks"), body: TracksBody(data: tracks))
    }

    /// Lleva una playlist a otra carpeta; con `PlaylistFolder.rootID`, la saca de la suya. Apple
    /// tarda unos segundos en enseñar el cambio (hasta 17 en las pruebas).
    public static func movePlaylist(id: String, toFolder folder: String) -> Self {
        Self(.put, path: APIPath.library("playlists", id, "parent"), body: FolderBody(folder))
    }

    /// Lo mismo con una carpeta y todo lo que lleva dentro.
    public static func moveFolder(id: String, toFolder folder: String) -> Self {
        Self(.put, path: APIPath.library("playlist-folders", id, "parent"), body: FolderBody(folder))
    }

    /// Las carpetas llegan con `canEdit: false`, pero Apple deja cambiarles el nombre.
    public static func renameFolder(id: String, name: String) -> Self {
        Self(.patch, path: APIPath.library("playlist-folders", id), body: PlaylistBody(attributes: .init(name: name)))
    }

    /// Borra una carpeta **vacía**. Con algo dentro no se ha probado, y según Apple se borra también: quien la
    /// use tiene que mirar antes su contenido (`libraryPlaylistFolderChildren`).
    public static func removeFolder(id: String) -> Self {
        Self(.delete, path: APIPath.library("playlist-folders", id))
    }

    /// Quita una canción de una playlist. Con `mode=all` se supone que salen todas sus
    /// apariciones: por eso no se ofrece quitar una canción repetida.
    public static func removeTrack(fromPlaylist id: String, _ track: TrackReference) -> Self {
        Self(.delete, path: APIPath.library("playlists", id, "tracks"), parameters: ["ids[\(track.type.rawValue)]": track.id, "mode": "all"])
    }
}

extension APIWriteRequest where Response == Page<Playlist> {
    /// Crea una playlist privada, en la carpeta que se diga o suelta.
    public static func createPlaylist(name: String, description: String? = nil, tracks: [TrackReference] = [], inFolder folder: String? = nil) -> Self {
        let relationships = PlaylistBody.Relationships(tracks: tracks.isEmpty ? nil : .init(data: tracks), parent: folder.map(FolderBody.init))
        return Self(.post, path: APIPath.library("playlists"), body: PlaylistBody(
            attributes: .init(name: name, description: description, isPublic: false),
            relationships: tracks.isEmpty && folder == nil ? nil : relationships
        ))
    }
}

extension APIWriteRequest where Response == Page<PlaylistFolder> {
    /// Crea una carpeta de playlists, dentro de otra o suelta.
    public static func createPlaylistFolder(name: String, inFolder folder: String? = nil) -> Self {
        Self(.post, path: APIPath.library("playlist-folders"), body: PlaylistBody(
            attributes: .init(name: name), relationships: folder.map { .init(parent: FolderBody($0)) }
        ))
    }
}

/// Si algo sigue estando en la biblioteca. Lo borrado sigue contestando 200, pero sin nombre: el código de la
/// respuesta no basta.
public struct LibraryPresence: Decodable, Sendable, Hashable {
    public let exists: Bool

    private struct Item: Decodable, Sendable {
        let name: String?

        init(from decoder: any Decoder) throws {
            name = Fields(container: try decoder.container(keyedBy: JSONKey.self)).nested("attributes").text("name")
        }
    }

    public init(from decoder: any Decoder) throws {
        exists = try Page<Item>(from: decoder).data.contains { $0.name != nil }
    }
}

extension APIRequest where Response == LibraryPresence {
    /// Un 404 también quiere decir que no está.
    public static func libraryPresence(_ type: LibraryItemType, id: String) -> Self { Self(path: APIPath.library(type.rawValue, id)) }
    public static func folderPresence(id: String) -> Self { Self(path: APIPath.library("playlist-folders", id)) }
}

extension APIRequest where Response == ResourceReferences {
    /// Qué elemento de la biblioteca corresponde a uno del catálogo. Hace falta para quitar algo
    /// recién añadido, antes de que la sincronización traiga su identificador.
    public static func libraryCounterpart(_ type: LibraryItemType, catalogID: String) -> Self {
        Self(path: APIPath.catalog(type.rawValue, catalogID, "library"))
    }
}
