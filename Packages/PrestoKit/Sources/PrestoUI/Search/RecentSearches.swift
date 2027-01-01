import Foundation
import Observation

/// Algo que se ha abierto o se ha puesto a sonar desde Buscar, con lo justo para volver a enseñarlo y a abrirlo sin
/// pedirle nada a nadie.
public struct RecentSearch: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case song, album, artist, playlist, station, video }

    public var kind: Kind
    public var id: String
    public var title: String
    public var artwork: ArtworkSpec?
    public var isExplicit: Bool
    /// Se encontró buscando en la biblioteca.
    public var isLibrary: Bool
    /// La página de un álbum, un artista o una playlist; la del álbum, si es una canción y se sabe.
    public var route: Route?
    /// El de una canción o un vídeo.
    public var artist: String?
    public var album: String?
    public var durationMs: Int?
    /// El de un vídeo en el catálogo.
    public var catalogID: String?
    /// La de una emisora en directo.
    public var isLive: Bool?

    /// Dos veces lo mismo es lo mismo, aunque hayan cambiado sus datos.
    func isSame(as other: RecentSearch) -> Bool { (kind, id, isLibrary) == (other.kind, other.id, other.isLibrary) }

    init(_ track: TrackRow, isLibrary: Bool) {
        (kind, id, title, artwork) = (track.isVideo ? .video : .song, track.id, track.title, track.artwork)
        (isExplicit, self.isLibrary, route) = (track.isExplicit, isLibrary, track.albumRoute)
        (artist, album, durationMs) = (track.artist, track.album, track.durationMs)
    }

    /// `nil` para lo que no se busca: una categoría o una lista.
    public init?(_ card: MediaCard, isLibrary: Bool) {
        if card.route == nil, case .track(var track) = card.playable {
            if track.artwork == nil { track.artwork = card.artwork }
            self = RecentSearch(track, isLibrary: isLibrary)
            return
        }
        switch (card.route, card.playable) {
        case (.album, _): kind = .album
        case (.artist, _): kind = .artist
        case (.playlist, _): kind = .playlist
        case (.station, .station(_, let live)): (kind, isLive) = (.station, live)
        case (.station, _): kind = .station
        case (nil, .video(let video)): (kind, artist, catalogID) = (.video, video.artist, video.catalogID)
        default: return nil
        }
        (id, title, artwork, isExplicit, self.isLibrary, route) = (card.id, card.title, card.artwork, card.isExplicit, isLibrary, card.route)
    }

    /// Como cualquier otra, con lo que es debajo del nombre.
    @MainActor var card: MediaCard {
        var card = MediaCard(id: id, title: title, subtitle: kindName.text, artwork: artwork, shape: kind == .artist ? .circle : .square, isExplicit: isExplicit)
        switch kind {
        // Con la ruta del álbum sería la tarjeta del álbum, y su menú también.
        case .song: card.playable = .track(track)
        case .album, .artist, .playlist: card.route = route
        case .station:
            card.route = route
            if let isLive, case .station(let id) = route { card.playable = .station(id: id, isLive: isLive) }
        case .video: card.playable = .video(VideoItem(id: id, catalogID: catalogID, title: title, artist: artist ?? ""))
        }
        return card
    }

    var track: TrackRow { TrackRow(id: id, title: title, artist: artist ?? "", album: album, durationMs: durationMs, artwork: artwork, isExplicit: isExplicit, albumRoute: route, isVideo: kind == .video) }

    private var kindName: L10n {
        switch kind {
        case .song: .infoSong
        case .album: .infoAlbum
        case .artist: .kindArtist
        case .playlist: .infoPlaylist
        case .station: .kindStation
        case .video: .infoMusicVideo
        }
    }
}

/// Lo último que se ha abierto desde Buscar, para tenerlo a mano antes de escribir nada.
///
/// Solo vive en este Mac: Apple no documenta ninguna lista así, y el texto de Música al borrarla dice que es la «de este
/// dispositivo». Lo encontrado en el catálogo y en la biblioteca va aparte: cada sitio enseña lo suyo.
@MainActor
@Observable
public final class RecentSearches {
    /// Cuántas se recuerdan de cada sitio.
    static let limit = 20

    /// Cambia al cambiar la lista: leerla suscribe a la vista sin que leerla por primera vez cuente como un cambio.
    private var revision = 0
    @ObservationIgnored private var known: [RecentSearch]?
    @ObservationIgnored private let load: () -> [RecentSearch]
    @ObservationIgnored private let save: ([RecentSearch]) -> Void

    /// - Parameters:
    ///   - load: lo guardado. Se pregunta una vez, al hacer falta.
    ///   - save: guarda la lista entera; vacía, la borra. Tiene que volver enseguida.
    public init(load: @escaping () -> [RecentSearch] = { [] }, save: @escaping ([RecentSearch]) -> Void = { _ in }) {
        (self.load, self.save) = (load, save)
    }

    /// Lo guardado, leído de antemano fuera del hilo principal. Si ya ha hecho falta, no cambia nada.
    public func warmUp(_ saved: [RecentSearch]) { if known == nil { known = saved } }

    /// De la última a la primera.
    public var items: [RecentSearch] {
        _ = revision
        if let known { return known }
        let saved = load()
        known = saved
        return saved
    }

    func items(inLibrary isLibrary: Bool) -> [RecentSearch] { items.filter { $0.isLibrary == isLibrary } }

    public func add(_ recent: RecentSearch) {
        var others = 0
        let rest = items.filter { old in
            guard !old.isSame(as: recent) else { return false }
            guard old.isLibrary == recent.isLibrary else { return true }
            others += 1
            return others < Self.limit
        }
        set([recent] + rest)
    }

    func clear(inLibrary isLibrary: Bool) { set(items.filter { $0.isLibrary != isLibrary }) }

    /// La cuenta ya no es la que era.
    public func forget() { set([]) }

    private func set(_ new: [RecentSearch]) {
        guard new != items else { return }
        known = new
        revision += 1
        save(new)
    }
}
