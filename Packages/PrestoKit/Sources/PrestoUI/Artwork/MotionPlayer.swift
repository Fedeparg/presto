import AVFoundation
import Metrics
import Observation
import SwiftUI

/// Reproductor de una carátula animada: elige la resolución, no suena, vuelve a empezar solo y
/// frena y arranca poco a poco.
///
/// Es un `AVPlayer` que salta al principio al acabar, y no `AVPlayerLooper`: así conserva lo
/// descargado (ver `keepWhole`), mientras que cada vuelta del bucle de sistema crea otro elemento y
/// pide a la red todos los trozos otra vez, aunque el vídeo sea corto.
@MainActor
@Observable
final class MotionPlayer {
    /// `nil` mientras no haya vídeo: la vista que lo pinta tampoco existe entonces.
    private(set) var player: AVPlayer?
    /// Ya hay un fotograma en pantalla: puede tapar la carátula fija.
    private(set) var isShowing = false
    /// El vídeo no es vertical. Se sabe al llegar el primer fotograma.
    private(set) var isSquare = false
    /// Cambia cuando le toca un sitio que estaba esperando: hay que volver a arrancarlo.
    private(set) var turn = 0
    /// La capa ha pintado algo, aunque ahora esté fundiéndose.
    @ObservationIgnored private var hasFrame = false
    /// Lo pone la vista que lo enseña.
    @ObservationIgnored var spot: MotionSpot
    /// Se está yendo para dejarle el sitio a otra que se ve más.
    @ObservationIgnored private(set) var isYielding = false

    @ObservationIgnored private var endObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var wholeObserver: Any?
    /// Cambia con cada arranque y cada parada: lo que llegue de una carga anterior se descarta.
    @ObservationIgnored private var generation = 0
    /// Cambia con cada fundido: al acabar uno que se interrumpió no hay que soltar nada.
    @ObservationIgnored private var fades = 0
    @ObservationIgnored private var isFading = false
    /// Al acabar el fundido de salida se queda parado, en vez de soltarse.
    @ObservationIgnored private var keepsAfterFade = false
    /// Cambia con cada cambio de velocidad: el que estuviera a medias lo deja.
    @ObservationIgnored private var ramps = 0
    /// Se ha parado porque no se miraba: al volver, sigue por donde iba y arranca poco a poco.
    @ObservationIgnored private var isResting = false
    /// Por dónde iba al soltarlo mientras descansaba.
    @ObservationIgnored private var resumePosition: CMTime?
    /// Fotogramas por segundo del vídeo.
    @ObservationIgnored private var frameRate = MotionRamp.assumedFrameRate
    @ObservationIgnored private weak var settings: MotionSettings?
    @ObservationIgnored private var isWaiting = false
    @ObservationIgnored private var interval: Metrics.Interval?

    /// Lo que se espera al primer fotograma: si no llega (sin red, vídeo retirado), se suelta. Termina antes si se
    /// cancela la tarea.
    private let patience: @MainActor () async -> Void
    static let ramp = MotionRamp()
    /// Si el vídeo admite velocidades intermedias. Los de Apple, sí (comprobado con uno de álbum,
    /// uno de artista y uno de playlist); si alguno no, se funde con la carátula fija.
    private let canChangeSpeed: @MainActor (AVPlayerItem) -> Bool
    /// Espera hasta el siguiente paso de un cambio de velocidad. Para poder pararlo a medias al probarlo.
    private let pace: @MainActor (ContinuousClock.Instant) async -> Void

    init(spot: MotionSpot = MotionSpot(), patience: @escaping @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(15)) }, canChangeSpeed: @escaping @MainActor (AVPlayerItem) -> Bool = { $0.canPlaySlowForward }, pace: @escaping @MainActor (ContinuousClock.Instant) async -> Void = MotionPlayer.pace) {
        self.spot = spot
        self.patience = patience
        self.canChangeSpeed = canChangeSpeed
        self.pace = pace
    }

    /// Sin `try`: si se cancela la tarea, quien la sustituye decide qué hacer.
    static func pace(until next: ContinuousClock.Instant) async {
        try? await ContinuousClock().sleep(until: next, tolerance: .milliseconds(2))
    }

    // MARK: Arranque

    /// Prepara el vídeo y lo pone en marcha. Si ya hay uno, solo lo reanuda.
    /// - Parameter target: píxeles que va a ocupar.
    func start(target: CGSize, settings: MotionSettings = .shared, source: () async -> URL?) async {
        if player != nil {
            (isResting, isYielding) = (false, false)
            if hasFrame {
                fadeIn()
                speedUp()
            } else {
                if resumePosition == nil { player?.play() }
                // La espera anterior se canceló al interrumpirlo: hay que volver a contar.
                await giveUpIfBlank()
            }
            return
        }
        generation += 1
        let current = generation
        await settings.settled()
        guard current == generation, !Task.isCancelled else { return abandon("cancelado", ifStill: current) }
        guard let list = await source(), current == generation, !Task.isCancelled else { return abandon("sin vídeo", ifStill: current) }
        self.settings = settings
        guard settings.claim(self) else { return }
        // Hasta aquí no hay nada que esperar: la mayoría de las tarjetas no tiene vídeo.
        beginWaiting()
        interval = Metrics.begin("motion.start")
        await settings.turnToStart()
        guard current == generation, !Task.isCancelled else { return abandon("cancelado", ifStill: current) }
        guard let (item, frameRate) = await Self.item(for: list, target: target) else { return abandon("ninguna variante sirve", ifStill: current) }
        guard current == generation, !Task.isCancelled else { return abandon("cancelado", ifStill: current) }

        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.allowsExternalPlayback = false
        // Un adorno no debe impedir que la pantalla se apague.
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .none
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak player] _ in
            player?.seek(to: .zero)
        }
        keepWhole(item, in: player)
        self.player = player
        self.frameRate = frameRate
        if let resumePosition {
            // Aparece quieto donde estaba; se pone en marcha cuando ya se ve.
            let tolerance = CMTime(value: 1, timescale: 10)
            player.seek(to: resumePosition, toleranceBefore: tolerance, toleranceAfter: tolerance) { _ in }
        } else {
            player.play()
        }
        await giveUpIfBlank()
    }

    /// Segundos de vídeo que se bajan por adelantado al principio.
    static let firstBuffer = 2.0
    /// Quien llega hasta aquí se queda a mirarlo: merece la pena tenerlo entero.
    static let wholeAfter = 10.0

    /// Que las vueltas siguientes no pidan nada a la red.
    ///
    /// Con poco búfer por delante, `AVPlayer` también tira lo que ha dejado unos 35 s atrás. Un vídeo
    /// más largo llegaba al final sin su principio y se volvía a bajar entero en cada vuelta. Con un
    /// búfer que lo abarca todo, no tira nada. No se pide así desde el principio para que un vistazo
    /// de unos segundos no baje el vídeo entero.
    private func keepWhole(_ item: AVPlayerItem, in player: AVPlayer) {
        // Si se retoma a mitad cuenta también desde ahí: el segundo diez puede haber pasado ya.
        let moments = [0, resumePosition?.seconds ?? 0].map { NSValue(time: CMTime(seconds: $0 + Self.wholeAfter, preferredTimescale: 600)) }
        wholeObserver = player.addBoundaryTimeObserver(forTimes: moments, queue: .main) { [weak item] in
            MainActor.assumeIsolated {
                guard let item, item.duration.isNumeric else { return }
                item.preferredForwardBufferDuration = max(Self.firstBuffer, item.duration.seconds)
            }
        }
    }

    /// Ya tiene sitio.
    func gotPlace() { turn += 1 }

    /// Deja el sitio, fundiéndose si se ve, y vuelve a la cola.
    func yieldPlace() {
        isYielding = true
        if spot.isOnScreen { fadeOut() } else { release() }
    }

    /// El vídeo con la resolución que toca y sus fotogramas por segundo. `nil` si es una lista en la
    /// que ninguna sirve.
    static func item(for list: URL, target: CGSize) async -> (AVPlayerItem, frameRate: Double)? {
        // Con «Modo de datos reducidos» no se descarga un adorno.
        let options: [String: Any] = [AVURLAssetAllowsConstrainedNetworkAccessKey: false]
        let asset = AVURLAsset(url: list, options: options)
        let variants = await MotionVariant.all(in: asset)
        let choice = MotionVariant.best(for: target, among: variants)
        // Un fichero suelto no tiene variantes y se reproduce tal cual.
        guard choice != nil || list.pathExtension.lowercased() != "m3u8" else { return nil }
        let item = AVPlayerItem(asset: choice.map { AVURLAsset(url: $0.url, options: options) } ?? asset)
        item.preferredForwardBufferDuration = firstBuffer
        return (item, choice?.frameRate ?? MotionRamp.assumedFrameRate)
    }

    /// La capa ya tiene un fotograma que enseñar.
    func becameReady() {
        guard let player, !hasFrame else { return }
        hasFrame = true
        isSquare = status.map { $0.size.height < $0.size.width * 1.15 } ?? false
        // Con fundidos, parado es con la carátula fija.
        if !isResting || brakeStyle != .fade { fadeIn() }
        if resumePosition != nil {
            resumePosition = nil
            if !isResting { speedUp() }
        }
        stopWaiting(status.map { "\(Int($0.size.width))×\(Int($0.size.height))" } ?? "\(player.rate)")
    }

    private func giveUpIfBlank() async {
        let current = generation
        await patience()
        if current == generation, !hasFrame, !Task.isCancelled { release() }
    }

    // MARK: Velocidad

    /// Deja sin efecto el cambio de velocidad que hubiera, aunque aún no haya empezado.
    @discardableResult
    private func newRamp() -> Int {
        ramps += 1
        return ramps
    }

    /// `false` si por el camino, o antes de empezar, se ha pedido otro cambio de velocidad.
    @discardableResult
    private func follow(_ steps: [MotionRamp.Step], upTo speed: Double, ramp current: Int) async -> Bool {
        guard let player, current == ramps else { return false }
        var next = ContinuousClock.now
        for step in steps {
            player.rate = Float(step.speed)
            next += .seconds(step.seconds)
            await pace(next)
            guard current == ramps, !Task.isCancelled else { return false }
        }
        player.rate = Float(speed)
        return true
    }

    /// Cómo se para este vídeo: si no admite otras velocidades, con un fundido.
    private var brakeStyle: MotionBrake {
        let style = settings?.brake ?? .rate
        guard style == .rate, let item = player?.currentItem else { return style }
        return canChangeSpeed(item) ? .rate : .fade
    }

    private func speedUp() {
        guard let player, player.rate < 1 else { return }
        guard brakeStyle == .rate else { return player.play() }
        // El número se pide ya: si antes de que empiece la tarea se frena o se para, no acelera.
        let ramp = newRamp(), steps = Self.ramp.starting(from: Double(player.rate), frameRate: frameRate)
        Task { await follow(steps, upTo: 1, ramp: ramp) }
    }

    /// Lo para como diga `MotionSettings.brake` y, si después de `delay` sigue sin hacer falta, se
    /// funde con la carátula fija y se suelta. Termina antes si se cancela la tarea.
    func brake(releaseAfter delay: Duration) async {
        guard let player else { return cancelLoading() }
        isResting = true
        let ramp = newRamp()
        if !hasFrame {
            player.pause()
        } else {
            switch brakeStyle {
            case .rate:
                let steps = Self.ramp.braking(from: Double(player.rate), position: player.currentTime().seconds, frameRate: frameRate)
                guard await follow(steps, upTo: 0, ramp: ramp) else { return }
            case .fade: fadeOut(keeping: true)
            case .cut: player.pause()
            }
        }
        try? await Task.sleep(for: delay)
        if !Task.isCancelled { fadeOut() }
    }

    /// No se ve: se para sin más y, si después de `delay` sigue igual, se suelta.
    func pause(releaseAfter delay: Duration) async {
        guard let player else { return cancelLoading() }
        newRamp()
        isResting = true
        player.pause()
        try? await Task.sleep(for: delay)
        if !Task.isCancelled { release() }
    }

    // MARK: Fundido

    private func fadeIn() {
        guard !isShowing else { return }
        fades += 1
        isFading = false
        isShowing = true
    }

    /// Lo que tarda `PlayerLayer` en fundirlo.
    static let fadeDuration = 0.4

    /// Se funde con la carátula fija y, cuando ha terminado, se suelta; con
    /// `keeping`, solo se para. Se puede interrumpir: `start` lo recupera donde estaba.
    func fadeOut(keeping: Bool = false) {
        guard isShowing else {
            // Si ya se está yendo, lo suelta el fundido en marcha.
            if !keeping {
                keepsAfterFade = false
                if !hasFrame || !isFading { release() }
            }
            return
        }
        fades += 1
        isFading = true
        keepsAfterFade = keeping
        let current = fades
        isShowing = false
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.fadeDuration))
            guard let self, fades == current else { return }
            isFading = false
            // Se para cuando ya no se ve: la parada tampoco.
            if keepsAfterFade { player?.pause() } else { release() }
        }
    }

    // MARK: Parada

    /// Quita el vídeo y suelta todo lo que ocupa. Lo que se ve pasa a ser la carátula fija.
    func release() {
        generation += 1
        fades += 1
        newRamp()
        stopWaiting("soltado")
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        settings?.leave(self)
        if isYielding {
            isYielding = false
            turn += 1
        }
        guard let player else { return }
        if let wholeObserver { player.removeTimeObserver(wholeObserver) }
        wholeObserver = nil
        // Sin fotograma sigue valiendo el punto de la vez anterior: aún no se había retomado.
        if hasFrame { resumePosition = isResting ? player.currentTime() : nil }
        isResting = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        self.player = nil
        isShowing = false
        isFading = false
        hasFrame = false
    }

    /// Como `release`, y además olvida por dónde iba: la próxima vez será otro vídeo u otra visita.
    func reset() {
        release()
        resumePosition = nil
    }

    /// Todavía no hay reproductor: ni lo que se estuviera buscando ni el puesto en la cola interesan ya.
    private func cancelLoading() { release() }

    /// Este arranque no llega a nada. Devuelve el sitio aunque lo pidiera otro anterior, al que
    /// interrumpió este: solo puede devolverlo el último.
    private func abandon(_ detail: String, ifStill current: Int) {
        guard current == generation else { return }
        settings?.leave(self)
        stopWaiting(detail)
    }

    var status: MotionSettings.Video? {
        guard let player, let item = player.currentItem else { return nil }
        return .init(size: item.presentationSize, seconds: item.currentTime().seconds, rate: Double(player.rate), isPlaying: player.timeControlStatus == .playing, bytes: item.accessLog()?.events.reduce(0) { $0 + max(0, $1.numberOfBytesTransferred) } ?? 0)
    }

    // MARK: Espera

    /// Mientras llega el primer fotograma, para que las capturas de ventana lo esperen.
    private func beginWaiting() {
        guard !isWaiting else { return }
        isWaiting = true
        PaintMonitor.shared.artworkStarted()
    }

    private func stopWaiting(_ detail: String, ifStill expected: Int? = nil) {
        if let expected, expected != generation { return }
        guard isWaiting else { return }
        isWaiting = false
        interval?.end(detail)
        interval = nil
        PaintMonitor.shared.artworkFinished()
    }
}
