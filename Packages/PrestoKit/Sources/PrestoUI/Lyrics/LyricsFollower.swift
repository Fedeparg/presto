import Foundation
import Lyrics
import Observation

/// Qué línea y qué sílaba de la letra hay que resaltar, y adónde tiene que estar el scroll.
///
/// No hay ningún temporizador fijo: se duerme hasta `Lyrics.Moment.nextChange` y solo escribe lo
/// que ha cambiado, así que la vista se repinta únicamente al cambiar de línea o de sílaba. El
/// relleno de la línea que suena no pasa por aquí: lo anima `SungText` a partir de `playhead`.
@MainActor
@Observable
final class LyricsFollower {
    /// Sílaba por la que va una línea activa: la última que ha empezado, o -1.
    struct Sung: Hashable {
        var main: Int
        var background: Int
    }

    struct ScrollRequest: Equatable {
        /// Distingue dos peticiones seguidas a la misma línea.
        let number: Int
        let line: Int
        let isAnimated: Bool
    }

    /// Líneas resaltadas. Entre dos líneas sigue la última, salvo en una pausa instrumental.
    private(set) var highlighted: [Int] = []
    /// Sílabas cantadas de cada línea resaltada, en las letras por sílaba.
    private(set) var sung: [Int: Sung] = [:]
    /// Línea antes de la cual está la pausa instrumental en curso.
    private(set) var interlude: Int?
    /// El reloj con el que se rellena la línea que suena: el de la canción, parado si la ventana no
    /// se ve. Solo cambia al reproducir, pausar o saltar.
    private(set) var playhead: PlaybackClock
    private(set) var scrollRequest: ScrollRequest?
    /// El scroll acompaña a la canción. Deja de hacerlo mientras el usuario lo mueve.
    private(set) var isFollowing = true

    @ObservationIgnored let lyrics: Lyrics
    /// Líneas precedidas por una pausa que merece enseñarse.
    @ObservationIgnored let interludes: Set<Int>
    /// Cuántas veces se ha consultado la letra: cada una es un despertar.
    @ObservationIgnored private(set) var refreshCount = 0

    /// Línea en la que debe estar el scroll.
    @ObservationIgnored private var focus: Int?
    @ObservationIgnored private var clock: PlaybackClock?
    @ObservationIgnored private var isVisible = false
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var resumeTask: Task<Void, Never>?
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored private let resumeDelay: Duration

    /// A partir de esta duración, en milisegundos, un hueco sin letra es una pausa instrumental.
    nonisolated static let interludeLength = 7000
    nonisolated static let resumeDelay = Duration.seconds(4)

    init(lyrics: Lyrics, clock: PlaybackClock? = nil, resumeDelay: Duration = LyricsFollower.resumeDelay, now: @escaping () -> Date = { Date.now }) {
        self.lyrics = lyrics
        self.now = now
        self.resumeDelay = resumeDelay
        interludes = Self.interludes(in: lyrics)
        self.clock = clock
        playhead = Self.stopped(clock, at: now())
        // El primer fotograma ya sale con su línea resaltada.
        if let clock { apply(moment(at: clock), animated: false) }
    }

    /// Segundos a partir de los cuales empieza una línea, o `nil` en una letra estática.
    func start(ofLine index: Int) -> TimeInterval? {
        guard lyrics.timing != .unsynced, lyrics.lines.indices.contains(index) else { return nil }
        return TimeInterval(lyrics.lines[index].start) / 1000
    }

    /// El reproductor ha cambiado (ha empezado, pausado o saltado) o la ventana se ha tapado.
    func update(clock: PlaybackClock, isVisible: Bool) {
        self.clock = clock
        self.isVisible = isVisible
        let playhead = isVisible ? clock : Self.stopped(clock, at: now())
        if playhead != self.playhead { self.playhead = playhead }
        tick(animated: true)
    }

    private static func stopped(_ clock: PlaybackClock?, at now: Date) -> PlaybackClock {
        if let clock, !clock.isRunning { return clock }
        return PlaybackClock(position: clock?.elapsed(at: now) ?? 0, date: now, duration: clock?.duration, isRunning: false)
    }

    func stop() {
        timer?.cancel()
        timer = nil
        resumeTask?.cancel()
        resumeTask = nil
    }

    // MARK: Scroll

    /// El usuario ha empezado a mover la lista: no se le pelea mientras dure, tarde lo que tarde.
    func userScrollBegan() {
        if isFollowing { isFollowing = false }
        resumeTask?.cancel()
        resumeTask = nil
    }

    /// La lista se ha parado. Si la movía el usuario, vuelve a seguir pasados unos segundos.
    func scrollEnded() {
        guard !isFollowing else { return }
        resumeTask?.cancel()
        resumeTask = Task { [weak self, resumeDelay] in
            try? await Task.sleep(for: resumeDelay)
            if !Task.isCancelled { self?.resume() }
        }
    }

    func resume() {
        resumeTask?.cancel()
        resumeTask = nil
        isFollowing = true
        if let focus { scroll(to: focus, animated: true) }
    }

    /// El usuario ha pulsado una línea para saltar a ella: se vuelve a seguir desde ahí.
    func jump(to line: Int) {
        focus = line
        resume()
    }

    /// La vista acaba de aparecer: que empiece en su sitio, sin animación.
    func appeared() {
        if let focus, isFollowing { scroll(to: focus, animated: false) }
    }

    private func scroll(to line: Int, animated: Bool) {
        scrollRequest = ScrollRequest(number: (scrollRequest?.number ?? 0) + 1, line: line, isAnimated: animated)
    }

    // MARK: Tiempo

    private func moment(at clock: PlaybackClock) -> Lyrics.Moment {
        refreshCount += 1
        return lyrics.moment(at: Self.milliseconds(clock.elapsed(at: now())))
    }

    private static func milliseconds(_ seconds: TimeInterval) -> Int { Int((seconds * 1000).rounded()) }

    private func tick(animated: Bool) {
        timer?.cancel()
        timer = nil
        guard isVisible, let clock, lyrics.timing != .unsynced else { return }
        let moment = moment(at: clock)
        apply(moment, animated: animated)
        guard let delay = Self.delay(until: moment, duration: clock.duration), clock.isRunning else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delay), tolerance: .milliseconds(4))
            if !Task.isCancelled { self?.tick(animated: true) }
        }
    }

    /// Milisegundos hasta el próximo cambio. `nil` si no lo hay o cae después del final de la
    /// canción, donde el reloj ya no avanza.
    static func delay(until moment: Lyrics.Moment, duration: TimeInterval?) -> Int? {
        guard let next = moment.nextChange else { return nil }
        if let duration, next > milliseconds(duration) { return nil }
        return max(next - moment.position, 1) + 1
    }

    private func apply(_ moment: Lyrics.Moment, animated: Bool) {
        guard lyrics.timing != .unsynced else { return }
        var lines: [Int] = []
        var syllables: [Int: Sung] = [:]
        for line in moment.activeLines {
            lines.append(line.index)
            syllables[line.index] = Sung(main: line.main?.syllable ?? -1, background: line.background?.syllable ?? -1)
        }
        var pause: Int?
        var target = lines.first
        if lines.isEmpty {
            if let gap = moment.gap, let next = moment.upcomingLine, gap.count >= Self.interludeLength {
                pause = next
                target = next
            } else if let previous = (moment.upcomingLine ?? lyrics.lines.count) > 0 ? (moment.upcomingLine ?? lyrics.lines.count) - 1 : nil {
                // Un respiro entre dos líneas, o ya se ha acabado: sigue la última, entera.
                lines = [previous]
                syllables[previous] = Sung(main: .max, background: .max)
                target = previous
            } else {
                target = lyrics.lines.isEmpty ? nil : 0
            }
        }
        if lines != highlighted { highlighted = lines }
        if syllables != sung { sung = syllables }
        if pause != interlude { interlude = pause }
        if target != focus {
            focus = target
            if isFollowing, let target { scroll(to: target, animated: animated) }
        }
    }

    private static func interludes(in lyrics: Lyrics) -> Set<Int> {
        guard lyrics.timing != .unsynced else { return [] }
        var result: Set<Int> = []
        var latestEnd = 0
        for line in lyrics.lines {
            if line.start - latestEnd >= interludeLength { result.insert(line.index) }
            latestEnd = max(latestEnd, line.end)
        }
        return result
    }
}
