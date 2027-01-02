import Foundation
import Metrics
import Observation

/// Lo que suena, tal como lo pintan la barra del reproductor y las listas.
public struct NowPlaying: Hashable, Sendable {
    public enum RepeatDisplay: Hashable, Sendable { case off, all, one }

    /// Identificador de lo que suena. Debe cambiar cada vez que cambia la canción, así que
    /// lo natural es usar el de la entrada de la cola (`QueueEntry.id`).
    public var id: String
    /// Identificadores con los que la canción puede aparecer en una página (`TrackRow.id`):
    /// el del catálogo, el de la biblioteca o ambos. Las filas que tengan uno de ellos salen marcadas.
    public var trackIDs: [String]
    public var title: String
    public var artist: String
    public var album: String?
    public var artwork: ArtworkSpec?
    /// Intención del usuario: `true` desde que pide reproducir, aunque aún no se oiga nada.
    /// Decide si el botón enseña «pausar» o «reproducir».
    public var isPlaying: Bool
    /// Se ha pedido reproducir y todavía no suena. El tiempo no avanza mientras sea `true`.
    public var isLoading: Bool
    /// Segundos reproducidos en el instante `positionDate`. Mientras suena, la barra avanza
    /// sola a partir de ahí: basta con actualizarlo al empezar a sonar, pausar, saltar o
    /// cambiar de canción.
    public var position: TimeInterval
    public var positionDate: Date
    /// Segundos. `nil` si no se conoce o no la hay: entonces no se puede saltar.
    public var duration: TimeInterval?
    /// Emisora en directo: sin progreso, ni salto, ni anterior o siguiente, ni aleatorio o repetir.
    public var isLive: Bool
    /// Cualquier emisora, también las de canciones: sin aleatorio ni repetir.
    public var isStation: Bool
    /// Se sabe qué canción es. En una emisora puede no saberse todavía, o no haberla: no hay letra ni menú.
    public var hasSong: Bool
    /// Se puede pasar a otra. En una emisora que no es en directo, en cuanto se sabe que es de canciones.
    public var hasNeighbors: Bool
    /// Si tiene letra. `nil` si no se sabe: el botón se ofrece igual, y se averigua al abrirla.
    public var hasLyrics: Bool?
    public var isShuffled: Bool
    public var repeatMode: RepeatDisplay

    public init(id: String, trackIDs: [String] = [], title: String, artist: String, album: String? = nil, artwork: ArtworkSpec? = nil, isPlaying: Bool, isLoading: Bool = false, position: TimeInterval = 0, positionDate: Date = .now, duration: TimeInterval? = nil, isLive: Bool = false, isStation: Bool = false, hasSong: Bool = true, hasNeighbors: Bool = true, hasLyrics: Bool? = nil, isShuffled: Bool = false, repeatMode: RepeatDisplay = .off) {
        self.id = id
        self.trackIDs = trackIDs
        self.title = title
        self.artist = artist
        self.album = album
        self.artwork = artwork
        self.isPlaying = isPlaying
        self.isLoading = isLoading
        self.position = position
        self.positionDate = positionDate
        self.duration = duration
        self.isLive = isLive
        self.isStation = isStation || isLive
        self.hasSong = hasSong && !isLive
        self.hasNeighbors = hasNeighbors && !isLive
        self.hasLyrics = hasLyrics
        self.isShuffled = isShuffled
        self.repeatMode = repeatMode
    }

    /// Reloj de la canción: la parte de este estado que depende de la hora.
    var clock: PlaybackClock {
        PlaybackClock(position: position, date: positionDate, duration: isLive ? nil : duration, isRunning: isPlaying && !isLoading)
    }

    /// Segundos reproducidos en un instante dado.
    public func elapsed(at date: Date) -> TimeInterval { clock.elapsed(at: date) }

    /// Parte reproducida, de 0 a 1, en un instante dado.
    public func progress(at date: Date) -> Double { clock.progress(at: date) }
}

/// Lo que hace la app cuando el usuario usa el reproductor. Las acciones que son `nil`
/// salen desactivadas u ocultas.
///
/// Para que todo responda en el mismo fotograma hay dos clases de acciones:
/// - Las que llevan un valor (`seek`, `setVolume`, `removeEntry`, `moveEntry`,
///   `clearUpcoming`): la interfaz ya ha cambiado el modelo cuando las llama.
/// - Las demás: quien las implementa cambia el modelo antes de volver, sin esperar al motor.
///
/// En los dos casos, si el motor acaba en otro estado, basta con volver a escribir el modelo.
public struct PlayerBarActions {
    public typealias Action = @MainActor () -> Void

    public var togglePlayPause: Action?
    public var next: Action?
    /// Deja de sonar y vuelve al principio de la canción. La cola no se toca.
    public var stop: Action?
    public var previous: Action?
    public var toggleShuffle: Action?
    /// Pasa al siguiente modo: apagado, todo, una.
    public var cycleRepeat: Action?
    /// Salta a una parte de la canción, de 0 a 1. Se llama una vez, al soltar.
    public var seek: (@MainActor (Double) -> Void)?
    /// Fija el volumen, de 0 a 1. Se llama muchas veces seguidas mientras se arrastra.
    public var setVolume: (@MainActor (Double) -> Void)?
    /// Salta a una entrada de la cola, de «a continuación» o del historial.
    public var playEntry: (@MainActor (QueueEntry.ID) -> Void)?
    /// Quita una entrada de «a continuación».
    public var removeEntry: (@MainActor (QueueEntry.ID) -> Void)?
    /// Pone la primera entrada justo delante de la segunda, o al final si es `nil`.
    public var moveEntry: (@MainActor (QueueEntry.ID, _ before: QueueEntry.ID?) -> Void)?
    /// Vacía «a continuación». Lo que suena sigue sonando.
    public var clearUpcoming: Action?
    /// Seguir o no con música parecida al acabarse la cola. Sin ella no hay botón.
    public var toggleAutoplay: Action?
    /// Elige una canción de la biblioteca y sigue con otras que pegan con ella. Sin ella no hay botón.
    public var playLibraryMix: Action?
    /// La letra está a la vista: hay que poner en `PlayerBarModel.lyrics` la de lo que suena.
    /// Se llama al abrirla y en cada cambio de canción mientras siga abierta.
    public var showLyrics: Action?
    /// La letra se ha cerrado.
    public var hideLyrics: Action?
    /// Elegir por dónde suena. Sin ella no hay botón.
    public var showOutput: Action?

    public init(togglePlayPause: Action? = nil, next: Action? = nil, previous: Action? = nil, toggleShuffle: Action? = nil, cycleRepeat: Action? = nil, seek: (@MainActor (Double) -> Void)? = nil, setVolume: (@MainActor (Double) -> Void)? = nil, playEntry: (@MainActor (QueueEntry.ID) -> Void)? = nil, removeEntry: (@MainActor (QueueEntry.ID) -> Void)? = nil, moveEntry: (@MainActor (QueueEntry.ID, _ before: QueueEntry.ID?) -> Void)? = nil, clearUpcoming: Action? = nil, toggleAutoplay: Action? = nil, playLibraryMix: Action? = nil, showLyrics: Action? = nil, hideLyrics: Action? = nil, showOutput: Action? = nil, stop: Action? = nil) {
        self.togglePlayPause = togglePlayPause
        self.stop = stop
        self.next = next
        self.previous = previous
        self.toggleShuffle = toggleShuffle
        self.cycleRepeat = cycleRepeat
        self.seek = seek
        self.setVolume = setVolume
        self.playEntry = playEntry
        self.removeEntry = removeEntry
        self.moveEntry = moveEntry
        self.clearUpcoming = clearUpcoming
        self.toggleAutoplay = toggleAutoplay
        self.playLibraryMix = playLibraryMix
        self.showLyrics = showLyrics
        self.hideLyrics = hideLyrics
        self.showOutput = showOutput
    }
}

/// Estado del reproductor que pinta la interfaz. Lo escribe la app y lo leen la barra, el
/// panel de la cola, las filas de canciones y el menú. Cambiarlo no repinta la página.
@MainActor
@Observable
public final class PlayerBarModel {
    /// Lo que suena o se está cargando. `nil` cuando no hay nada: la barra sigue a la vista,
    /// vacía y con los controles desactivados.
    public var nowPlaying: NowPlaying? {
        didSet { nowPlayingChanged(from: oldValue) }
    }
    /// La cola. Solo la observa su panel, mientras está abierto.
    public var queue: QueueDisplay {
        didSet {
            if queue.isRearrangement(of: oldValue) { queueArrangement += 1 } else if queue.sharesNoRows(with: oldValue) { queueReplacement += 1 }
            queueChanged()
        }
    }
    /// Cambia cuando la cola es otra o se ha barajado: su panel rehace entonces las filas en vez
    /// de moverlas una a una.
    private(set) var queueArrangement = 0
    /// Changes when a long queue comes after an empty one, or the other way round, with no row in common: its panel fills the list
    /// again, little by little.
    private(set) var queueReplacement = 0
    /// Al acabarse la cola se sigue con música parecida.
    public var isAutoplayOn = false
    /// Cambia cuando se olvida la cuenta: lo que hay abierto con su música se cierra. El minirreproductor no
    /// tiene otra forma de saberlo, porque la ventana principal puede estar cerrada.
    private(set) var forgottenAccounts = 0
    /// Volumen de 0 a 1. `nil` si no se puede controlar: el altavoz sale desactivado.
    public var volume: Double?
    /// La letra. Solo la observa su vista, mientras está abierta.
    public let lyrics = LyricsModel()
    public var actions: PlayerBarActions

    /// La cuenta ya no es la que era.
    public func accountForgotten() { forgottenAccounts += 1 }

    /// Lo que necesitan saber el menú y la ventana. Solo cambia cuando cambia de verdad,
    /// no con cada canción ni con cada salto.
    private(set) var summary = Summary()
    /// Filas marcadas como «sonando».
    @ObservationIgnored let marks = TrackMarks()

    struct Summary: Equatable {
        var hasContent = false
        var isPlaying = false
        var isLive = false
        var isStation = false
        var hasNeighbors = false
        /// Es una canción que se puede buscar en una página: ni una emisora en directo ni una tarjeta que aún carga.
        var hasSong = false
        /// Lo que suena tiene letra, o puede tenerla.
        var mayHaveLyrics = false
        /// Hay algo que enseñar en el panel de la cola, suene algo o no.
        var hasQueue = false
    }

    public init(nowPlaying: NowPlaying? = nil, queue: QueueDisplay = QueueDisplay(), volume: Double? = nil, actions: PlayerBarActions = PlayerBarActions()) {
        self.nowPlaying = nowPlaying
        self.queue = queue
        self.volume = volume
        self.actions = actions
        nowPlayingChanged(from: nil)
        queueChanged()
    }

    private func queueChanged() {
        let hasQueue = !queue.upcoming.isEmpty || !queue.history.isEmpty
        if hasQueue != summary.hasQueue { summary.hasQueue = hasQueue }
    }

    private func nowPlayingChanged(from old: NowPlaying?) {
        guard nowPlaying != old else { return }
        var updated = summary
        updated.hasContent = nowPlaying != nil
        updated.isPlaying = nowPlaying?.isPlaying == true
        updated.isLive = nowPlaying?.isLive == true
        updated.isStation = nowPlaying?.isStation == true
        updated.hasNeighbors = nowPlaying?.hasNeighbors == true
        updated.hasSong = nowPlaying.map { $0.hasSong && !$0.trackIDs.isEmpty } == true
        updated.mayHaveLyrics = nowPlaying.map { $0.hasSong && $0.hasLyrics != false } ?? false
        if updated != summary { summary = updated }
        marks.update(ids: nowPlaying?.trackIDs ?? [], mark: nowPlaying.map(TrackMark.init))
        if lyrics.isPresented, nowPlaying?.id != old?.id || nowPlaying?.trackIDs != old?.trackIDs { actions.showLyrics?() }
        if let nowPlaying, nowPlaying.id != old?.id {
            let paint = Metrics.begin("player.paint")
            AfterCommit.run { paint.end() }
        }
    }
}

// Órdenes de la interfaz. Las comparten la barra, el panel de la cola, las filas y el menú.
extension PlayerBarModel {
    static let volumeStep = 1.0 / 16

    /// Abrir la letra. Cerrarla se puede siempre.
    var canOpenLyrics: Bool { summary.mayHaveLyrics && actions.showLyrics != nil }
    var canTogglePlayPause: Bool { summary.hasContent && actions.togglePlayPause != nil }
    var canStop: Bool { summary.hasContent && actions.stop != nil }
    var canGoNext: Bool { summary.hasContent && summary.hasNeighbors && actions.next != nil }
    var canGoPrevious: Bool { summary.hasContent && summary.hasNeighbors && actions.previous != nil }
    var canToggleShuffle: Bool { summary.hasContent && !summary.isStation && actions.toggleShuffle != nil }
    var canCycleRepeat: Bool { summary.hasContent && !summary.isStation && actions.cycleRepeat != nil }
    var canChangeVolume: Bool { volume != nil && actions.setVolume != nil }

    func togglePlayPause() { if canTogglePlayPause { actions.togglePlayPause?() } }
    func stop() { if canStop { actions.stop?() } }
    func next() { if canGoNext { actions.next?() } }
    func previous() { if canGoPrevious { actions.previous?() } }
    func toggleShuffle() { if canToggleShuffle { actions.toggleShuffle?() } }
    func cycleRepeat() { if canCycleRepeat { actions.cycleRepeat?() } }

    /// Abre o cierra la letra: con ella cerrada no se pide ni se guarda nada. Es la misma para todas las ventanas, y se
    /// suelta cuando la cierra la última.
    func setLyricsPresented(_ isShown: Bool, by viewer: LyricsModel.Viewer = .mainWindow) {
        let wasPresented = lyrics.isPresented
        if isShown { lyrics.viewers.insert(viewer) } else { lyrics.viewers.remove(viewer) }
        guard lyrics.isPresented != wasPresented else { return }
        if lyrics.isPresented {
            actions.showLyrics?()
        } else {
            actions.hideLyrics?()
            lyrics.clear()
        }
    }

    func seek(to fraction: Double) {
        guard let seek = actions.seek, var now = nowPlaying, let duration = now.clock.duration else { return }
        let fraction = min(max(fraction, 0), 1)
        now.position = fraction * duration
        now.positionDate = .now
        nowPlaying = now
        seek(fraction)
    }

    /// Un paso adelante o atrás en la canción, para quien no puede arrastrar.
    func step(by steps: Double) {
        guard let clock = nowPlaying?.clock, let duration = clock.duration, let length = clock.stepLength else { return }
        seek(to: (clock.elapsed(at: .now) + steps * length) / duration)
    }

    func setVolume(_ value: Double) {
        guard let setVolume = actions.setVolume, let volume else { return }
        let value = min(max(value, 0), 1)
        guard value != volume else { return }
        self.volume = value
        setVolume(value)
    }

    func changeVolume(steps: Double) {
        if let volume { setVolume(volume + steps * Self.volumeStep) }
    }

    func playEntry(_ id: QueueEntry.ID) { actions.playEntry?(id) }

    func removeEntry(_ id: QueueEntry.ID) {
        guard let removeEntry = actions.removeEntry, queue.remove(id) else { return }
        removeEntry(id)
    }

    func moveEntry(_ id: QueueEntry.ID, before target: QueueEntry.ID?) {
        guard let moveEntry = actions.moveEntry, queue.move(id, before: target) else { return }
        moveEntry(id, target)
    }

    /// Quita una entrada y devuelve la que debe quedar elegida, la siguiente, para poder quitar
    /// varias seguidas con el teclado. Lo del historial no se quita.
    func removeEntryAndSelectNext(_ id: QueueEntry.ID) -> QueueEntry.ID? {
        guard actions.removeEntry != nil, let index = queue.upcoming.firstIndex(where: { $0.id == id }) else { return id }
        removeEntry(id)
        let left = queue.upcoming
        return left.isEmpty ? nil : left[min(index, left.count - 1)].id
    }

    // Lo que pide la lista del sistema, que habla de puestos y no de entradas.

    func removeUpcoming(at offsets: IndexSet) {
        for id in offsets.map({ queue.upcoming[$0].id }) { removeEntry(id) }
    }

    /// `destination` es el puesto, antes de mover nada, delante del que se ha soltado.
    func moveUpcoming(from offsets: IndexSet, to destination: Int) {
        let upcoming = queue.upcoming
        let target = upcoming.indices.contains(destination) ? upcoming[destination].id : nil
        for id in offsets.map({ upcoming[$0].id }) { moveEntry(id, before: target) }
    }

    /// Un puesto arriba o abajo: lo mismo que arrastrar, para quien usa el teclado o VoiceOver.
    func canMoveEntry(_ id: QueueEntry.ID, by step: Int) -> Bool {
        guard actions.moveEntry != nil, let index = queue.upcoming.firstIndex(where: { $0.id == id }) else { return false }
        return queue.upcoming.indices.contains(index + step)
    }

    func moveEntry(_ id: QueueEntry.ID, by step: Int) {
        guard canMoveEntry(id, by: step), let index = queue.upcoming.firstIndex(where: { $0.id == id }) else { return }
        moveUpcoming(from: [index], to: step > 0 ? index + step + 1 : index + step)
    }

    func clearUpcoming() {
        guard let clearUpcoming = actions.clearUpcoming, queue.clearUpcoming() else { return }
        clearUpcoming()
    }
}
