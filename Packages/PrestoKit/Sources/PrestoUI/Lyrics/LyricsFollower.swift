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
        /// Las líneas de debajo salen una detrás de otra.
        let isCascading: Bool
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

    /// Una por línea: cada fila solo mira la suya.
    @ObservationIgnored let states: [LyricLineState]
    /// Uno por fila, y el último, el de los autores.
    @ObservationIgnored let glides: [LyricsGlide]
    /// Desde dónde y cuándo se movió la lista por última vez.
    @ObservationIgnored private var lastMove: (from: CGFloat, date: Date)?
    /// Por dónde va la lista, contando desde el principio del contenido. Lo escribe la vista.
    @ObservationIgnored var contentOffset: CGFloat = 0
    /// Dónde ha quedado colocada cada fila, dentro de la lista. Lo escribe la vista.
    @ObservationIgnored var frames: [Int: CGRect] = [:]
    /// Alto a la vista y altura, de 0 a 1, a la que queda la línea que suena.
    @ObservationIgnored var viewport: (height: CGFloat, anchor: CGFloat) = (0, 0) {
        didSet { realign() }
    }

    @ObservationIgnored let lyrics: Lyrics
    /// Lo que trae además del original.
    @ObservationIgnored let extras: LyricsExtras
    /// Las pausas que merece enseñar, en milisegundos, por la línea a la que preceden.
    @ObservationIgnored let interludes: [Int: Range<Int>]
    /// Cuántas veces se ha consultado la letra: cada una es un despertar.
    @ObservationIgnored private(set) var refreshCount = 0

    /// Línea en la que debe estar el scroll.
    @ObservationIgnored private var focus: Int?
    /// Posición a la que se ha mandado la lista por última vez.
    @ObservationIgnored private var aim: CGFloat?
    @ObservationIgnored private var clock: PlaybackClock?
    @ObservationIgnored private var isVisible = false
    @ObservationIgnored private var timer: Task<Void, Never>?
    /// Desde cuándo está quieta la lista que ha movido el usuario. `nil` mientras la mueve.
    @ObservationIgnored private var quietSince: Date?
    @ObservationIgnored let now: () -> Date
    /// Hasta qué distancia se distinguen unas líneas de otras: 0 si no se desenfocan, y así las de alrededor no se repintan.
    @ObservationIgnored private let farthest: Int
    /// Duerme esos milisegundos, o hasta que se cancela la tarea. Como `now`, para poder probarlo sin
    /// depender de lo ocupado que esté el Mac.
    @ObservationIgnored private let sleep: @MainActor (Int) async -> Void

    /// A partir de esta duración, en milisegundos, un hueco sin letra es una pausa instrumental.
    nonisolated static let interludeLength = 7000

    init(lyrics: Lyrics, clock: PlaybackClock? = nil, now: @escaping () -> Date = { Date.now }, sleep: @escaping @MainActor (Int) async -> Void = LyricsFollower.sleep, farthest: Int = LyricsTuning.farthest) {
        self.farthest = farthest
        self.lyrics = lyrics
        extras = LyricsExtras(lyrics)
        self.now = now
        self.sleep = sleep
        states = lyrics.lines.map { _ in LyricLineState() }
        glides = (0...lyrics.lines.count).map { _ in LyricsGlide() }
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
    }

    // MARK: Scroll

    /// El usuario ha empezado a mover la lista: no se le pelea mientras dure, tarde lo que tarde, y la
    /// letra se ve nítida.
    func userScrollBegan() {
        quietSince = nil
        guard isFollowing else { return }
        isFollowing = false
        updateLooks(isManual: true)
    }

    /// La lista se ha parado. Si la movía el usuario, volverá a seguir en un cambio de línea: ver
    /// `isReadyToResume`.
    func scrollEnded() {
        if !isFollowing { quietSince = now() }
    }

    /// Lleva quieta lo bastante. No se vuelve al cumplirse el plazo, sino en el siguiente cambio de
    /// línea, para no mover la letra sin motivo a quien la está leyendo.
    private var isReadyToResume: Bool {
        quietSince.map { now().timeIntervalSince($0) >= LyricsTuning.quietTime } ?? false
    }

    func resume() {
        quietSince = nil
        isFollowing = true
        if let focus { scroll(to: focus, animated: true) }
        updateLooks()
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

    /// Posición de la lista en la que una línea queda en su sitio. `nil` si aún no se ha colocado.
    func offset(of line: Int) -> CGFloat? {
        frames[line].map { max(0, $0.minY + ($0.height - viewport.height) * viewport.anchor) }
    }

    /// Las filas se han colocado. La última puede ser la de los autores.
    func place(_ rows: [CGRect]) {
        frames = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($0.offset, $0.element) })
    }

    /// La línea que suena ya no queda donde se la dejó: ha cambiado el ancho, el alto, el tamaño del texto o
    /// lo que se enseña debajo de cada línea. No cuenta mientras el usuario desplaza.
    var isMisplaced: Bool {
        guard isFollowing, scrollRequest != nil, let focus, let target = offset(of: focus) else { return false }
        return aim.map { abs($0 - target) > 0.5 } ?? true
    }

    /// La devuelve a su sitio, sin animación y sin esperar a la línea siguiente.
    func realign() {
        if isMisplaced, let focus { scroll(to: focus, animated: false) }
    }

    /// La lista va a pasar de golpe a otra posición: las filas que se ven en el camino lo hacen andando.
    func glide(to target: CGFloat, line: Int, isCascading: Bool) {
        // Si la anterior no ha acabado, aún se están viendo las filas de donde venía.
        let start = lastMove.flatMap { now().timeIntervalSince($0.date) < 2 * LyricsTuning.scrollDuration ? min($0.from, contentOffset) : nil } ?? contentOffset
        lastMove = (contentOffset, now())
        let path = min(start, target)...max(contentOffset, target) + viewport.height
        for (index, glide) in glides.enumerated() {
            guard let frame = frames[index], frame.maxY >= path.lowerBound, frame.minY <= path.upperBound else { continue }
            glide.move(by: target - contentOffset, rank: isCascading ? max(0, index - line) : 0)
        }
    }

    private func scroll(to line: Int, animated: Bool, isCascading: Bool = false) {
        aim = offset(of: line)
        scrollRequest = ScrollRequest(number: (scrollRequest?.number ?? 0) + 1, line: line, isAnimated: animated, isCascading: isCascading)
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
        timer = Task { [weak self, sleep] in
            await sleep(delay)
            if !Task.isCancelled { self?.tick(animated: true) }
        }
    }

    static func sleep(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds), tolerance: .milliseconds(4))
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
            } else {
                // Un respiro entre dos líneas, o ya se ha acabado: sigue la última que sonó, entera.
                lines = lastToEnd(before: moment.upcomingLine ?? lyrics.lines.count)
                for line in lines { syllables[line] = Sung(main: .max, background: .max) }
                target = lines.first ?? (lyrics.lines.isEmpty ? nil : 0)
            }
        }
        let isNewLine = lines != highlighted
        // De los puntos se pasa a la línea que ya estaba en su sitio. Para volver a seguir cuenta como
        // cualquier otro cambio; si ya se sigue, no hay nada que mover.
        let isPauseOver = interlude != nil && !lines.isEmpty
        if isNewLine { highlighted = lines }
        if syllables != sung { sung = syllables }
        if pause != interlude { interlude = pause }
        let resumes = !isFollowing && isReadyToResume
        if target != focus || isPauseOver && resumes {
            let previous = focus
            focus = target
            if resumes {
                quietSince = nil
                isFollowing = true
            }
            // En cascada solo al pasar a la línea siguiente: tras un salto o al volver de otro sitio, la
            // letra se mueve entera.
            let isNext = previous.map { target == $0 + 1 } ?? false
            if isFollowing, let target { scroll(to: target, animated: animated, isCascading: isNext && !resumes) }
            updateLooks()
        } else if isNewLine {
            updateLooks()
        }
    }

    /// La última línea en callarse de las anteriores a `next`; varias, si acabaron a la vez. No siempre es la
    /// última en empezar: con dos voces, la corta empieza después y termina antes.
    private func lastToEnd(before next: Int) -> [Int] {
        let lines = lyrics.lines[..<next]
        guard let end = lines.lazy.map(\.end).max() else { return [] }
        return lines.filter { $0.end == end }.map(\.index)
    }

    /// Reparte entre las líneas lo que le toca a cada una. Solo escribe en las que cambian.
    private func updateLooks(isManual: Bool = false) {
        for (index, state) in states.enumerated() {
            var look = state.look
            look.isHighlighted = highlighted.contains(index)
            look.isManual = isManual
            if let focus, isFollowing {
                // Con dos voces a la vez hay dos líneas actuales.
                let distance = highlighted.map { abs($0 - index) }.min() ?? abs(focus - index)
                // Las lejanas quedan todas iguales: al avanzar, solo se repintan las que están cerca.
                look.distance = min(distance, farthest)
            } else {
                look.distance = 0
            }
            // Que un cambio de motivo, sin nada más, no la repinte.
            if look.distance == state.look.distance { look.isManual = state.look.isManual }
            state.set(look)
        }
    }

    private static func interludes(in lyrics: Lyrics) -> [Int: Range<Int>] {
        guard lyrics.timing != .unsynced else { return [:] }
        var result: [Int: Range<Int>] = [:]
        var latestEnd = 0
        for line in lyrics.lines {
            if line.start - latestEnd >= interludeLength { result[line.index] = latestEnd..<line.start }
            latestEnd = max(latestEnd, line.end)
        }
        return result
    }
}
