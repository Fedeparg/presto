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
    /// Tiene puesto «Sugerir menos». `nil` si no se puede poner: solo se puede en las canciones del catálogo.
    public var isSuggestedLess: Bool?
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
        membership: Membership? = nil, isFavorite: Bool? = nil, isSuggestedLess: Bool? = nil, playlists: [LibraryPlaylistChoice]? = nil,
        canRemoveFromPlaylist: Bool = false, canRename: Bool = false, isOwnPlaylist: Bool = false, pin: LibraryPinState? = nil, moves: LibraryMoves = []
    ) {
        self.membership = membership
        self.isFavorite = isFavorite
        self.isSuggestedLess = isSuggestedLess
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
    /// Alguna tiene puesto «Sugerir menos».
    public var hasSuggestedLess: Bool
    /// Alguna no lo tiene y se le puede poner.
    public var canSuggestLess: Bool

    public init(removable: [TrackRow] = [], canAdd: Bool = false, hasFavorite: Bool = false, canFavorite: Bool = false, hasSuggestedLess: Bool = false, canSuggestLess: Bool = false) {
        self.removable = removable
        self.canAdd = canAdd
        self.hasFavorite = hasFavorite
        self.canFavorite = canFavorite
        self.hasSuggestedLess = hasSuggestedLess
        self.canSuggestLess = canSuggestLess
    }

    /// Preguntando por cada una: vale para una fuente que lo tenga todo en memoria.
    public init(of tracks: [TrackRow], menu: (TrackRow) -> LibraryMenuState?) {
        self.init()
        for track in tracks {
            guard let state = menu(track) else { continue }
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
            switch state.isSuggestedLess {
            case true?: hasSuggestedLess = true
            case false?: canSuggestLess = true
            case nil: break
            }
        }
    }
}

public enum LibraryCommand: Hashable, Sendable {
    case addToLibrary
    case removeFromLibrary
    case setFavorite(Bool)
    /// «Sugerir menos», o deshacerlo. Quita la marca de favorito, y marcar un favorito quita esto.
    case suggestLess(Bool)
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

    public enum Work: Sendable { case began, ended }
    /// Algo que tarda: se ve desde que empieza hasta que llega el mismo aviso diciendo que ha acabado.
    public private(set) var work: Work?

    public init(id: UUID = UUID(), message: String, isSpokenOnly: Bool = false) {
        self.id = id
        self.message = message
        self.isSpokenOnly = isSpokenOnly
    }

    public static func working(_ message: String) -> LibraryNotice {
        var notice = LibraryNotice(message: message)
        notice.work = .began
        return notice
    }

    public var ended: LibraryNotice {
        var notice = self
        notice.work = .ended
        return notice
    }

    /// Apple ha aceptado marcar o desmarcar un favorito. Lo que se ve es la estrella.
    public static func favoriteChanged(_ isFavorite: Bool) -> LibraryNotice {
        spoken((isFavorite ? L10n.addedToFavorites : .removedFromFavorites).text)
    }

    /// Lo mismo con «Sugerir menos», que no se ve en ningún sitio más que en el menú.
    public static func suggestLessChanged(_ isLess: Bool) -> LibraryNotice {
        spoken((isLess ? L10n.suggestLessOn : .suggestLessOff).text)
    }

    /// Se ha puesto la emisora de una canción o de un artista.
    public static func stationPlaying(_ name: String) -> LibraryNotice { spoken(L10n.stationPlaying.text(name)) }

    /// Apple ha aceptado añadir algo a la biblioteca, o quitarlo.
    public static func libraryChanged(added: Bool) -> LibraryNotice { spoken((added ? L10n.addedToLibrary : .removedFromLibrary).text) }

    /// Lo mismo con las canciones de una playlist.
    public static func playlistChanged(_ name: String, added: Bool) -> LibraryNotice { spoken((added ? L10n.addedToPlaylist : .removedFromPlaylist).text(name)) }

    public static func playlistCreated(_ name: String) -> LibraryNotice { spoken(L10n.playlistCreated.text(name)) }
    public static func playlistRenamed(_ name: String) -> LibraryNotice { spoken(L10n.playlistRenamed.text(name)) }

    /// Lo mismo con lo que se organiza en la barra lateral o dentro de una playlist.
    public static func pinChanged(isPinned: Bool) -> LibraryNotice { spoken((isPinned ? L10n.pinned : .unpinned).text) }
    public static func folderCreated(_ name: String) -> LibraryNotice { spoken(L10n.folderCreated.text(name)) }
    public static func folderRenamed(_ name: String) -> LibraryNotice { spoken(L10n.folderRenamed.text(name)) }
    public static var folderDeleted: LibraryNotice { spoken(L10n.folderDeleted.text) }
    public static var moved: LibraryNotice { spoken(L10n.moved.text) }

    /// Se han puesto canciones en la cola: detrás de la que suena o al final.
    public static func queued(_ count: Int, next: Bool) -> LibraryNotice {
        guard count != 1 else { return spoken((next ? L10n.queuedNext : .queuedLast).text) }
        return spoken((next ? L10n.queuedSeveralNext : .queuedSeveralLast).text(count.formatted(.number.locale(L10n.locale))))
    }

    static func spoken(_ message: String) -> LibraryNotice { LibraryNotice(message: message, isSpokenOnly: true) }
}
