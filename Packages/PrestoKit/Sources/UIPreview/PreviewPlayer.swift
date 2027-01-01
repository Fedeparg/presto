import Foundation
import PrestoUI

/// Reproductor de mentira: lleva la cola, el tiempo, el volumen y los estados de carga
/// como los llevará el de verdad, pero no suena nada.
@MainActor
final class PreviewPlayer {
    static let shared = PreviewPlayer()

    let model = PlayerBarModel()
    /// Lo que tarda en «empezar a sonar» una canción.
    var loadTime: Duration = .milliseconds(400)
    /// Acciones recibidas de la interfaz, para la prueba automática.
    private(set) var log: [String] = []
    private(set) lazy var lyrics = PreviewLyrics(model: model)

    /// Identificador de canción de cada entrada de la cola.
    private var trackIDs: [QueueEntry.ID: String] = [:]
    private var nextEntry = 0
    /// La tarjeta desde la que se puso lo que suena.
    private var sourceMark: String?
    /// Fin de la carga o de la canción, lo que toque.
    private var pending: Task<Void, Never>?

    private init() {
        model.volume = 0.6
        model.actions = PlayerBarActions(
            togglePlayPause: { [unowned self] in togglePlayPause() },
            next: { [unowned self] in next() },
            previous: { [unowned self] in previous() },
            toggleShuffle: { [unowned self] in toggleShuffle() },
            cycleRepeat: { [unowned self] in
                model.nowPlaying?.repeatMode = switch model.nowPlaying?.repeatMode { case .off: .all; case .all: .one; default: .off }
            },
            seek: { [unowned self] fraction in
                log.append("seek \((fraction * 100).rounded() / 100)")
                scheduleEnd()
            },
            setVolume: { [unowned self] in log.append("volume \($0)") },
            playEntry: { [unowned self] id in
                if model.queue.jump(to: id) { loadCurrent() }
            },
            removeEntry: { [unowned self] in log.append("remove \($0)") },
            moveEntry: { [unowned self] id, target in log.append("move \(id) \(target ?? "end")") },
            clearUpcoming: { [unowned self] in log.append("clear") },
            toggleAutoplay: { [unowned self] in
                model.isAutoplayOn.toggle()
                log.append("autoplay \(model.isAutoplayOn)")
                followWithSimilar()
            },
            playLibraryMix: { [unowned self] in
                log.append("mix")
                start((0..<3000).shuffled().prefix(40).map { PreviewData.track($0) }, at: 0, from: DetailHeader(title: PreviewText.libraryMix))
            },
            showLyrics: { [unowned self] in lyrics.show() },
            hideLyrics: { [unowned self] in lyrics.hide() },
            stop: { [unowned self] in
                pending?.cancel()
                model.nowPlaying?.isPlaying = false
                model.nowPlaying?.isLoading = false
                model.nowPlaying?.position = 0
                model.nowPlaying?.positionDate = .now
            }
        )
    }

    /// Las canciones que se añaden solas al final de la cola, o ninguna.
    private func followWithSimilar() {
        var queue = model.queue
        for entry in queue.upcoming where entry.isAutoplay { queue.remove(entry.id) }
        if model.isAutoplayOn {
            queue.insert((40..<50).map { number in
                var entry = entry(PreviewData.track(number), artwork: nil)
                entry.isAutoplay = true
                return entry
            }, at: .bottom)
        }
        model.queue = queue
    }

    // MARK: Desde las páginas

    func start(_ tracks: [TrackRow], at index: Int, from header: DetailHeader?, isShuffled: Bool = false, card: MediaCard? = nil) {
        guard tracks.indices.contains(index) else { return }
        sourceMark = card?.markID
        let entries = tracks.map { entry($0, artwork: header?.artwork) }
        model.queue = QueueDisplay(
            history: model.queue.history + [model.queue.current].compactMap(\.self),
            current: entries[index], upcoming: Array(entries[(index + 1)...]), sourceTitle: header?.title
        )
        loadCurrent()
        model.nowPlaying?.isShuffled = isShuffled
    }

    func startLive(_ card: MediaCard) {
        model.queue = QueueDisplay(history: model.queue.history)
        model.nowPlaying = NowPlaying(id: card.id, trackIDs: [card.id, card.markID], title: card.title, artist: card.subtitle ?? "", artwork: card.artwork, isPlaying: true, isLoading: true, isLive: true)
        finishLoadingLater()
    }

    func enqueue(_ tracks: [TrackRow], artwork: ArtworkSpec?, at place: QueuePlace) {
        model.queue.insert(tracks.map { entry($0, artwork: artwork) }, at: place)
    }

    /// Cambia «a continuación» por tantas canciones inventadas.
    func fillQueue(_ count: Int) {
        model.queue.clearUpcoming()
        model.queue.insert((0..<count).map { entry(PreviewData.track(1000 + $0), artwork: nil) }, at: .last)
    }

    /// Como recién abierta la app: ni canción, ni cola, ni historial.
    func clear() {
        model.queue = QueueDisplay()
        stop()
    }

    /// Estado con el que se abre la ventana.
    func prepare(environment: [String: String]) {
        let mode = environment["PRESTO_PLAYER"] ?? "playing"
        if mode == "idle" { return }
        if mode == "live" { return startLive(PreviewData.station(4)) }
        if mode == "loading" { loadTime = .seconds(86400) }
        guard case .detail(let header, let tracks, _) = Showcase.playingPage ?? PreviewData.albumPage("3") else { return }
        start(tracks, at: 4, from: header)
        model.queue = QueueDisplay(
            history: tracks.prefix(3).map { entry($0, artwork: header.artwork) }, current: model.queue.current,
            upcoming: model.queue.upcoming, sourceTitle: header.title
        )
        if let count = Int(environment["PRESTO_QUEUE_COUNT"] ?? "") { fillQueue(count) }
        if mode == "loading" { return }
        model.nowPlaying?.isLoading = false
        model.nowPlaying?.isPlaying = mode != "paused"
        model.nowPlaying?.position = 74
        model.nowPlaying?.positionDate = .now
        scheduleEnd()
    }

    // MARK: Transporte

    private func togglePlayPause() {
        guard var now = model.nowPlaying else { return }
        now.position = now.elapsed(at: .now)
        now.positionDate = .now
        now.isPlaying.toggle()
        model.nowPlaying = now
        now.isLoading ? finishLoadingLater() : scheduleEnd()
    }

    private func next() {
        guard let following = model.queue.upcoming.first else { return stop() }
        model.queue.jump(to: following.id)
        loadCurrent()
    }

    /// Como en Música: pasados unos segundos, «anterior» vuelve al principio de la canción.
    private func previous() {
        guard let now = model.nowPlaying else { return }
        if now.elapsed(at: .now) > 3 || model.queue.history.isEmpty {
            model.nowPlaying?.position = 0
            model.nowPlaying?.positionDate = .now
            scheduleEnd()
        } else if let last = model.queue.history.last {
            model.queue.jump(to: last.id)
            loadCurrent()
        }
    }

    private func toggleShuffle() {
        guard let isShuffled = model.nowPlaying?.isShuffled else { return }
        model.nowPlaying?.isShuffled = !isShuffled
        if !isShuffled {
            let queue = model.queue
            model.queue = QueueDisplay(history: queue.history, current: queue.current, upcoming: queue.upcoming.shuffled(), sourceTitle: queue.sourceTitle)
        }
    }

    private func loadCurrent() {
        guard let entry = model.queue.current else { return stop() }
        model.nowPlaying = NowPlaying(
            id: entry.id, trackIDs: [trackIDs[entry.id], sourceMark].compactMap(\.self), title: entry.title, artist: entry.artist, album: entry.album, artwork: entry.artwork,
            isPlaying: true, isLoading: true, duration: entry.durationMs.map { Double($0) / 1000 },
            hasLyrics: trackIDs[entry.id].map { lyrics.hasLyrics($0) },
            isShuffled: model.nowPlaying?.isShuffled ?? false, repeatMode: model.nowPlaying?.repeatMode ?? .off
        )
        finishLoadingLater()
    }

    private func finishLoadingLater() {
        after(loadTime) { [unowned self] in
            guard var now = model.nowPlaying else { return }
            now.isLoading = false
            now.positionDate = .now
            model.nowPlaying = now
            scheduleEnd()
        }
    }

    private func scheduleEnd() {
        guard let now = model.nowPlaying, now.isPlaying, !now.isLoading, let duration = now.duration else {
            pending?.cancel()
            return
        }
        after(.seconds(duration - now.elapsed(at: .now))) { [unowned self] in next() }
    }

    private func stop() {
        pending?.cancel()
        model.nowPlaying = nil
    }

    private func after(_ time: Duration, _ action: @escaping @MainActor () -> Void) {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: time)
            if !Task.isCancelled { action() }
        }
    }

    private func entry(_ track: TrackRow, artwork: ArtworkSpec?) -> QueueEntry {
        nextEntry += 1
        let id = "entry-\(nextEntry)"
        trackIDs[id] = track.id
        return QueueEntry(id: id, track: track, artwork: artwork)
    }
}
