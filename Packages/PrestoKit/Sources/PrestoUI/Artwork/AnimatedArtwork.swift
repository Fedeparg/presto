import AVFoundation
import SwiftUI

extension View {
    /// Pone la versión en movimiento encima de una carátula fija, si la tiene y se puede.
    ///
    /// La carátula de debajo se pinta como siempre, sin esperar a nada. `size` en puntos: decide
    /// qué resolución se descarga. Con `isWanted` a `false` no se mueve aunque se vea.
    func animatedArtwork(_ source: MotionSource?, size: CGSize, cornerRadius: CGFloat = 0, isWanted: Bool = true) -> some View {
        modifier(AnimatedArtwork(source: source, size: size, cornerRadius: cornerRadius, isWanted: isWanted))
    }
}

private struct AnimatedArtwork: ViewModifier {
    let source: MotionSource?
    let size: CGSize
    let cornerRadius: CGFloat
    let isWanted: Bool

    @Environment(RootModel.self) private var root
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityPlayAnimatedImages) private var playsAnimatedImages
    @Environment(\.accessibilityDimFlashingLights) private var dimsFlashingLights
    @Environment(\.appearsActive) private var appearsActive
    @State private var motion = MotionPlayer()
    @State private var isOnScreen = false

    private var settings: MotionSettings { .shared }

    private var plan: MotionPlan {
        MotionConditions(
            hasVideo: source != nil, isEnabled: settings.isEnabled, reducesMotion: reduceMotion,
            autoplaysAnimatedImages: playsAnimatedImages, dimsFlashingLights: dimsFlashingLights, isLowPower: settings.isLowPower, isMemoryShort: settings.isMemoryShort,
            isOnScreen: isOnScreen, isWindowVisible: root.isWindowVisible && !root.isLyricsFullScreen, isAppActive: appearsActive || settings.treatsAppAsActive,
            isWanted: isWanted
        ).plan
    }

    /// Lo que obliga a volver a decidir. El tamaño no: el vídeo se estira y no se descarga otro.
    private struct Trigger: Hashable {
        var source: MotionSource?
        var plan: MotionPlan
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if let player = motion.player {
                    PlayerLayer(player: player) { motion.becameReady() }
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                        .opacity(motion.isShowing ? 1 : 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onScrollVisibilityChange(threshold: 0.1) { isOnScreen = $0 }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main)) { _ in
                settings.powerStateChanged()
            }
            .onChange(of: source) { motion.release() }
            .task(id: Trigger(source: source, plan: plan)) { await follow(plan) }
            .onDisappear { motion.release() }
    }

    private func follow(_ plan: MotionPlan) async {
        switch plan {
        case .play:
            guard let source else { return }
            let target = CGSize(width: size.width * displayScale, height: size.height * displayScale)
            await motion.start(target: target) { await root.source.motionVideo(for: source) }
            return
        case .pause(let delay):
            motion.pause()
            try? await Task.sleep(for: delay)
            // Cancelada: ha cambiado algo, y ya decide la tarea nueva.
            if !Task.isCancelled { motion.release() }
        case .linger(let delay):
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { motion.fadeOut() }
        case .off:
            motion.fadeOut()
        }
    }
}

/// La única pieza de AppKit de las carátulas animadas. SwiftUI solo tiene `VideoPlayer`, que en
/// macOS siempre lleva controles; sin ellos hay que usar la capa de AVFoundation, y SwiftUI no
/// tiene dónde ponerla. Solo pinta: cuándo, con qué fundido y durante cuánto lo decide lo de arriba.
private struct PlayerLayer: NSViewRepresentable {
    let player: AVPlayer
    let onReady: @MainActor () -> Void

    func makeNSView(context: Context) -> NSView {
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        // `accessibilityHidden` de SwiftUI no llega a esta vista: VoiceOver encontraría un elemento sin nombre.
        view.setAccessibilityHidden(true)
        view.setAccessibilityElement(false)
        context.coordinator.observation = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor in onReady() }
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.observation = nil
        (view.layer as? AVPlayerLayer)?.player = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator { var observation: NSKeyValueObservation? }
}
