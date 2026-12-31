import Engine
import Metrics
import MusicAPI
import Store

extension StateKey where Value == Bool {
    /// Seguir con una emisora cuando se acaba la cola. Se recuerda entre arranques.
    static let playerAutoplay = StateKey("player.autoplay", default: false)
}

/// Con qué se sigue cuando se acaba la cola: la emisora de la última canción.
///
/// Se pide mientras esa canción suena, y solo entonces: así al acabar no hay que esperar a la red, y no se
/// pide nada por las demás canciones de la cola.
@MainActor
final class Autoplay {
    /// Da la emisora de una canción, o `nil` si no la tiene.
    typealias Source = @MainActor (PlayableTrack) async throws -> PlayableTrack?

    private enum Answer {
        case asking(Task<Void, Never>)
        case station(PlayableTrack)
        case none
        case failed
    }

    private let source: Source
    private var song: PlayableTrack.ID?
    private var answer = Answer.none
    /// La cola ya se ha acabado y la emisora no había llegado: a quién dársela.
    private var waiting: (@MainActor (PlayableTrack) -> Void)?

    init(source: @escaping Source) { self.source = source }

    /// Suena la última canción: se pide su emisora, una vez.
    func prepare(after track: PlayableTrack) {
        if track.id != song { ask(for: track) }
    }

    /// La emisora con la que seguir. Si aún no ha llegado, o no se pudo pedir, devuelve `nil` y se la da luego
    /// a `late`.
    func station(after track: PlayableTrack, late: @escaping @MainActor (PlayableTrack) -> Void) -> PlayableTrack? {
        prepare(after: track)
        switch answer {
        case .station(let station): return station
        case .none: return nil
        case .asking: break
        case .failed: ask(for: track)
        }
        waiting = late
        return nil
    }

    /// Ya no hace falta.
    func forget() {
        if case .asking(let task) = answer { task.cancel() }
        (song, answer, waiting) = (nil, .none, nil)
    }

    private func ask(for track: PlayableTrack) {
        forget()
        song = track.id
        answer = .asking(Task { [weak self, source] in
            let result: Answer
            do {
                result = try await source(track).map(Answer.station) ?? .none
                if case .none = result { Metrics.event("player.autoplay", "sin emisora") }
            } catch {
                Metrics.event("player.autoplay", "no ha llegado")
                result = .failed
            }
            guard !Task.isCancelled, let self else { return }
            answer = result
            let waiting = waiting
            self.waiting = nil
            if case .station(let station) = result { waiting?(station) }
        })
    }
}

extension Autoplay {
    /// La emisora que da Apple para una canción. Las de la biblioteca se piden por su número de catálogo; las
    /// que no lo tienen, como las subidas por el usuario, no tienen emisora.
    static func source(access: APIAccess, localCatalogID: @escaping @MainActor (String) -> String?) -> Source {
        { track in
            guard track.kind == .song || track.kind == .librarySong, let song = LyricsSongID(trackIDs: PlayableMapper.rowIDs(of: track)) else { return nil }
            let id: String? = switch song {
            case .catalog(let id): id
            case .library(let id): localCatalogID(id)
            }
            guard let id else { return nil }
            do {
                let page = try await access.ready().client.fetch(.songStation(catalogID: id))
                return page.data.first.flatMap { DisplayMapper.card(.station($0)) }.flatMap(PlayableMapper.station)
            } catch MusicAPIError.http(status: 404, detail: _) {
                return nil
            }
        }
    }
}
