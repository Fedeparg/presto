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
    /// `nil` si no se puede marcar. Solo se conocen las marcadas desde Presto.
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

    public init(id: UUID = UUID(), message: String) {
        self.id = id
        self.message = message
    }
}
