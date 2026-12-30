import AppKit
import PrestoUI

/// Reproductor de vídeo de mentira: pinta un color y avanza con el reloj, sin red, sin cuenta y sin WebKit.
@MainActor
final class PreviewVideo {
    static let shared = PreviewVideo()
    nonisolated static let failingID = "video-error"

    let model = VideoPlayerModel()
    /// Lo que le ha pedido la ventana, en orden.
    private(set) var orders: [String] = []
    private var starting: Task<Void, Never>?
    private let duration = 212.0

    private init() {
        var actions = VideoActions()
        actions.play = { [weak self] in self?.note("play"); self?.report(.playing) }
        actions.pause = { [weak self] in self?.note("pause"); self?.starting?.cancel(); self?.report(.paused) }
        actions.seek = { [weak self] in self?.note("seek \(Int($0.rounded()))") }
        actions.setVolume = { [weak self] _ in self?.note("volume") }
        actions.retry = { [weak self] in self?.note("retry"); self?.start(fails: false) }
        actions.openInMusic = { [weak self] in self?.note("music"); return nil }
        actions.close = { [weak self] in
            self?.note("close")
            self?.starting?.cancel()
            self?.model.dismiss()
        }
        model.actions = actions
    }

    func open(_ item: VideoItem) {
        note("open")
        model.present(item, volume: 0.6)
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.systemIndigo.cgColor
        model.surface = view
        start(fails: item.id == Self.failingID)
    }

    private func start(fails: Bool) {
        starting?.cancel()
        model.update(phase: .loading, position: 0, duration: nil)
        starting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.report(fails ? .failed(message: "El vídeo de prueba falla a propósito.") : .playing)
        }
    }

    private func report(_ phase: VideoPhase) { model.update(phase: phase, position: model.position, duration: duration) }
    private func note(_ order: String) { orders.append(order) }
}
