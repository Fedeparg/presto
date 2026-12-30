import AVFoundation
import Metrics
import Observation
import SwiftUI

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
    /// La capa ha pintado algo, aunque ahora esté fundiéndose.
    @ObservationIgnored private var hasFrame = false

    @ObservationIgnored private var endObserver: (any NSObjectProtocol)?
    /// Cambia con cada arranque y cada parada: lo que llegue de una carga anterior se descarta.
    @ObservationIgnored private var generation = 0
    /// Cambia con cada fundido: al acabar uno que se interrumpió no hay que soltar nada.
    @ObservationIgnored private var fades = 0
    @ObservationIgnored private var isWaiting = false
    @ObservationIgnored private var interval: Metrics.Interval?

    /// Si en este tiempo no ha dado ni un fotograma (sin red, vídeo retirado), se suelta.
    private static let patience = Duration.seconds(15)

    /// Prepara el vídeo y lo pone en marcha. Si ya hay uno, solo lo reanuda.
    /// - Parameter target: píxeles que va a ocupar.
    func start(target: CGSize, settings: MotionSettings = .shared, source: () async -> URL?) async {
        if let player {
            settings.activate(self)
            player.play()
            if hasFrame { fadeIn() }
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
        if current == generation, !hasFrame, !Task.isCancelled { release() }
    }

    /// La capa ya tiene un fotograma que enseñar.
    func becameReady() {
        guard player != nil, !hasFrame else { return }
        hasFrame = true
        fadeIn()
        stopWaiting(status.map { "\(Int($0.size.width))×\(Int($0.size.height))" } ?? "")
    }

    func pause() { player?.pause() }

    private func fadeIn() {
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

    /// Quita el vídeo y suelta todo lo que ocupa. Lo que se ve pasa a ser la carátula fija.
    func release() {
        generation += 1
        stopWaiting("soltado")
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        fades += 1
        guard let player else { return }
        player.pause()
        player.replaceCurrentItem(with: nil)
        self.player = nil
        isShowing = false
        hasFrame = false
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
