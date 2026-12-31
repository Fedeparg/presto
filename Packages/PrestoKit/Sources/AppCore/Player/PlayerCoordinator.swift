import Engine
import Foundation
import Metrics
import Observation
import PrestoUI
import Store

extension StateKey where Value == Double {
    /// Volumen propio de la app, de 0 a 1. Se recuerda entre arranques.
    static let playerVolume = StateKey("player.volume", default: 1)
}

/// Une el motor del reproductor con la barra y el panel de cola que lo enseñan.
///
/// La regla es una sola: se le da la orden al motor y, en la misma llamada, se copia a la
/// interfaz lo que el motor ya sabe (su cola y su estado cambian en el acto; lo que tarda es el
/// sistema en sonar). Así la interfaz responde en el fotograma del clic y nunca hay dos
/// versiones de la cola que puedan discrepar.
@MainActor
public final class PlayerCoordinator {
    /// Lo que pintan la barra del reproductor y el panel de cola.
    public let bar = PlayerBarModel()

    private let makeEngine: @MainActor () -> PlayerEngine
    private let state: StateStore?
    /// El motor se crea con la primera reproducción: crearlo arranca el servicio de audio del
    /// sistema, y no tiene sentido pagar ese arranque si solo se va a mirar la biblioteca.
    private var engine: PlayerEngine?
    /// Fila con el ratón encima, si se ha pedido prepararla.
    private var hovered: TrackRow.ID?
    /// Interruptor de la preparación con el ratón encima. Apagarlo deja «clic → suena» como antes
    /// (1,4 s la primera canción) y no arranca el servicio de audio hasta que se pulsa.
    static let preparesOnHover = true
    /// Canciones marcadas como explícitas en las páginas de donde salieron (el motor no lo guarda).
    private var explicit: Set<String> = []
    /// De dónde sale la cola: el nombre del álbum o de la playlist.
    private var sourceTitle: String?
    /// La tarjeta desde la que se puso, para que su botón pase a pausar.
    private var sourceMark: String?
    private var lastStatus: PlayerEngine.Status = .stopped
    private var lastQueue: Engine.PlaybackQueue?
    /// Hay una tarjeta cargándose: la barra enseña su nombre hasta que llegan sus canciones.
    private var isShowingCard = false
    /// Las canciones de esa tarjeta, que se están pidiendo: al llegar, suenan. La cancela cualquier orden que
    /// cambie lo que suena, venga de una página, de la barra, de la cola o de un vídeo.
    var cardTask: Task<Void, Never>?
    /// Lo que falta por llegar de la página que está sonando. La cancela poner otra cosa o vaciar la cola.
    var restTask: Task<Void, Never>?
    /// Un fallo del que hay que avisar.
    var onError: (@MainActor (PlayerError) -> Void)?
    /// Qué probar si lo último que se ha puesto no llega a sonar. Devuelve `false` si no queda nada.
    /// Deja de valer en cuanto suena o el usuario da otra orden.
    var fallback: (@MainActor () -> Bool)?
    /// El fallo del que ya se ha avisado.
    private var reportedError: PlayerError?
    private var pendingVolume: Double?
    private var volumeTask: Task<Void, Never>?
    /// Quien da la letra de lo que suena. Sin él, el botón de la letra sale desactivado.
    var lyrics: LyricsService?

    /// Mínimo entre dos cambios de volumen seguidos. Arrastrando llegan decenas por segundo.
    static let volumeInterval = Duration.milliseconds(30)

    init(state: StateStore? = nil, makeEngine: @escaping @MainActor () -> PlayerEngine) {
        self.state = state
        self.makeEngine = makeEngine
        // El volumen es de la app, no de la canción: se puede cambiar antes de que suene nada.
        bar.volume = min(max(state?.value(for: .playerVolume) ?? 1, 0), 1)
        bar.actions.setVolume = { [weak self] volume in self?.setVolume(volume) }
    }

    /// Estado del motor, para las comprobaciones: la barra se adelanta al motor a propósito, así
    /// que no sirve para saber cuándo suena de verdad.
    var engineStatus: PlayerEngine.Status? { engine?.status }

    // MARK: Reproducir

    /// Reproduce una fila dentro de su página: la cola es el resto de la página. Devuelve `false` si no se
    /// puede reproducir.
    @discardableResult
    func play(_ row: TrackRow, in content: PageContent?, routeName: String) -> Bool {
        let queue = PlayableMapper.queue(startingAt: row, in: content)
        Metrics.event("player.requested", "\(routeName) · \(queue.tracks.count)")
        guard !queue.tracks.isEmpty else { return false }
        let page = PlayableMapper.rows(in: content)
        start(title: page.title, rows: page.rows.isEmpty ? [row] : page.rows) { $0.play(queue.tracks, startingAt: queue.start) }
        return true
    }

    // MARK: Preparar por adelantado

    /// El ratón está sobre una fila: el motor la deja lista por si se pulsa. No cambia lo que suena
    /// ni la cola. La primera vez arranca el reproductor del sistema, que es lo que más tarda.
    func prepare(_ row: TrackRow) {
        guard Self.preparesOnHover, let track = PlayableMapper.track(row, fallbackArtwork: nil) else { return }
        hovered = row.id
        activeEngine().prepare(track)
    }

    /// El ratón ha salido de la fila. Si entretanto ya está sobre otra, no se cancela nada:
    /// los avisos de entrar y salir pueden llegar en cualquier orden.
    func cancelPreparation(of row: TrackRow) {
        guard hovered == row.id else { return }
        hovered = nil
        engine?.cancelPreparation()
    }

    /// Reproduce todas las canciones de una página, en orden o barajadas.
    /// Devuelve `false` si la página no tiene nada que se pueda reproducir.
    @discardableResult
    func playAll(in content: PageContent?, shuffled: Bool, from card: MediaCard? = nil, routeName: String) -> Bool {
        let tracks = PlayableMapper.tracks(in: content)
        Metrics.event("player.requested", "\(routeName) · \(tracks.count)\(shuffled ? " · aleatorio" : "")")
        guard !tracks.isEmpty else { return false }
        let page = PlayableMapper.rows(in: content)
        start(title: page.title, rows: page.rows, from: card) { engine in
            if shuffled { engine.playShuffled(tracks) } else { engine.play(tracks) }
        }
        return true
    }

    /// Reproduce la emisora de una tarjeta.
    func playStation(_ card: MediaCard) {
        guard let station = PlayableMapper.station(card) else { return }
        Metrics.event("player.requested", "station")
        start(title: nil, rows: [], from: card) { $0.play([station]) }
    }

    /// Pone una canción justo después de la que suena (`next`) o al final de la cola.
    /// Si no hay nada en la cola, la reproduce.
    func enqueue(_ row: TrackRow, in content: PageContent?, next: Bool) {
        let page = PlayableMapper.rows(in: content)
        guard let track = PlayableMapper.track(row, fallbackArtwork: page.artwork) else { return }
        guard let engine, !engine.queue.isEmpty else {
            return start(title: nil, rows: [row]) { $0.play([track]) }
        }
        if row.isExplicit { explicit.insert(row.id) }
        run { engine in
            if next { engine.playNext([track]) } else { engine.append([track]) }
        }
    }

    /// Lo mismo con todas las canciones de una página. Devuelve `false` si no hay ninguna que se
    /// pueda reproducir.
    @discardableResult
    func enqueueAll(in content: PageContent?, next: Bool) -> Bool {
        let tracks = PlayableMapper.tracks(in: content)
        guard !tracks.isEmpty else { return false }
        let page = PlayableMapper.rows(in: content)
        guard let engine, !engine.queue.isEmpty else {
            start(title: page.title, rows: page.rows) { $0.play(tracks) }
            return true
        }
        explicit.formUnion(page.rows.lazy.filter(\.isExplicit).map(\.id))
        run { engine in
            if next { engine.playNext(tracks) } else { engine.append(tracks) }
        }
        return true
    }

    /// Lo que se puso no había llegado entero: añade a la cola lo que faltaba. No es una orden del usuario,
    /// así que no toca lo demás, ni empieza nada si entretanto no queda nada en la cola.
    func appendRest(of whole: PageContent?, after shown: PageContent?) {
        guard let engine, !engine.queue.isEmpty else { return }
        let page = PlayableMapper.rows(in: whole), known = PlayableMapper.rows(in: shown).rows.map(\.id)
        // Lo que había es el principio de la lista, salvo que haya cambiado mientras llegaba.
        let rest = page.rows.prefix(known.count).map(\.id) == known ? Array(page.rows.dropFirst(known.count)) : page.rows.filter { !known.contains($0.id) }
        let tracks = rest.compactMap { PlayableMapper.track($0, fallbackArtwork: page.artwork) }
        guard !tracks.isEmpty else { return }
        explicit.formUnion(rest.lazy.filter(\.isExplicit).map(\.id))
        engine.appendRest(tracks)
        sync(with: engine, afterOrder: true)
    }

    /// La barra enseña ya la tarjeta pulsada, cargando, mientras se piden sus canciones.
    func showLoading(_ card: MediaCard) {
        _ = activeEngine()
        isShowingCard = true
        bar.nowPlaying = NowPlaying(id: "card:\(card.id)", title: card.title, artist: card.subtitle ?? "", artwork: card.artwork, isPlaying: true, isLoading: true)
    }

    /// La tarjeta ya no va a sonar, porque no ha traído nada o porque se ha pedido otra cosa: la barra vuelve a
    /// lo que hubiera.
    func cancelLoading() {
        cardTask?.cancel()
        cardTask = nil
        guard isShowingCard else { return }
        isShowingCard = false
        if let engine { sync(with: engine, afterOrder: true) }
    }

    /// La cuenta ya no es la que era: deja de sonar y no queda nada de ella, tampoco en el historial.
    func forgetAccount() {
        cancelLoading()
        cancelRest()
        (sourceTitle, sourceMark, explicit, hovered) = (nil, nil, [], nil)
        bar.accountForgotten()
        guard engine != nil else { return }
        run { engine in
            engine.stop()
            engine.clearHistory()
        }
    }

    private func start(title: String?, rows: [TrackRow], from card: MediaCard? = nil, _ order: (PlayerEngine) -> Void) {
        // Si es la propia tarjeta la que empieza, su tarea ya ha acabado: cancelarla no cambia nada.
        cardTask?.cancel()
        cardTask = nil
        cancelRest()
        isShowingCard = false
        sourceTitle = title
        sourceMark = card?.markID
        explicit = Set(rows.lazy.filter(\.isExplicit).map(\.id))
        run(order)
    }

    /// Da una orden al motor y copia a la interfaz cómo ha quedado, sin esperar a que suene.
    private func run(_ order: (PlayerEngine) -> Void) {
        let engine = activeEngine()
        fallback = nil
        reportedError = nil
        order(engine)
        sync(with: engine, afterOrder: true)
    }

    // MARK: Motor

    private func activeEngine() -> PlayerEngine {
        if let engine { return engine }
        let interval = Metrics.begin("player.engineStart")
        let engine = makeEngine()
        self.engine = engine
        // Hasta aquí no se sabía si el sistema deja cambiarlo.
        if !engine.isVolumeControlAvailable {
            bar.volume = nil
        } else if let volume = bar.volume, volume < 1 {
            engine.volume = volume
        }
        var actions = PlayerBarActions()
        actions.togglePlayPause = { [weak self] in self?.togglePlayPause() }
        actions.next = { [weak self] in self?.next() }
        actions.previous = { [weak self] in self?.previous() }
        actions.toggleShuffle = { [weak self] in self?.toggleShuffle() }
        actions.cycleRepeat = { [weak self] in self?.cycleRepeat() }
        actions.seek = { [weak self] fraction in self?.seek(toFraction: fraction) }
        if engine.isVolumeControlAvailable {
            actions.setVolume = { [weak self] volume in self?.setVolume(volume) }
        }
        actions.playEntry = { [weak self] id in self?.playEntry(id) }
        actions.removeEntry = { [weak self] id in self?.removeEntry(id) }
        actions.moveEntry = { [weak self] id, before in self?.move(id, before: before) }
        actions.clearUpcoming = { [weak self] in self?.clearUpcoming() }
        if let lyrics {
            actions.showLyrics = { lyrics.show() }
            actions.hideLyrics = { lyrics.hide() }
        }
        bar.actions = actions
        observe(engine)
        interval.end()
        return engine
    }

    private func togglePlayPause() {
        guard let engine, var shown = bar.nowPlaying, !isShowingCard else { return }
        fallback = nil
        reportedError = nil
        let now = Date.now
        if shown.isPlaying {
            // La barra ya sabe por dónde iba. Preguntárselo al sistema recién pausado ocupa el
            // hilo principal 35–49 ms (medido).
            shown.position = shown.elapsed(at: now)
            shown.positionDate = now
            shown.isPlaying = false
            shown.isLoading = false
            bar.nowPlaying = shown
            engine.pause()
        } else {
            shown.positionDate = now
            shown.isPlaying = true
            bar.nowPlaying = shown
            engine.resume()
        }
        sync(with: engine, afterOrder: true)
    }

    private func next() {
        let before = engine?.queue.current?.id
        run { $0.skipToNext() }
        // En la última canción no hace nada, y la tarjeta sigue siendo lo último que se ha elegido.
        if engine?.queue.current?.id != before { cancelLoading() }
    }

    private func toggleShuffle() {
        run { $0.setShuffled(!$0.isShuffled) }
    }

    private func cycleRepeat() {
        run { engine in
            switch engine.repeatMode {
            case .off: engine.setRepeatMode(.all)
            case .all: engine.setRepeatMode(.one)
            case .one: engine.setRepeatMode(.off)
            }
        }
    }

    private func cancelRest() {
        restTask?.cancel()
        restTask = nil
    }

    private func clearUpcoming() {
        cancelRest()
        run { $0.clearUpcoming() }
    }

    private func playEntry(_ name: QueueEntry.ID) {
        onEntry(name) { engine, item in
            engine.skip(to: item.id)
            cancelLoading()
        }
    }

    private func removeEntry(_ name: QueueEntry.ID) {
        onEntry(name) { engine, item in engine.remove(item.id) }
    }

    /// «Anterior» vuelve al principio de la canción si lleva más de 3 segundos; lo decide el motor.
    private func previous() {
        guard let engine, let before = engine.queue.current?.id else { return }
        engine.skipToPrevious()
        cancelLoading()
        if engine.queue.current?.id == before, bar.nowPlaying != nil {
            bar.nowPlaying?.position = 0
            bar.nowPlaying?.positionDate = .now
        }
        sync(with: engine, afterOrder: true)
    }

    /// La interfaz ya ha movido la posición: solo hay que decírselo al motor.
    private func seek(toFraction fraction: Double) {
        guard let engine, let duration = engine.duration, duration > 0 else { return }
        engine.seek(to: min(max(fraction, 0), 1) * duration)
        sync(with: engine, afterOrder: true)
    }

    /// La interfaz ya enseña el volumen nuevo. Al motor le llega como mucho uno cada 30 ms, y
    /// siempre el último.
    private func setVolume(_ value: Double) {
        let volume = min(max(value, 0), 1)
        pendingVolume = volume
        try? state?.set(volume, for: .playerVolume)
        guard volumeTask == nil else { return }
        applyVolume()
        volumeTask = Task { [weak self] in
            try? await Task.sleep(for: Self.volumeInterval)
            self?.volumeTask = nil
            self?.applyVolume()
        }
    }

    private func applyVolume() {
        guard let volume = pendingVolume else { return }
        pendingVolume = nil
        engine?.volume = volume
    }

    /// Orden sobre una entrada de la cola. Si el motor ya no la tiene, la interfaz se corrige.
    private func onEntry(_ name: QueueEntry.ID, _ order: (PlayerEngine, QueueItem) -> Void) {
        guard let engine else { return }
        let queue = engine.queue
        if let item = (queue.upcoming + queue.previous).first(where: { PlayableMapper.entryID($0.id) == name }) {
            order(engine, item)
        }
        sync(with: engine, afterOrder: true)
    }

    /// Mueve una entrada pendiente delante de otra, o al final si `before` es `nil`.
    private func move(_ name: QueueEntry.ID, before: QueueEntry.ID?) {
        onEntry(name) { engine, item in
            let rest = engine.queue.upcoming.filter { $0.id != item.id }
            guard rest.count != engine.queue.upcoming.count else { return }
            let index = before.flatMap { target in rest.firstIndex { PlayableMapper.entryID($0.id) == target } } ?? rest.count
            engine.moveUpcoming(item.id, to: index)
        }
    }

    // MARK: Del motor a la interfaz

    /// Avisa cada vez que cambia algo del motor que la interfaz enseña: fin de canción, teclas
    /// multimedia, un error, que por fin suena.
    private func observe(_ engine: PlayerEngine) {
        withObservationTracking {
            _ = engine.status
            _ = engine.queue
            _ = engine.stationNowPlaying
            _ = engine.lastError
        } onChange: { [weak self, weak engine] in
            Task { @MainActor in
                guard let self, let engine else { return }
                self.sync(with: engine, afterOrder: false)
                self.observe(engine)
                self.checkFailure(of: engine)
            }
        }
    }

    /// Si lo que se ha puesto no ha llegado a sonar, prueba lo siguiente. Si no hay más, avisa.
    private func checkFailure(of engine: PlayerEngine) {
        if engine.status == .playing { fallback = nil }
        guard let error = engine.lastError else { return reportedError = nil }
        guard error != reportedError else { return }
        reportedError = error
        // Sin permiso o sin suscripción tampoco sonaría lo demás.
        if error != .notAuthorized, error != .noSubscription, let next = fallback {
            fallback = nil
            if next() { return }
        }
        onError?(error)
    }

    /// Copia a la interfaz el estado del motor. Solo escribe lo que ha cambiado, para no
    /// repintar de más.
    ///
    /// - Parameter afterOrder: viene de una orden del usuario; la interfaz puede haber cambiado
    ///   ya su copia de la cola, así que se compara aunque la del motor no se haya movido.
    private func sync(with engine: PlayerEngine, afterOrder: Bool) {
        let interval = Metrics.begin("player.barUpdate")
        defer {
            lastStatus = engine.status
            interval.end("\(engine.status)")
        }
        if afterOrder || lastQueue != engine.queue {
            lastQueue = engine.queue
            let queue = PlayableMapper.queue(engine.queue, sourceTitle: sourceTitle, explicit: explicit)
            if queue != bar.queue { bar.queue = queue }
        }
        guard !isShowingCard else { return }
        guard let item = PlayableMapper.displayed(engine.queue).current else {
            if bar.nowPlaying != nil { bar.nowPlaying = nil }
            return
        }
        var now = PlayableMapper.nowPlaying(item, stationTitle: engine.stationNowPlaying, isShuffled: engine.isShuffled, repeatMode: engine.repeatMode)
        // Al final: quien busca la canción por su identificador mira primero los suyos.
        if let sourceMark { now.trackIDs.append(sourceMark) }
        let shown = bar.nowPlaying.flatMap { $0.id == now.id ? $0 : nil }
        let date = Date.now
        // La posición solo se escribe al empezar a sonar, al pausar, al saltar y al cambiar de
        // canción. Entre medias la interfaz la calcula sola con el reloj.
        switch engine.status {
        case .loading:
            now.isPlaying = true
            // En la misma canción (reanudar, saltar dentro de ella) no se enseña «cargando»:
            // son unas decenas de milisegundos y solo parpadearía.
            now.isLoading = shown?.isLoading ?? true
            now.position = shown?.elapsed(at: date) ?? 0
            now.positionDate = date
            if let shown, shown.isPlaying { (now.position, now.positionDate) = (shown.position, shown.positionDate) }
        case .playing:
            now.isPlaying = true
            if let shown, shown.isPlaying, !shown.isLoading, lastStatus == .playing {
                (now.position, now.positionDate) = (shown.position, shown.positionDate)
            } else {
                // Acaba de empezar a sonar: es el único momento en que se le pregunta al motor.
                now.position = engine.position
                now.positionDate = date
            }
        case .paused, .stopped:
            now.isPlaying = false
            if let shown {
                let wasRunning = shown.isPlaying && !shown.isLoading
                now.position = wasRunning ? shown.elapsed(at: date) : shown.position
                now.positionDate = wasRunning ? date : shown.positionDate
            }
        }
        if bar.nowPlaying != now { bar.nowPlaying = now }
        if let error = engine.lastError, afterOrder == false { Metrics.event("player.error", "\(error)") }
    }
}
