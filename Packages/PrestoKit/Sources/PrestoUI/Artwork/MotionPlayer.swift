import AVFoundation
import Metrics
import Observation
import SwiftUI

/// Reproductor de una carátula animada: elige la resolución, no suena, vuelve a empezar solo y
/// frena y arranca poco a poco.
///
/// Es un `AVPlayer` que salta al principio al acabar, y no `AVPlayerLooper`: así conserva lo
/// descargado (460 KB una vez, medido), mientras que cada vuelta del bucle de sistema crea otro
/// elemento y lo pide de nuevo a la red.
@MainActor
@Observable
final class MotionPlayer {
    /// `nil` mientras no haya vídeo: la vista que lo pinta tampoco existe entonces.
    private(set) var player: AVPlayer?
    /// Ya hay un fotograma en pantalla: puede tapar la carátula fija.
    private(set) var isShowing = false
    /// Cambia cuando le toca un sitio que estaba esperando: hay que volver a arrancarlo.
    private(set) var turn = 0
    /// La capa ha pintado algo, aunque ahora esté fundiéndose.
    @ObservationIgnored private var hasFrame = false

    @ObservationIgnored private var endObserver: (any NSObjectProtocol)?
    /// Cambia con cada arranque y cada parada: lo que llegue de una carga anterior se descarta.
    @ObservationIgnored private var generation = 0
    /// Cambia con cada fundido: al acabar uno que se interrumpió no hay que soltar nada.
    @ObservationIgnored private var fades = 0
    /// Cambia con cada cambio de velocidad: el que estuviera a medias lo deja.
    @ObservationIgnored private var ramps = 0
    /// Se ha parado porque no se miraba: al volver, sigue por donde iba y arranca poco a poco.
    @ObservationIgnored private var isResting = false
    /// Por dónde iba al soltarlo mientras descansaba.
    @ObservationIgnored private var resumePosition: CMTime?
    @ObservationIgnored private weak var settings: MotionSettings?
    @ObservationIgnored private var isWaiting = false
    @ObservationIgnored private var interval: Metrics.Interval?

    /// Si en este tiempo no ha dado ni un fotograma (sin red, vídeo retirado), se suelta.
    private let patience: Duration
    /// Si el vídeo admite velocidades intermedias. Los de Apple, sí (comprobado con uno de álbum,
    /// uno de artista y uno de playlist); si alguno no, se funde con la carátula fija.
    private let canChangeSpeed: @MainActor (AVPlayerItem) -> Bool

    init(patience: Duration = .seconds(15), canChangeSpeed: @escaping @MainActor (AVPlayerItem) -> Bool = { $0.canPlaySlowForward }) {
        self.patience = patience
        self.canChangeSpeed = canChangeSpeed
    }

    // MARK: Arranque

    /// Prepara el vídeo y lo pone en marcha. Si ya hay uno, solo lo reanuda.
    /// - Parameter target: píxeles que va a ocupar.
    func start(target: CGSize, settings: MotionSettings = .shared, source: () async -> URL?) async {
        if player != nil {
            isResting = false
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
        beginWaiting()
        interval = Metrics.begin("motion.start")
        guard let list = await source(), current == generation, !Task.isCancelled else { return abandon("sin vídeo", ifStill: current) }
        self.settings = settings
        guard settings.claim(self) else { return stopWaiting("no hay sitio", ifStill: current) }
        guard let item = await Self.item(for: list, target: target) else { return abandon("ninguna variante sirve", ifStill: current) }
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
        self.player = player
        if let resumePosition {
            // Aparece quieto donde estaba; se pone en marcha cuando ya se ve.
            let tolerance = CMTime(value: 1, timescale: 10)
            player.seek(to: resumePosition, toleranceBefore: tolerance, toleranceAfter: tolerance) { _ in }
        } else {
            player.play()
        }
        await giveUpIfBlank()
    }

    /// Ya tiene sitio de los ocho.
    func gotPlace() { turn += 1 }

    /// El vídeo con la resolución que toca. `nil` si es una lista en la que ninguna sirve.
    static func item(for list: URL, target: CGSize) async -> AVPlayerItem? {
        // Con «Modo de datos reducidos» no se descarga un adorno.
        let options: [String: Any] = [AVURLAssetAllowsConstrainedNetworkAccessKey: false]
        let asset = AVURLAsset(url: list, options: options)
        let variants = await MotionVariant.all(in: asset)
        let choice = MotionVariant.best(for: target, among: variants)
        // Un fichero suelto no tiene variantes y se reproduce tal cual.
        guard choice != nil || list.pathExtension.lowercased() != "m3u8" else { return nil }
        let item = AVPlayerItem(asset: choice.map { AVURLAsset(url: $0.url, options: options) } ?? asset)
        item.preferredForwardBufferDuration = 2
        return item
    }

    /// La capa ya tiene un fotograma que enseñar.
    func becameReady() {
        guard let player, !hasFrame else { return }
        hasFrame = true
        fadeIn()
        if resumePosition != nil {
            resumePosition = nil
            if !isResting { speedUp() }
        }
        stopWaiting(status.map { "\(Int($0.size.width))×\(Int($0.size.height))" } ?? "\(player.rate)")
    }

    private func giveUpIfBlank() async {
        let current = generation
        try? await Task.sleep(for: patience)
        if current == generation, !hasFrame, !Task.isCancelled { release() }
    }

    // MARK: Velocidad

    /// Lo que tarda en frenar del todo, o en alcanzar la velocidad normal.
    static let rampDuration = 1.0
    static let rampSteps = 20

    /// Velocidad en cada paso, con las curvas del sistema: al frenar pierde primero casi toda, y al
    /// arrancar la gana al final.
    static func ramp(from: Double, to: Double) -> [Double] {
        let curve: UnitCurve = to < from ? .easeOut : .easeIn
        return (1..<rampSteps).map { from + (to - from) * curve.value(at: Double($0) / Double(rampSteps)) } + [to]
    }

    /// Deja sin efecto el cambio de velocidad que hubiera, aunque aún no haya empezado.
    @discardableResult
    private func newRamp() -> Int {
        ramps += 1
        return ramps
    }

    /// `false` si por el camino, o antes de empezar, se ha pedido otro cambio de velocidad.
    @discardableResult
    private func changeSpeed(to target: Double, ramp current: Int) async -> Bool {
        guard let player, current == ramps else { return false }
        for speed in Self.ramp(from: Double(player.rate), to: target) {
            player.rate = Float(speed)
            // Sin `try`: si se cancela la tarea, quien la sustituye decide qué hacer.
            try? await Task.sleep(for: .seconds(Self.rampDuration / Double(Self.rampSteps)))
            guard current == ramps, !Task.isCancelled else { return false }
        }
        return true
    }

    private func speedUp() {
        guard let player, player.rate < 1 else { return }
        guard let item = player.currentItem, canChangeSpeed(item) else { return player.play() }
        // El número se pide ya: si antes de que empiece la tarea se frena o se para, no acelera.
        let ramp = newRamp()
        Task { await changeSpeed(to: 1, ramp: ramp) }
    }

    /// Frena en un segundo y, si después de `delay` sigue sin hacer falta, se funde con la carátula
    /// fija y se suelta. Termina antes si se cancela la tarea.
    func brake(releaseAfter delay: Duration) async {
        guard let player, let item = player.currentItem else { return cancelLoading() }
        isResting = true
        let ramp = newRamp()
        if !hasFrame {
            player.pause()
        } else if !canChangeSpeed(item) {
            return fadeOut()
        } else if player.rate > 0 {
            guard await changeSpeed(to: 0, ramp: ramp) else { return }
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
        withAnimation(.smooth) { isShowing = true }
    }

    /// Se funde con la carátula fija y, cuando el sistema avisa de que ha terminado, se suelta.
    /// Se puede interrumpir: `start` lo recupera donde estaba.
    func fadeOut() {
        guard isShowing else {
            // Si ya se está yendo, lo suelta el fundido en marcha.
            if !hasFrame { release() }
            return
        }
        fades += 1
        let current = fades
        withAnimation(.smooth) { isShowing = false } completion: { [weak self] in
            guard let self, fades == current else { return }
            release()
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
        guard let player else { return }
        // Sin fotograma sigue valiendo el punto de la vez anterior: aún no se había retomado.
        if hasFrame { resumePosition = isResting ? player.currentTime() : nil }
        isResting = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        self.player = nil
        isShowing = false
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
        return .init(size: item.presentationSize, seconds: item.currentTime().seconds, rate: Double(player.rate), isPlaying: player.timeControlStatus == .playing)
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
