import Foundation

/// Lo mínimo para reproducir y mostrar una canción o una emisora.
///
/// No guarda el JSON de la API: `resourceJSON()` reconstruye el recurso más pequeño que
/// MusicKit acepta. Comprobado: basta con `id`, `type` y un `attributes` con los `playParams`
/// (`id` y `kind`); el título y el artista los pone el sistema al resolver la pista. Sin `playParams` decodifica igual, pero al preparar falla con
/// «Playback context not found when setting descriptor».
public struct PlayableTrack: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case song = "songs"
        case librarySong = "library-songs"
        case musicVideo = "music-videos"
        case libraryMusicVideo = "library-music-videos"
        case station = "stations"

        public var isLibrary: Bool { self == .librarySong || self == .libraryMusicVideo }
    }

    /// Los `playParams` de la API que importan para reproducir.
    public struct PlayParams: Sendable, Hashable, Codable {
        public var id: String
        /// `song`, `musicVideo`, `radioStation`…
        public var kind: String
        /// Solo en la biblioteca: el equivalente del catálogo. Las canciones subidas no lo tienen.
        public var catalogID: String?
        public var isLibrary: Bool

        public init(id: String, kind: String, catalogID: String? = nil, isLibrary: Bool = false) {
            self.id = id
            self.kind = kind
            self.catalogID = catalogID
            self.isLibrary = isLibrary
        }
    }

    public var id: String
    public var kind: Kind
    /// `nil` si Apple no deja reproducirla (retirada, no disponible en la región…).
    public var playParams: PlayParams?
    public var title: String
    public var artist: String
    public var album: String
    /// Segundos. `nil` en las emisoras.
    public var duration: TimeInterval?
    /// Plantilla de Apple con `{w}`, `{h}` y `{f}`.
    public var artworkTemplate: String?
    /// Si tiene letra. `nil` si no se sabe, como en las canciones de la biblioteca.
    public var hasLyrics: Bool?
    /// Solo en las emisoras: se emite en directo, sin canciones entre las que moverse. `nil` si no se sabe.
    public var isLive: Bool?

    public init(
        id: String, kind: Kind, playParams: PlayParams?, title: String, artist: String = "", album: String = "",
        duration: TimeInterval? = nil, artworkTemplate: String? = nil, hasLyrics: Bool? = nil, isLive: Bool? = nil
    ) {
        self.id = id
        self.kind = kind
        self.playParams = playParams
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.artworkTemplate = artworkTemplate
        self.hasLyrics = hasLyrics
        self.isLive = isLive
    }

    /// Los vídeos no se reproducen: `MusicVideo` no es `PlayableMusicItem` en macOS.
    public var isPlayable: Bool { playParams != nil && kind != .musicVideo && kind != .libraryMusicVideo }

    /// Misma grabación a efectos de reproducción, aunque una venga del catálogo y otra de la biblioteca.
    public func isSameRecording(as other: PlayableTrack) -> Bool {
        if kind == other.kind, id == other.id { return true }
        guard (kind == .station) == (other.kind == .station) else { return false }
        return catalogIdentity != nil && catalogIdentity == other.catalogIdentity
    }

    /// Si una entrada del reproductor del sistema es esta pista.
    func matches(id entryID: String?, title entryTitle: String) -> Bool {
        entryID.map { $0 == id || $0 == catalogIdentity } ?? false || entryTitle == title
    }

    private var catalogIdentity: String? { kind.isLibrary ? playParams?.catalogID : id }

    /// Recurso mínimo, en el formato de la API, que MusicKit sabe decodificar y reproducir.
    func resourceJSON() throws -> Data {
        guard let playParams else { throw PlayerError.notPlayable(title: title) }
        var params: [String: Any] = ["id": playParams.id, "kind": playParams.kind]
        if playParams.isLibrary { params["isLibrary"] = true }
        if let catalogID = playParams.catalogID { params["catalogId"] = catalogID }
        var attributes: [String: Any] = ["name": title, "playParams": params]
        // Opcionales para reproducir, pero son los que el sistema enseña en «Ahora suena».
        if !artist.isEmpty { attributes["artistName"] = artist }
        if !album.isEmpty { attributes["albumName"] = album }
        if let duration { attributes["durationInMillis"] = Int((duration * 1000).rounded()) }
        return try JSONSerialization.data(withJSONObject: ["id": id, "type": kind.rawValue, "attributes": attributes])
    }
}
