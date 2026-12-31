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
    /// `nil` si no se puede fijar ni desfijar.
    public var pin: LibraryPinState?
    /// Hacia dónde se puede mover la canción dentro de su playlist.
    public var moves: LibraryMoves

    public init(
        membership: Membership? = nil, isFavorite: Bool? = nil, playlists: [LibraryPlaylistChoice]? = nil,
        canRemoveFromPlaylist: Bool = false, canRename: Bool = false, isOwnPlaylist: Bool = false, pin: LibraryPinState? = nil, moves: LibraryMoves = []
    ) {
        self.membership = membership
        self.isFavorite = isFavorite
        self.playlists = playlists
        self.canRemoveFromPlaylist = canRemoveFromPlaylist
        self.canRename = canRename
        self.isOwnPlaylist = isOwnPlaylist
        self.pin = pin
        self.moves = moves
    }
}

/// Si algo está fijado en la barra lateral.
public enum LibraryPinState: Hashable, Sendable {
    case canPin
    case pinned(moves: LibraryMoves)
}

/// Un puesto arriba o abajo en su lista: lo que con el ratón se hace arrastrando.
public struct LibraryMoves: OptionSet, Hashable, Sendable {
    public var rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let up = Self(rawValue: 1)
    public static let down = Self(rawValue: 2)

    /// Lo que puede hacer lo que está en este puesto de una lista.
    public init(at index: Int, of count: Int) {
        self = []
        if index > 0 { insert(.up) }
        if index < count - 1 { insert(.down) }
    }

    /// Lo que pueden hacer juntos varios puestos de una lista. Separados, el primer paso es juntarlos.
    init(of places: IndexSet, in count: Int) {
        self = []
        guard let first = places.first, let last = places.last, places.count < count else { return }
        let isTogether = last - first + 1 == places.count
        if first > 0 || !isTogether { insert(.up) }
        if last < count - 1 || !isTogether { insert(.down) }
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
    case pin
    case unpin
    /// Un puesto arriba o abajo entre los fijados.
    case movePin(LibraryMoves)
    /// Un puesto arriba o abajo en la playlist en la que está la fila.
    case moveInPlaylist(LibraryMoves)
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
