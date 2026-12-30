import AVFoundation
import Metrics
import Observation

/// Reproductor de una carátula animada: elige la resolución, no suena y vuelve a empezar solo.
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

    @ObservationIgnored private var endObserver: (any NSObjectProtocol)?
    /// Cambia con cada arranque y cada parada: lo que llegue de una carga anterior se descarta.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isWaiting = false
    @ObservationIgnored private var interval: Metrics.Interval?

    /// Si en este tiempo no ha dado ni un fotograma (sin red, vídeo retirado), se suelta.
    private static let patience = Duration.seconds(15)
    static let fade = 0.5

    /// Prepara el vídeo y lo pone en marcha. Si ya hay uno, solo lo reanuda.
    /// - Parameter target: píxeles que va a ocupar.
    func start(target: CGSize, settings: MotionSettings = .shared, source: () async -> URL?) async {
        if let player {
            settings.activate(self)
            player.play()
            return
        }
        generation += 1
        let current = generation
        beginWaiting()
        interval = Metrics.begin("motion.start")
        guard let list = await source(), current == generation, !Task.isCancelled else { return stopWaiting("sin vídeo", ifStill: current) }
        // Con «Modo de datos reducidos» no se descarga un adorno.
        let options: [String: Any] = [AVURLAssetAllowsConstrainedNetworkAccessKey: false]
        let asset = AVURLAsset(url: list, options: options)
        let variants = ((try? await asset.load(.variants)) ?? []).compactMap(MotionVariant.init)
        guard current == generation, !Task.isCancelled else { return stopWaiting("cancelado", ifStill: current) }
        // Un fichero suelto no tiene variantes; una lista en la que no cabe ninguna no se reproduce.
        let isList = list.pathExtension.lowercased() == "m3u8"
        let choice = MotionVariant.best(for: target, among: variants)
        guard choice != nil || !isList else { return stopWaiting("ninguna variante sirve", ifStill: current) }

        let item = AVPlayerItem(asset: choice.map { AVURLAsset(url: $0.url, options: options) } ?? asset)
        item.preferredForwardBufferDuration = 2
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.allowsExternalPlayback = false
        // Un adorno no debe impedir que la pantalla se apague.
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .none
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak player] _ in
            player?.seek(to: .zero)
        }
        settings.activate(self)
        self.player = player
        player.play()

        try? await Task.sleep(for: Self.patience)
        if current == generation, !isShowing, !Task.isCancelled { release() }
    }

    /// La capa ya tiene un fotograma que enseñar.
    func becameReady() {
        guard player != nil, !isShowing else { return }
        isShowing = true
        stopWaiting(status.map { "\(Int($0.size.width))×\(Int($0.size.height))" } ?? "")
    }

    func pause() { player?.pause() }

    /// Quita el vídeo y suelta todo lo que ocupa. Lo que se ve pasa a ser la carátula fija.
    func release() {
        generation += 1
        stopWaiting("soltado")
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        guard let player else { return }
        player.pause()
        player.replaceCurrentItem(with: nil)
        self.player = nil
        isShowing = false
    }

    var status: (size: CGSize, seconds: Double, isPlaying: Bool)? {
        guard let player, let item = player.currentItem else { return nil }
        return (item.presentationSize, item.currentTime().seconds, player.timeControlStatus == .playing)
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
