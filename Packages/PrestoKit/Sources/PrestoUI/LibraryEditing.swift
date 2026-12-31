import Foundation

// Contrato de la edición de la biblioteca: qué se puede pedir sobre una fila o una tarjeta.

/// Sobre qué se abre el menú.
public enum LibraryTarget: Hashable, Sendable {
    case track(TrackRow, route: Route)
    case card(MediaCard)
}

public struct LibraryPlaylistChoice: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Qué órdenes tiene sentido ofrecer.
public struct LibraryMenuState: Hashable, Sendable {
    public enum Membership: Hashable, Sendable { case canAdd, canRemove }

    public var membership: Membership?
    /// `nil` si no se puede marcar.
    public var isFavorite: Bool?
    /// Playlists a las que se puede añadir. `nil` si esto no se puede añadir a ninguna.
    public var playlists: [LibraryPlaylistChoice]?
    public var canRemoveFromPlaylist: Bool
    public var canRename: Bool
    /// Es una playlist del usuario: quitarla de la biblioteca es borrarla.
    public var isOwnPlaylist: Bool

    public init(
        membership: Membership? = nil, isFavorite: Bool? = nil, playlists: [LibraryPlaylistChoice]? = nil,
        canRemoveFromPlaylist: Bool = false, canRename: Bool = false, isOwnPlaylist: Bool = false
    ) {
        self.membership = membership
        self.isFavorite = isFavorite
        self.playlists = playlists
        self.canRemoveFromPlaylist = canRemoveFromPlaylist
        self.canRename = canRename
        self.isOwnPlaylist = isOwnPlaylist
    }
}

/// Lo que se sabe de varias canciones a la vez, para ofrecer solo las órdenes que valgan para alguna.
public struct LibrarySelection: Hashable, Sendable {
    /// Las que se pueden quitar de la biblioteca, en su orden y cada una una vez.
    public var removable: [TrackRow]
    /// Alguna no está en la biblioteca y se puede añadir.
    public var canAdd: Bool
    /// Alguna es favorita.
    public var hasFavorite: Bool
    /// Alguna no lo es y se puede marcar.
    public var canFavorite: Bool

    public init(removable: [TrackRow] = [], canAdd: Bool = false, hasFavorite: Bool = false, canFavorite: Bool = false) {
        self.removable = removable
        self.canAdd = canAdd
        self.hasFavorite = hasFavorite
        self.canFavorite = canFavorite
    }

    /// Preguntando por cada una: vale para una fuente que lo tenga todo en memoria.
    public init(of tracks: [TrackRow], menu: (TrackRow) -> LibraryMenuState?) {
        self.init()
        for track in tracks {
            guard !track.isVideo, let state = menu(track) else { continue }
            switch state.membership {
            case .canRemove: if !removable.contains(where: { $0.id == track.id }) { removable.append(track) }
            case .canAdd: canAdd = true
            case nil: break
            }
            switch state.isFavorite {
            case true?: hasFavorite = true
            case false?: canFavorite = true
            case nil: break
            }
        }
    }
}

public enum LibraryCommand: Hashable, Sendable {
    case addToLibrary
    case removeFromLibrary
    case setFavorite(Bool)
    case addToPlaylist(id: String)
    /// Crea una playlist con lo que se haya pulsado dentro.
    case createPlaylist(name: String)
    /// Quita la fila de la playlist en la que está.
    case removeFromPlaylist
    case renamePlaylist(name: String)
}

/// Algo que el usuario tiene que saber: casi siempre, que una orden no ha podido hacerse.
public struct LibraryNotice: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var message: String
    /// Ya se ve en la interfaz: solo hay que decírselo a quien usa VoiceOver.
    public var isSpokenOnly: Bool

    public init(id: UUID = UUID(), message: String, isSpokenOnly: Bool = false) {
        self.id = id
        self.message = message
        self.isSpokenOnly = isSpokenOnly
    }

    /// Apple ha aceptado marcar o desmarcar un favorito. Lo que se ve es la estrella.
    public static func favoriteChanged(_ isFavorite: Bool) -> LibraryNotice {
        LibraryNotice(message: (isFavorite ? L10n.addedToFavorites : .removedFromFavorites).text, isSpokenOnly: true)
    }
}
