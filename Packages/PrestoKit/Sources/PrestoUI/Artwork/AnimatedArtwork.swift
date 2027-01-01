import AVFoundation
import SwiftUI

extension View {
    /// Pone la versión en movimiento encima de una carátula fija, si la tiene y se puede.
    ///
    /// La carátula de debajo se pinta como siempre, sin esperar a nada. `size` en puntos: decide
    /// qué resolución se descarga. `hasBorder` repite encima el borde de la carátula fija. `reflection`: en una
    /// tarjeta vertical, un vídeo que resulte ser cuadrado va arriba, como la carátula, y esto lo prolonga.
    func animatedArtwork(_ source: MotionSource?, size: CGSize, cornerRadius: CGFloat = 0, hasBorder: Bool = false, reflection: CGImage? = nil, settings: MotionSettings = .shared) -> some View {
        modifier(AnimatedArtwork(source: source, size: size, cornerRadius: cornerRadius, hasBorder: hasBorder, reflection: reflection, settings: settings))
    }
}

private struct AnimatedArtwork: ViewModifier {
    let source: MotionSource?
    let size: CGSize
    let cornerRadius: CGFloat
    let hasBorder: Bool
    let reflection: CGImage?
    let settings: MotionSettings

    @Environment(RootModel.self) private var root
    @Environment(\.displayScale) private var displayScale
    @Environment(\.motionAccessibility) private var accessibility
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.isPageShown) private var isPageShown
    @State private var motion = MotionPlayer(spot: .unseen)
    @State private var isOnScreen = false

    private var plan: MotionPlan {
        MotionConditions(
            hasVideo: source != nil, isEnabled: settings.isEnabled, accessibility: accessibility,
            isLowPower: settings.isLowPower, isMemoryShort: settings.isMemoryShort,
            isOnScreen: isOnScreen && isPageShown, isWindowVisible: (root.isWindowVisible || settings.treatsWindowAsVisible) && !root.isLyricsFullScreen, isAppActive: appearsActive || settings.treatsAppAsActive
        ).plan
    }

    /// Lo que obliga a volver a decidir. El tamaño no: el vídeo se estira y no se descarga otro.
    private struct Trigger: Hashable {
        var source: MotionSource?
        var plan: MotionPlan
        var turn: Int
    }

    func body(content: Content) -> some View {
        let _ = BodyCount.add("AnimatedArtwork")
        content
            .overlay(alignment: .top) {
                if let player = motion.player {
                    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    let isOnTop = motion.isSquare && size.height > size.width && reflection != nil
                    // El vídeo se funde en el servidor. Lo de encima, no: el borde es igual que el de la carátula fija.
                    PlayerLayer(player: player, isShowing: motion.isShowing) { motion.becameReady() }
                        .frame(height: isOnTop ? size.width : nil)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .overlay(alignment: .bottom) { if isOnTop, motion.isShowing, let reflection { CardReflection(image: reflection, size: size) } }
                        .clipShape(shape)
                        .overlay { if hasBorder, motion.isShowing { ArtworkBorder(shape: shape) } }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .background(alignment: .bottom) {
                // El sistema no cuenta como visible lo que queda en el margen que la página reserva
                // para la barra del reproductor, aunque se vea. Esta zona, que sube ese mismo
                // margen por encima de la carátula, sí se cuenta en cuanto la carátula asoma.
                Color.clear
                    .frame(width: size.width, height: size.height + PageLayout.playerClearance)
                    .onScrollVisibilityChange(threshold: 0.1) { isVisible in
                        isOnScreen = isVisible
                        move { $0.isOnScreen = isVisible && isPageShown }
                    }
                    .onScrollVisibilityChange(threshold: 0.5) { isMostly in move { $0.isMostlyOnScreen = isMostly } }
                    .onGeometryChange(for: CGPoint.self) { $0.frame(in: .named(PageSpace.name)).origin } action: { origin in
                        move { $0.origin = CGPoint(x: origin.x.rounded(), y: origin.y.rounded()) }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onChange(of: source) { motion.reset() }
            .onChange(of: isPageShown) { move { $0.isOnScreen = isOnScreen && isPageShown } }
            .task(id: Trigger(source: source, plan: plan, turn: motion.turn)) { await follow(plan) }
            .onDisappear { motion.reset() }
    }

    /// No repinta nada: solo cuenta al repartir los sitios.
    private func move(_ change: (inout MotionSpot) -> Void) {
        change(&motion.spot)
        settings.spotChanged()
    }

    private func follow(_ plan: MotionPlan) async {
        motion.spot.window = ObjectIdentifier(root)
        switch plan {
        case .play:
            guard let source else { return }
            let target = CGSize(width: size.width * displayScale, height: size.height * displayScale)
            await motion.start(target: target, settings: settings) { await root.source.motionVideo(for: source) }
        case .pause(let delay): await motion.pause(releaseAfter: delay)
        case .brake(let delay): await motion.brake(releaseAfter: delay)
        case .off: motion.fadeOut()
        }
    }
}

/// La única pieza de AppKit de las carátulas animadas. SwiftUI solo tiene `VideoPlayer`, que en
/// macOS siempre lleva controles; sin ellos hay que usar la capa de AVFoundation, y SwiftUI no
/// tiene dónde ponerla. Solo pinta: cuándo, con qué fundido y durante cuánto lo decide lo de arriba.
struct PlayerLayer: NSViewRepresentable {
    let player: AVPlayer
    var isShowing = true
    let onReady: @MainActor () -> Void

    func makeNSView(context: Context) -> NSView {
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        layer.opacity = isShowing ? 1 : 0
        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        context.coordinator.observation = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor in onReady() }
        }
        return view
    }

    /// Si se suelta uno y llega otro antes de repintar, la vista es la misma.
    func updateNSView(_ view: NSView, context: Context) {
        guard let layer = view.layer as? AVPlayerLayer else { return }
        if layer.player !== player { layer.player = player }
        let opacity: Float = isShowing ? 1 : 0
        guard layer.opacity != opacity else { return }
        // Con una animación de SwiftUI la app pintaba la ventana entera durante un segundo por cada vídeo que entra.
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
        fade.duration = MotionPlayer.fadeDuration
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = opacity
        CATransaction.commit()
        layer.add(fade, forKey: "opacity")
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.observation = nil
        (view.layer as? AVPlayerLayer)?.player = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator { var observation: NSKeyValueObservation? }
}
