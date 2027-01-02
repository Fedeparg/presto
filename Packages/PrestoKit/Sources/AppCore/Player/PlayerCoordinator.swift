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
    /// La hora y las esperas. Las pruebas ponen las suyas, para no esperar de verdad.
    private let now: @MainActor () -> Date
    private let sleep: @MainActor (Duration) async throws -> Void
    private let presence: AppPresence
    /// El motor se crea con la primera reproducción: crearlo arranca el servicio de audio del
    /// sistema, y no tiene sentido pagar ese arranque si solo se va a mirar la biblioteca.
    private(set) var engine: PlayerEngine?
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
    private var lastQueue: PlaybackQueue?
    private var lastStationEntry: StationEntry?
    /// Hay una tarjeta cargándose: la barra enseña su nombre hasta que llegan sus canciones.
    private var isShowingCard = false
    /// La canción de la barra, si al reanudarla hay que cargarla: no ha llegado a sonar, se ha acabado la lista o ha
    /// fallado. Sin esto la posición avanzaba en silencio y volvía atrás al sonar.
    private var unheard: String?
    /// Las canciones de esa tarjeta, que se están pidiendo: al llegar, suenan. La cancela cualquier orden que
    /// cambie lo que suena, venga de una página, de la barra, de la cola o de un vídeo.
    var cardTask: Task<Void, Never>?
    /// Lo que se ha pedido añadir a la cola y aún no está en ella, por orden: cada una espera a la anterior.
    private var additions: [Addition] = []
    /// Cuántas veces se ha elegido otra cosa que oír o ver, o se ha pausado. Lo que llega tarde solo se pone a
    /// sonar si no ha cambiado.
    private var choices = 0
    /// Cuántas iban al poner la última emisora.
    private var stationChoice = 0
    /// Lo que falta por llegar de la página que está sonando. La cancela poner otra cosa o vaciar la cola.
    var restTask: Task<Void, Never>?
    /// De dónde salen más canciones cuando a lo que suena le quedan pocas, si es una mezcla. `nil` al llegar: no hay más.
    /// La olvida lo mismo que cancela `restTask`.
    private var refill: (@MainActor () async -> PageContent?)?
    /// Un fallo del que hay que avisar.
    var onError: (@MainActor (PlayerError) -> Void)?
    /// Se han puesto canciones en la cola sin que empiecen a sonar: cuántas, y si van a continuación. Lo que suena ya se oye.
    var onEnqueue: (@MainActor (Int, Bool) -> Void)?
    /// Qué probar si lo último que se ha puesto no llega a sonar. Devuelve `false` si no queda nada.
    /// Deja de valer en cuanto suena o el usuario da otra orden. Con `true`, lo que pruebe será lo último: si tampoco
    /// suena, no queda nada.
    var fallback: (@MainActor (_ isLast: Bool) -> Bool)?
    /// Los fallos del motor de los que ya se ha avisado.
    private var reportedFailures = 0
    private var reportedSkips = 0
    /// Busca en el catálogo una canción de una emisora, si el sistema no da su carátula.
    var findSong: (@MainActor (String) async -> TrackRow?)?
    /// La última buscada, y lo que se ha encontrado.
    private var found: (id: String, row: TrackRow?)?
    private var findTask: Task<Void, Never>?
    /// La última lectura de la posición que se ha mirado (`PlayerEngine.readingCount`).
    private var lastReading = 0
    /// Vigila la posición mientras suena algo y se ve.
    private var watchTask: Task<Void, Never>?
    private var watched: Anchor?
    private var pendingVolume: Double?
    private var volumeTask: Task<Void, Never>?
    /// Quien busca con qué seguir al acabarse la cola. Sin él no hay botón.
    private var autoplay: Autoplay?
    /// La cola se ha acabado sin que llegaran canciones con las que seguir: cuántas elecciones iban entonces.
    private var endChoices: Int?
    /// La última canción, si se ha pedido pasar de ella y no había llegado con qué seguir.
    private var skippedLast: QueueItem.ID?
    /// Quien da la letra de lo que suena. Sin él, el botón de la letra sale desactivado.
    var lyrics: LyricsService?

    /// Mínimo entre dos cambios de volumen seguidos. Arrastrando llegan decenas por segundo.
    static let volumeInterval = Duration.milliseconds(30)

    /// Cada cuánto se comprueba que la canción va por donde se enseña. Un salto hecho desde el Centro de
    /// Control no siempre avisa. Leerla no sale del proceso ni ocupa el hilo principal.
    static let watchInterval = Duration.seconds(5)
    /// Diferencia con la de verdad a partir de la que se corrige lo que se enseña. Menos no se ve, ni en la
    /// letra por sílabas, y cada corrección repinta.
    static let positionTolerance = 0.1

    init(
        state: StateStore? = nil, now: @escaping @MainActor () -> Date = { .now }, sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        presence: AppPresence = .system(), makeEngine: @escaping @MainActor () -> PlayerEngine
    ) {
        self.state = state
        self.now = now
        self.sleep = sleep
        self.presence = presence
        self.makeEngine = makeEngine
        // El volumen es de la app, no de la canción: se puede cambiar antes de que suene nada.
        bar.volume = min(max(state?.value(for: .playerVolume) ?? 1, 0), 1)
        bar.actions.setVolume = { [weak self] volume in self?.setVolume(volume) }
    }

    /// Pone el botón de seguir con música parecida al acabarse la cola, como lo dejó el usuario.
    func connectAutoplay(_ sources: [Autoplay.Source]) {
        autoplay = Autoplay(sources: sources)
        bar.isAutoplayOn = state?.value(for: .playerAutoplay) ?? false
        // Se puede elegir antes de que suene nada.
        bar.actions.toggleAutoplay = { [weak self] in self?.toggleAutoplay() }
    }

    /// Estado del motor, para las comprobaciones: la barra se adelanta al motor a propósito, así
    /// que no sirve para saber cuándo suena de verdad.
    var engineStatus: PlayerEngine.Status? { engine?.status }
    /// Por qué no ha sonado lo último. Lo mira `fallback` para saber si vale la pena probar con otra.
    var lastError: PlayerError? { engine?.lastError }

    var hasEngine: Bool { engine != nil }

    /// Arranca el reproductor del sistema sin poner nada. Cuándo, lo decide `PlayerWarmUp`.
    func warmUp() {
        guard engine == nil else { return }
        let interval = Metrics.begin("player.warmUp")
        activeEngine().warmUp()
        interval.end()
    }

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

    /// El ratón está sobre un botón que reproduce una página o una tarjeta: se deja lista la primera canción.
    func prepareFirst(of content: PageContent?, for id: String) {
        guard Self.preparesOnHover, let track = PlayableMapper.tracks(in: content).first else { return }
        hovered = id
        activeEngine().prepare(track)
    }

    /// Han apretado el botón del ratón en algún sitio de la app.
    func mouseDown() { engine?.prepareNow() }

    /// El ratón ha salido de la fila. Si entretanto ya está sobre otra, no se cancela nada:
    /// los avisos de entrar y salir pueden llegar en cualquier orden.
    func cancelPreparation(of row: TrackRow) { cancelPreparation(for: row.id) }

    func cancelPreparation(for id: String) {
        guard hovered == id else { return }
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

    /// Reproduce una mezcla: en su orden, que ya es al azar y reparte los artistas. Por eso apaga el aleatorio, que la
    /// desharía.
    /// - Parameter refill: da más canciones cuando quedan pocas.
    @discardableResult
    func playMix(_ content: PageContent, refill: @escaping @MainActor () async -> PageContent?) -> Bool {
        let tracks = PlayableMapper.tracks(in: content), page = PlayableMapper.rows(in: content)
        Metrics.event("player.requested", "mix · \(tracks.count)")
        guard !tracks.isEmpty else { return false }
        start(title: page.title, rows: page.rows) { engine in
            engine.setShuffled(false)
            engine.play(tracks)
        }
        self.refill = refill
        refillIfNeeded()
        return true
    }

    /// Con cuántas canciones pendientes se piden más para la mezcla.
    static let refillThreshold = 5

    /// Con «Repetir», lo que se ha pedido es dar vueltas a lo que hay.
    private func refillIfNeeded() {
        guard let refill, restTask == nil, let engine, engine.repeatMode == .off, engine.queue.upcoming.count <= Self.refillThreshold else { return }
        restTask = Task { [weak self] in
            let more = await refill()
            guard !Task.isCancelled, let self else { return }
            if more == nil { self.refill = nil }
            appendRest(of: more, after: nil)
        }
    }

    /// Lo que ha sonado desde que se abrió la app, con todos sus identificadores.
    var heardIDs: Set<String> {
        guard let queue = engine?.queue else { return [] }
        return Set((queue.history + [queue.current].compactMap(\.self)).flatMap { PlayableMapper.rowIDs(of: $0.track) })
    }

    /// Reproduce la emisora de una tarjeta.
    func playStation(_ card: MediaCard) {
        guard let station = PlayableMapper.station(card) else { return }
        Metrics.event("player.requested", "station")
        start(title: nil, rows: [], from: card) { $0.play([station]) }
    }

    /// Hay una cola a la que añadir. Una emisora no la tiene: la suya es del sistema y no se acaba, así
    /// que lo que se pusiera detrás no sonaría nunca.
    private var hasQueue: Bool { engine?.queue.isEmpty == false && !isStation }
    private var isStation: Bool { engine?.currentTrack?.kind == .station }

    /// Pone una canción justo después de la que suena (`next`) o al final de la cola.
    /// Si no hay nada en la cola, o suena una emisora, la reproduce.
    func enqueue(_ row: TrackRow, in content: PageContent?, next: Bool) {
        let page = PlayableMapper.rows(in: content)
        guard let track = PlayableMapper.track(row, fallbackArtwork: page.artwork) else { return }
        add(Songs(tracks: [track], rows: [row]), at: QueuePlace(next: next))
    }

    /// Lo mismo con todas las canciones de una página. Devuelve `false` si no hay ninguna que se
    /// pueda reproducir.
    @discardableResult
    func enqueueAll(in content: PageContent?, at place: QueuePlace) -> Bool {
        guard let songs = Songs(content) else { return false }
        add(songs, at: place)
        return true
    }

    /// Lo que se puso no había llegado entero: añade a la cola lo que faltaba. No es una orden del usuario,
    /// así que no toca lo demás, ni empieza nada si entretanto no queda nada en la cola.
    func appendRest(of whole: PageContent?, after shown: PageContent?) {
        restTask = nil
        guard let engine, !engine.queue.isEmpty else { return }
        let page = PlayableMapper.rows(in: whole), known = PlayableMapper.rows(in: shown).rows.map(\.id)
        // Lo que había es el principio de la lista, salvo que haya cambiado mientras llegaba.
        let rest = page.rows.prefix(known.count).map(\.id) == known ? Array(page.rows.dropFirst(known.count)) : page.rows.filter { !known.contains($0.id) }
        let tracks = rest.compactMap { PlayableMapper.track($0, fallbackArtwork: page.artwork) }
        // No faltaba nada: la que suena puede ser la última.
        guard !tracks.isEmpty else { return prepareAutoplay() }
        explicit.formUnion(rest.lazy.filter(\.isExplicit).map(\.id))
        engine.appendRest(tracks)
        sync(with: engine, queueChanged: true)
    }

    /// Lo mismo con una lista que el usuario ha ordenado o en la que busca: `whole` y `shown` van como se ven.
    func fillIn(_ whole: PageContent?, after shown: PageContent?) {
        restTask = nil
        guard let engine, !engine.queue.isEmpty else { return }
        let page = PlayableMapper.rows(in: whole)
        var known = PlayableMapper.rows(in: shown).rows.reduce(into: [:]) { $0[$1.id, default: 0] += 1 }
        var new: [TrackRow] = []
        let list = page.rows.compactMap { row -> Engine.PlaybackQueue.Arrival? in
            let isNew = known[row.id, default: 0] == 0
            if isNew { new.append(row) } else { known[row.id]? -= 1 }
            return PlayableMapper.track(row, fallbackArtwork: page.artwork).map { .init(track: $0, isNew: isNew) }
        }
        guard list.contains(where: \.isNew) else { return prepareAutoplay() }
        explicit.formUnion(new.lazy.filter(\.isExplicit).map(\.id))
        engine.appendRest(of: list)
        sync(with: engine, queueChanged: true)
    }

    /// Lo mismo con una página que hay que pedir. Guarda su turno: lo que se añada mientras llega va detrás,
    /// que si no quedaría en el orden contrario al que se ha pulsado.
    func enqueueAll(at place: QueuePlace, loading load: @escaping @MainActor () async -> PageContent?) {
        let id = (additions.last?.id ?? 0) + 1
        additions.append(Addition(id: id, place: place, choices: choices, task: Task { [weak self] in
            let content = await load()
            guard !Task.isCancelled, let self, let index = additions.firstIndex(where: { $0.id == id }) else { return }
            if let songs = Songs(content) { additions[index].songs = songs } else { additions.remove(at: index) }
            flushAdditions()
        }))
    }

    /// Canciones para la cola, con lo que hay que saber de la página de donde salen.
    private struct Songs {
        var tracks: [PlayableTrack]
        var rows: [TrackRow]
        var title: String?

        init(tracks: [PlayableTrack], rows: [TrackRow]) { (self.tracks, self.rows) = (tracks, rows) }

        init?(_ content: PageContent?) {
            tracks = PlayableMapper.tracks(in: content)
            guard !tracks.isEmpty else { return nil }
            let page = PlayableMapper.rows(in: content)
            (rows, title) = (page.rows, page.title)
        }
    }

    private struct Addition {
        let id: Int
        let place: QueuePlace
        /// Cuántas elecciones se habían hecho al pedirla.
        let choices: Int
        /// `nil`: se están pidiendo.
        var songs: Songs?
        var task: Task<Void, Never>?
    }

    private func add(_ songs: Songs, at place: QueuePlace) {
        additions.append(Addition(id: (additions.last?.id ?? 0) + 1, place: place, choices: choices, songs: songs))
        flushAdditions()
    }

    /// Mete en la cola, por orden, lo que ya ha llegado. Con una tarjeta cargando se espera: sus canciones van a
    /// sustituir a lo que haya, y ponerlo a sonar la cancelaría.
    private func flushAdditions() {
        while !isShowingCard, let addition = additions.first, let songs = addition.songs {
            additions.removeFirst()
            // La emisora se ha elegido después, y al ponerla se cambia toda la cola: también se habría ido esto.
            if isStation, addition.choices < stationChoice { continue }
            let isSounding = engine?.status == .playing || engine?.status == .loading
            if !hasQueue, addition.choices == choices || isStation && isSounding {
                start(title: songs.title, rows: songs.rows) { $0.play(songs.tracks) }
                continue
            }
            // Entretanto se ha abierto un vídeo o se ha pausado: queda lista, sin sonar.
            let isFirst = !hasQueue
            if isFirst { (sourceTitle, sourceMark, explicit) = (songs.title, nil, []) }
            explicit.formUnion(songs.rows.lazy.filter(\.isExplicit).map(\.id))
            run(changesQueue: isFirst) { engine in
                if isStation { engine.stop() }
                insert(songs.tracks, at: isFirst ? .last : addition.place, in: engine)
            }
            switch addition.place {
            case .next: onEnqueue?(songs.tracks.count, true)
            case .last, .bottom: onEnqueue?(songs.tracks.count, false)
            // Soltadas en medio: ninguno de los dos avisos sería verdad.
            case .before: break
            }
        }
    }

    /// El motor solo añade al principio o al final: en medio, se añade al final y se lleva a su sitio. Los cambios
    /// seguidos le llegan al sistema de una vez.
    private func insert(_ tracks: [PlayableTrack], at place: QueuePlace, in engine: PlayerEngine) {
        switch place {
        case .next: engine.playNext(tracks)
        case .last: engine.append(tracks)
        case .before, .bottom:
            let shown = PlayableMapper.displayed(engine.queue)
            // Con la lista acabada lo pendiente es lo que ya ha sonado, y añadir algo antes de tocarlo lo dejaría detrás.
            // Al pedir que se mueva la primera, que no se mueve, el motor lo deja todo otra vez pendiente.
            if engine.queue.current == nil, let first = shown.current { engine.moveUpcoming(first.id, to: 0) }
            let known = engine.queue.upcoming.count, hidden = engine.queue.current == nil ? 1 : 0
            // Entran por delante de lo que haya puesto la reproducción automática.
            let entry = known - engine.queue.autoplayCount
            engine.append(tracks)
            let added = engine.queue.upcoming[entry..<(entry + engine.queue.upcoming.count - known)], index = index(of: place, in: shown)
            guard index + hidden != entry else { return }
            // Hacia abajo, cada una pasa por encima de las que aún no se han movido.
            let isDown = index + hidden > entry
            for (offset, item) in added.enumerated() { engine.moveUpcoming(item.id, to: index + (isDown ? added.count - 1 : offset)) }
        }
    }

    /// El puesto entre lo pendiente que se ve. Si ha tardado en llegar y la entrada de delante ya suena o ha sonado,
    /// es el primero; si se ha quitado, el final.
    private func index(of place: QueuePlace, in shown: (previous: ArraySlice<QueueItem>, current: QueueItem?, upcoming: ArraySlice<QueueItem>)) -> Int {
        guard case .before(let name) = place else { return shown.upcoming.count }
        func isIt(_ item: QueueItem) -> Bool { PlayableMapper.entryID(item.id) == name }
        if let index = shown.upcoming.enumerated().first(where: { isIt($1) })?.offset { return index }
        return shown.current.map(isIt) == true || shown.previous.contains(where: isIt) ? 0 : shown.upcoming.count
    }

    /// Deja de pedir lo que se iba a añadir a la cola: era de otra cuenta.
    func cancelAdditions() {
        for addition in additions { addition.task?.cancel() }
        additions = []
    }

    /// La barra enseña ya la tarjeta pulsada, cargando, mientras se piden sus canciones.
    func showLoading(_ card: MediaCard) {
        _ = activeEngine()
        choices += 1
        isShowingCard = true
        bar.nowPlaying = NowPlaying(id: "card:\(card.id)", title: card.title, artist: card.subtitle ?? "", artwork: card.artwork, isPlaying: true, isLoading: true)
        if let engine { showOrder(of: engine) }
    }

    /// La tarjeta ya no va a sonar, porque se ha pedido otra cosa: la barra vuelve a lo que hubiera.
    func cancelLoading() {
        choices += 1
        skippedLast = nil
        cardFailed()
    }

    /// La tarjeta no ha traído nada. Nadie ha elegido otra cosa: si no había cola, suena lo que se añadió mientras.
    func cardFailed() {
        cardTask?.cancel()
        cardTask = nil
        guard isShowingCard else { return }
        isShowingCard = false
        fallback = nil
        if let engine { sync(with: engine) }
        flushAdditions()
    }

    /// La cuenta ya no es la que era: deja de sonar y no queda nada de ella, tampoco en el historial.
    func forgetAccount() {
        cancelAdditions()
        cancelLoading()
        autoplay?.forget()
        cancelRest()
        (sourceTitle, sourceMark, explicit, hovered) = (nil, nil, [], nil)
        bar.accountForgotten()
        guard engine != nil else { return }
        run(changesQueue: true) { engine in
            engine.stop()
            engine.clearHistory()
        }
    }

    private func start(title: String?, rows: [TrackRow], from card: MediaCard? = nil, _ order: (PlayerEngine) -> Void) {
        // Si es la propia tarjeta la que empieza, su tarea ya ha acabado: cancelarla no cambia nada.
        cardTask?.cancel()
        cardTask = nil
        choices += 1
        cancelRest()
        autoplay?.forget()
        isShowingCard = false
        sourceTitle = title
        sourceMark = card?.markID
        explicit = Set(rows.lazy.filter(\.isExplicit).map(\.id))
        run(changesQueue: true, order)
        if isStation { stationChoice = choices }
        // Lo que esperaba a la tarjeta va detrás de sus canciones.
        flushAdditions()
    }

    /// Da una orden al motor y copia a la interfaz cómo ha quedado, sin esperar a que suene.
    /// - Parameter changesQueue: la interfaz se ha adelantado a cambiar su copia de la cola, o cambia lo que se
    ///   dice de ella (de dónde sale): hay que volver a escribirla aunque la del motor sea la misma.
    private func run(changesQueue: Bool = false, _ order: (PlayerEngine) -> Void) {
        let engine = activeEngine()
        fallback = nil
        skippedLast = nil
        order(engine)
        sync(with: engine, queueChanged: changesQueue)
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
        actions.stop = { [weak self] in self?.stop() }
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
        actions.toggleAutoplay = bar.actions.toggleAutoplay
        actions.playLibraryMix = bar.actions.playLibraryMix
        if let lyrics {
            actions.showLyrics = { lyrics.show() }
            actions.hideLyrics = { lyrics.hide() }
        }
        bar.actions = actions
        presence.onChange = { [weak self] in self?.presenceChanged() }
        observe(engine)
        interval.end()
        return engine
    }

    /// Aleatorio y repetir son del motor, no de la canción: con una tarjeta cargando también se ven y se cambian.
    /// Sin esto, «Repetir» contaría sus pasos desde un modo que no es.
    private func showOrder(of engine: PlayerEngine) {
        guard var card = bar.nowPlaying else { return }
        (card.isShuffled, card.repeatMode) = (engine.isShuffled, PlayableMapper.repeatMode(engine.repeatMode))
        if bar.nowPlaying != card { bar.nowPlaying = card }
    }

    private func togglePlayPause() {
        guard let engine else { return }
        fallback = nil
        // Con una tarjeta cargando, el botón dice «pausar»: ni ella llega a sonar ni sigue lo de antes. Lo
        // primero es volver a enseñar lo de antes, con la posición por la que va.
        let wasShowingCard = isShowingCard
        cancelLoading()
        guard var shown = bar.nowPlaying, !wasShowingCard || shown.isPlaying else { return }
        let now = now()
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
            shown.isLoading = unheard == shown.id
            bar.nowPlaying = shown
            engine.resume()
        }
        sync(with: engine)
    }

    /// Vuelve al principio de la canción, y una tarjeta que se estuviera cargando ya no suena. Lo demás se queda: la cola,
    /// lo que se le había añadido y lo que aún le falta por llegar.
    private func stop() {
        guard let engine else { return }
        // Antes que la tarjeta: al quitarla entra en la cola lo que esperaba detrás de ella, y no tiene que sonar.
        run { $0.stopAtStart() }
        cancelLoading()
        bar.nowPlaying?.position = 0
        bar.nowPlaying?.positionDate = now()
        sync(with: engine)
    }

    private func next() {
        if isStation {
            run { $0.skipToNext() }
            return cancelLoading()
        }
        let before = engine?.queue.current?.id
        run { $0.skipToNext() }
        // En la última canción no hace nada, y la tarjeta sigue siendo lo último que se ha elegido.
        if engine?.queue.current?.id != before { return cancelLoading() }
        // If no songs to go on with are going to be asked for, the skip ends here: remembered, it would cut the song off when some
        // are asked for later.
        guard canFollow else { return }
        // Si están llegando canciones con las que seguir, se pasa a ellas en cuanto lleguen.
        skippedLast = before
        prepareAutoplay(insisting: true)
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
            // Dar vueltas a lo que hay es no seguir con otra cosa. Al quitarlo vuelven.
            if engine.repeatMode != .off { takeBackAutoplay(from: engine) }
        }
    }

    private func cancelRest() {
        restTask?.cancel()
        (restTask, refill) = (nil, nil)
    }

    private func clearUpcoming() {
        cancelRest()
        run(changesQueue: true) { $0.clearUpcoming() }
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
            bar.nowPlaying?.positionDate = now()
        }
        sync(with: engine)
    }

    /// La interfaz ya ha movido la posición: solo hay que decírselo al motor.
    private func seek(toFraction fraction: Double) {
        guard let engine else { return }
        skippedLast = nil
        guard let duration = engine.duration, duration > 0 else {
            // Con la lista acabada se enseña la primera, pero el motor no tiene dónde saltar y al reproducir
            // empieza por el principio: la barra no puede quedarse prometiendo otro segundo.
            bar.nowPlaying?.position = engine.position
            bar.nowPlaying?.positionDate = now()
            return
        }
        engine.seek(to: min(max(fraction, 0), 1) * duration)
        sync(with: engine)
    }

    /// La interfaz ya enseña el volumen nuevo. Al motor le llega como mucho uno cada 30 ms, y
    /// siempre el último.
    private func setVolume(_ value: Double) {
        let volume = min(max(value, 0), 1)
        pendingVolume = volume
        try? state?.set(volume, for: .playerVolume)
        guard volumeTask == nil else { return }
        applyVolume()
        volumeTask = Task { [weak self, sleep] in
            try? await sleep(Self.volumeInterval)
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
        sync(with: engine, queueChanged: true)
    }

    /// Mueve una entrada pendiente delante de otra, o al final si `before` es `nil`.
    private func move(_ name: QueueEntry.ID, before: QueueEntry.ID?) {
        onEntry(name) { engine, item in
            // Lo que se ve como pendiente: con la lista acabada, todo menos la primera.
            let upcoming = PlayableMapper.displayed(engine.queue).upcoming
            let rest = upcoming.filter { $0.id != item.id }
            guard rest.count != upcoming.count else { return }
            let index = before.flatMap { target in rest.firstIndex { PlayableMapper.entryID($0.id) == target } } ?? rest.count
            engine.moveUpcoming(item.id, to: index)
        }
    }

    // MARK: Al acabarse la cola

    private func toggleAutoplay() {
        skippedLast = nil
        bar.isAutoplayOn.toggle()
        try? state?.set(bar.isAutoplayOn, for: .playerAutoplay)
        if bar.isAutoplayOn { return prepareAutoplay() }
        guard let engine else { return }
        takeBackAutoplay(from: engine)
        sync(with: engine, queueChanged: true)
    }

    /// Quita de la cola las que aún no han sonado. Se guardan por si se vuelve a encender.
    private func takeBackAutoplay(from engine: PlayerEngine) {
        autoplay?.cancel()
        // Sin ninguna no se toca la cola.
        if engine.queue.autoplayCount > 0 { autoplay?.giveBack(engine.removeAutoplay().map(\.id)) }
    }

    /// La cola puede seguir con más canciones. Una tarjeta que se está cargando es lo que va a sonar; si falta por llegar
    /// parte de la lista, no se acaba donde parece; una mezcla se alarga sola; y una emisora no se acaba.
    private var canFollow: Bool {
        guard bar.isAutoplayOn, !isShowingCard, restTask == nil, refill == nil, let engine else { return false }
        return engine.repeatMode == .off && !engine.queue.isEmpty && !isStation
    }

    /// La lista ha llegado al final y no hay nada detrás.
    private func hasEnded(_ engine: PlayerEngine) -> Bool { engine.status == .stopped && engine.queue.current == nil && !engine.queue.isEmpty && engine.queue.upcoming.isEmpty }

    /// Con lo que le queda a la última, ya no se le puede poner nada detrás: el sistema tarda en asimilarlo.
    private static let tooLate = 2.0

    /// Pone detrás de lo del usuario las canciones parecidas que falten.
    /// - Parameter insisting: no quedan más oportunidades de pedirlas.
    private func prepareAutoplay(insisting: Bool = false) {
        guard canFollow, let autoplay, let engine else { return }
        // Cargando, la red es para la canción que se ha pulsado.
        guard engine.status == .playing || engine.status == .paused || insisting else { return }
        autoplay.more(for: engine.queue, insisting: insisting) { [weak self] in self?.follow(with: $0) ?? false }
    }

    /// Han llegado. Devuelve `false` si ya no se pueden poner.
    private func follow(with rows: [TrackRow]) -> Bool {
        guard canFollow, let engine else { return false }
        let hasEnded = hasEnded(engine)
        // Han tardado más que la canción: suenan solo si desde entonces no se ha elegido otra cosa.
        if hasEnded, let endChoices, endChoices != choices { return false }
        // La última está a punto de acabar y al sistema no le daría tiempo a tenerlas: entran nada más acabar.
        if engine.queue.upcoming.isEmpty, engine.status == .playing, let duration = engine.duration, duration - engine.position < Self.tooLate, skippedLast == nil { return false }
        explicit.formUnion(rows.lazy.filter(\.isExplicit).map(\.id))
        engine.appendAutoplay(rows.compactMap { PlayableMapper.track($0) })
        if hasEnded {
            fallback = nil
            engine.resume()
        } else if let skippedLast, skippedLast == engine.queue.current?.id {
            self.skippedLast = nil
            engine.skipToNext()
        }
        sync(with: engine, queueChanged: true)
        return true
    }

    // MARK: Del motor a la interfaz

    /// Avisa cada vez que cambia algo del motor que la interfaz enseña: fin de canción, teclas
    /// multimedia, un error, que por fin suena.
    private func observe(_ engine: PlayerEngine) {
        withObservationTracking {
            _ = engine.status
            _ = engine.queue
            _ = engine.stationNowPlaying
            _ = engine.stationEntry
            _ = engine.stationHasSongs
            _ = engine.stationSkipFailures
            _ = engine.failureCount
            _ = engine.readingCount
        } onChange: { [weak self, weak engine] in
            Task { @MainActor in
                guard let self, let engine else { return }
                if self.isShowingCard, self.lastStatus == .playing, engine.status == .paused, engine.failureCount == self.reportedFailures {
                    // Lo han pausado desde fuera (tecla multimedia, auriculares) con una tarjeta cargando: que no
                    // empiece a sonar cuando llegue.
                    self.cancelLoading()
                } else {
                    self.sync(with: engine)
                }
                self.observe(engine)
                self.checkFailure(of: engine)
            }
        }
    }

    /// Si lo que se ha puesto no ha llegado a sonar, prueba lo siguiente. Si no hay más, avisa.
    private func checkFailure(of engine: PlayerEngine) {
        if engine.status == .playing { fallback = nil }
        if engine.stationSkipFailures != reportedSkips {
            reportedSkips = engine.stationSkipFailures
            if let error = engine.stationSkipError { onError?(error) }
        }
        // Contándolos no se avisa dos veces del mismo, aunque siga puesto al tocar otra cosa.
        guard engine.failureCount != reportedFailures else { return }
        reportedFailures = engine.failureCount
        guard let error = engine.lastError else { return }
        // Con estos no sonaría nada, y con la cuenta sonando en otro sitio insistir lo empeora.
        if ![.notAuthorized, .noSubscription, .offline, .deviceLimit].contains(error), let next = fallback {
            fallback = nil
            // Estos dos pueden ser también eso mismo, sin decirlo, o que Apple haya retirado la primera: se prueba una
            // más y ya está.
            let isDoubtful = switch error { case .notLoaded, .timedOut: true; default: false }
            if next(isDoubtful) { return }
        }
        onError?(error)
    }

    /// Copia a la interfaz el estado del motor. Solo escribe lo que ha cambiado, para no
    /// repintar de más.
    ///
    /// - Parameter queueChanged: la interfaz puede haber cambiado ya su copia de la cola, así que se compara
    ///   aunque la del motor no se haya movido. Traducirla cuesta más cuanto más larga es.
    private func sync(with engine: PlayerEngine, queueChanged: Bool = false) {
        let interval = Metrics.begin("player.barUpdate")
        let hasEnded = hasEnded(engine), hasJustEnded = hasEnded && lastStatus != .stopped
        if hasJustEnded { endChoices = choices } else if !hasEnded { endChoices = nil }
        defer {
            lastStatus = engine.status
            lastReading = engine.readingCount
            watchPosition()
            refillIfNeeded()
            prepareAutoplay(insisting: hasJustEnded)
            interval.end("\(engine.status)")
        }
        let stationSong = engine.stationHasSongs ? engine.stationEntry.map(complete) : nil
        if queueChanged || lastQueue != engine.queue || lastStationEntry != stationSong {
            (lastQueue, lastStationEntry) = (engine.queue, stationSong)
            // Lo que sigue a un álbum no sale de él, aunque se pueda volver.
            let title = isFollowing(engine) ? nil : sourceTitle
            let queue = if let stationSong, let station = engine.queue.current {
                PlayableMapper.stationQueue(station, song: stationSong)
            } else {
                PlayableMapper.queue(engine.queue, sourceTitle: title, explicit: explicit)
            }
            if queue != bar.queue { bar.queue = queue }
        }
        guard !isShowingCard else { return showOrder(of: engine) }
        guard let item = PlayableMapper.displayed(engine.queue).current else {
            if bar.nowPlaying != nil { bar.nowPlaying = nil }
            return
        }
        var now = PlayableMapper.nowPlaying(item, stationTitle: engine.stationNowPlaying, stationSong: stationSong ?? engine.stationEntry, stationHasSongs: engine.stationHasSongs, isShuffled: engine.isShuffled, repeatMode: engine.repeatMode)
        // Al final: quien busca la canción por su identificador mira primero los suyos.
        if let sourceMark, !isFollowing(engine) { now.trackIDs.append(sourceMark) }
        let shown = bar.nowPlaying.flatMap { $0.id == now.id ? $0 : nil }
        // Si se ha buscado su letra y no hay (`LyricsService`), eso manda sobre lo que diga el catálogo.
        if shown?.hasLyrics == false { now.hasLyrics = false }
        let date = self.now()
        // La posición solo se escribe al empezar a sonar, al pausar, al saltar, al cambiar de
        // canción y cuando el motor la ha leído y no es la que se enseña. Entre medias la interfaz la
        // calcula sola con el reloj.
        let hasNewReading = engine.readingCount != lastReading
        switch engine.status {
        case .loading:
            now.isPlaying = true
            // En la misma canción (reanudar, saltar dentro de ella) no se enseña «cargando»:
            // son unas decenas de milisegundos y solo parpadearía.
            if shown?.isLoading ?? true { unheard = now.id }
            now.isLoading = unheard == now.id
            now.position = shown?.elapsed(at: date) ?? engine.position
            now.positionDate = date
            if let shown, shown.isPlaying { (now.position, now.positionDate) = (shown.position, shown.positionDate) }
        case .playing:
            unheard = nil
            now.isPlaying = true
            if let shown, shown.isPlaying, !shown.isLoading, lastStatus == .playing {
                (now.position, now.positionDate) = (shown.position, shown.positionDate)
                if hasNewReading { correct(&now, with: engine.position, at: date) }
            } else {
                now.position = engine.position
                now.positionDate = date
            }
        case .paused, .stopped:
            now.isPlaying = false
            // Con la lista acabada o tras un fallo, el motor pone una cola nueva al reanudar: hay que cargarla otra vez,
            // aunque sea la misma canción.
            if shown == nil || engine.status == .stopped || engine.needsNewQueue { unheard = now.id }
            // Recién acabada la lista se enseña la primera, desde el principio. Si solo hay una, es la que ya estaba.
            if let shown, engine.status != .stopped || lastStatus == .stopped {
                let wasRunning = shown.isPlaying && !shown.isLoading
                now.position = wasRunning ? shown.elapsed(at: date) : shown.position
                now.positionDate = wasRunning ? date : shown.positionDate
                // Pausada desde fuera: lo calculado con el reloj puede incluir lo que ha dormido el Mac.
                if hasNewReading, engine.status == .paused { correct(&now, with: engine.position, at: date) }
            } else {
                now.position = engine.position
                now.positionDate = date
            }
        }
        if bar.nowPlaying != now { bar.nowPlaying = now }
    }

    /// La canción de una emisora con lo que le falte. El sistema puede dar una carátula que solo sabe abrir él: entonces se
    /// pide al catálogo, una vez, y mientras tanto se ve la de la emisora.
    private func complete(_ entry: StationEntry) -> StationEntry {
        guard var song = entry.song, song.artworkTemplate == nil else { return entry }
        if found?.id != song.id {
            found = (song.id, nil)
            findTask?.cancel()
            findTask = findSong.map { find in
                Task { [weak self, id = song.id] in
                    guard let row = await find(id), !Task.isCancelled, let self, found?.id == id, let engine else { return }
                    found = (id, row)
                    sync(with: engine)
                }
            }
        }
        guard let row = found?.row else { return entry }
        var entry = entry
        song.artworkTemplate = row.artwork?.urlTemplate
        if song.album.isEmpty { song.album = row.album ?? "" }
        song.duration = song.duration ?? row.durationMs.map { Double($0) / 1000 }
        song.hasLyrics = song.hasLyrics ?? row.hasLyrics
        entry.song = song
        return entry
    }

    /// Suena una que ha puesto la reproducción automática.
    private func isFollowing(_ engine: PlayerEngine) -> Bool { engine.queue.current.map { engine.queue.isAutoplay($0.id) } ?? false }

    private func correct(_ shown: inout NowPlaying, with position: TimeInterval, at date: Date) {
        guard abs(shown.elapsed(at: date) - position) > Self.positionTolerance else { return }
        shown.position = position
        shown.positionDate = date
    }

    // MARK: Vigilar la posición

    /// Desde dónde se está calculando la posición que se ve.
    private struct Anchor: Equatable {
        var id: String
        var position: TimeInterval
        var date: Date
    }

    /// La app se ve o ha dejado de verse, o el Mac ha despertado.
    private func presenceChanged() {
        if presence.isVisible { engine?.refreshPosition() }
        watchPosition()
    }

    /// Mientras suena y se ve, vuelve a leer la posición cada pocos segundos y justo después de donde debería
    /// acabar la canción: con «repetir una» el sistema da la vuelta sin decir nada. Con la app tapada, en
    /// pausa o en una emisora no hay nada en marcha.
    private func watchPosition() {
        guard presence.isVisible, !isShowingCard, engine?.status == .playing, let shown = bar.nowPlaying, shown.isPlaying, !shown.isLive, !shown.isStation || shown.hasSong else {
            watchTask?.cancel()
            (watchTask, watched) = (nil, nil)
            return
        }
        let anchor = Anchor(id: shown.id, position: shown.position, date: shown.positionDate)
        guard anchor != watched else { return }
        watched = anchor
        watchTask?.cancel()
        watchTask = Task { [weak self, sleep] in
            while let delay = self?.nextReading() {
                try? await sleep(delay)
                guard !Task.isCancelled else { return }
                self?.engine?.refreshPosition()
            }
        }
    }

    private func nextReading() -> Duration? {
        guard let shown = bar.nowPlaying else { return nil }
        guard let duration = shown.duration else { return Self.watchInterval }
        let left = duration - shown.elapsed(at: now())
        // Ya en el final, y todavía sin cambiar: un poco más despacio.
        return left > 0 ? min(.seconds(left + 0.25), Self.watchInterval) : .seconds(1)
    }
}
