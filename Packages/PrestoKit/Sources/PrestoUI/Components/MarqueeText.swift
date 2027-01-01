import AppKit
import SwiftUI

/// Una línea que, si no cabe, se desplaza despacio con los bordes fundidos, como los títulos de Música.
///
/// Da dos vueltas al aparecer y con cada texto nuevo, y se para: quieta no gasta nada. Con la ventana tapada o
/// minimizada tampoco se mueve, y al volver a verse empieza otra vez. Con «Reducir movimiento» no se mueve nunca y se
/// corta con puntos suspensivos. Quien la use pone la ayuda con el texto entero y lo que dice VoiceOver.
struct MarqueeText: View {
    let text: String

    @State private var room: CGFloat = 0
    @State private var length: CGFloat = 0
    /// La que está en marcha. Cuál, y no solo si hay una: la línea nueva de otro texto nacería moviéndose.
    @State private var moving: MarqueeRun?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isWindowShown) private var isWindowShown
    @Environment(\.marqueePace) private var pace

    var body: some View {
        let run = MarqueeRun(text: text, length: length, room: room, isAllowed: isWindowShown && !reduceMotion && !UIAutomation.disablesAnimations)
        let isMoving = moving == run
        // La línea quieta es la que ocupa sitio, y la que se ve si cabe o si no puede moverse.
        Text(verbatim: text)
            .lineLimit(1)
            .opacity(run.distance == nil ? 1 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { [$room] in $room.wrappedValue = $0 }
            .background {
                Text(verbatim: text).lineLimit(1).fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { [$length] in $length.wrappedValue = $0 }
            }
            .overlay(alignment: .leading) {
                if let distance = run.distance {
                    MarqueeGlide(distance: distance, duration: run.duration, isMoving: isMoving, startsAtRight: run.startsAtRight) {
                        HStack(spacing: MarqueeRun.gap) {
                            ForEach(0..<2, id: \.self) { _ in Text(verbatim: text).lineLimit(1).fixedSize() }
                        }
                    }
                    // Otro texto u otro hueco es otro movimiento: el que hubiera se va con su vista.
                    .id(run)
                    .frame(width: room)
                    .mask { edges(isMoving: isMoving).scaleEffect(x: run.startsAtRight ? -1 : 1) }
                }
            }
            .task(id: run) { [$moving] in await Self.move(run, $moving, pace) }
    }

    private static func move(_ run: MarqueeRun, _ moving: Binding<MarqueeRun?>, _ pace: MarqueePace) async {
        moving.wrappedValue = nil
        guard run.distance != nil else { return }
        for _ in 0..<MarqueeRun.laps {
            await pace.wait(MarqueeRun.rest)
            guard !Task.isCancelled else { return }
            moving.wrappedValue = run
            await pace.wait(.seconds(run.duration))
            guard !Task.isCancelled else { return }
            // Donde ha acabado se ve lo mismo que al empezar.
            moving.wrappedValue = nil
        }
    }

    /// El borde por el que empieza solo se funde en marcha: quieta, la primera letra se ve entera.
    private func edges(isMoving: Bool) -> some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(isMoving ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing).frame(width: MarqueeRun.edge)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: MarqueeRun.edge)
        }
    }
}

/// Cuánto se mueve una línea, y a qué ritmo.
struct MarqueeRun: Hashable {
    var text: String
    var length: CGFloat
    var room: CGFloat
    var isAllowed: Bool

    static let laps = 2
    static let rest = Duration.seconds(2)
    /// Entre el final del texto y su principio, que viene detrás.
    static let gap: CGFloat = 48
    static let edge: CGFloat = 14
    /// Puntos por segundo.
    static let speed: CGFloat = 30

    /// `nil` si cabe, si aún no se ha medido o si no puede moverse.
    var distance: CGFloat? { isAllowed && room > 0 && length > room + 0.5 ? length + Self.gap : nil }
    var duration: Double { Double((distance ?? 0) / Self.speed) }

    /// En árabe o en hebreo el principio está a la derecha, y se mueve hacia allí. Manda la primera letra, como para el
    /// sistema al ordenar la línea.
    var startsAtRight: Bool {
        guard let first = text.unicodeScalars.first(where: \.properties.isAlphabetic)?.value else { return false }
        return [0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF].contains { $0.contains(first) }
    }
}

/// Las esperas de una línea que se desplaza. Aparte para que las pruebas decidan cuándo acaban.
struct MarqueePace: Sendable {
    let wait: @MainActor @Sendable (Duration) async -> Void

    static let standard = MarqueePace { try? await Task.sleep(for: $0) }
}

extension EnvironmentValues {
    @Entry var marqueePace = MarqueePace.standard
    /// La ventana está a la vista, al menos en parte.
    @Entry var isWindowShown = true
}

/// Mueve su contenido hacia la izquierda, o hacia la derecha si empieza por ahí, sin volver a pintarlo.
///
/// Excepción de AppKit: una animación de SwiftUI la calcula la app en cada fotograma, y esta dura medio minuto por
/// canción. Con Core Animation la lleva el sistema, y la app no hace nada mientras tanto.
struct MarqueeGlide<Content: View>: NSViewRepresentable {
    let distance: CGFloat
    let duration: Double
    let isMoving: Bool
    let startsAtRight: Bool
    @ViewBuilder let content: Content

    func makeNSView(context: Context) -> MarqueeTrack { MarqueeTrack(NSHostingView(rootView: AnyView(content.environment(\.self, context.environment)))) }

    func updateNSView(_ view: MarqueeTrack, context: Context) {
        view.host.rootView = AnyView(content.environment(\.self, context.environment))
        view.startsAtRight = startsAtRight
        view.move(isMoving ? distance : nil, duration: duration)
    }

    /// Mide lo que se ve, y lo demás asoma: con el ancho de todo el texto, VoiceOver enmarcaría más allá de la ventana.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MarqueeTrack, context: Context) -> CGSize? {
        let content = nsView.host.fittingSize
        return CGSize(width: proposal.width ?? content.width, height: content.height)
    }
}

final class MarqueeTrack: NSView {
    static let key = "marquee"
    let host: NSHostingView<AnyView>
    var startsAtRight = false { didSet { if startsAtRight != oldValue { needsLayout = true } } }
    private(set) var isMoving = false
    /// Lo que recorre la última vuelta que se le ha pedido. Hacia la izquierda, negativo.
    private(set) var travel: CGFloat?

    init(_ host: NSHostingView<AnyView>) {
        self.host = host
        super.init(frame: .zero)
        wantsLayer = true
        // En la fila pequeña el título queda debajo de la barra de título, y la vista de dentro lo bajaría para apartarse.
        host.safeAreaRegions = []
        addSubview(host)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:)") }

    override func layout() {
        super.layout()
        let width = host.fittingSize.width
        host.frame = CGRect(x: startsAtRight ? bounds.width - width : 0, y: 0, width: width, height: bounds.height)
    }

    /// Ni los clics ni la ayuda son suyos: la ventana se arrastra también desde el texto.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Lo que se lee es la línea entera, y lo dice quien la use. Lo de dentro está repetido y se sale de la ventana.
    override func accessibilityChildren() -> [Any]? { [] }

    /// Al acabar una vuelta no se quita nada: la animación se va sola, y donde acaba se ve lo mismo que al empezar.
    func move(_ distance: CGFloat?, duration: Double) {
        guard isMoving != (distance != nil) else { return }
        isMoving = distance != nil
        guard let distance else { return }
        let travel = startsAtRight ? distance : -distance
        self.travel = travel
        let animation = CABasicAnimation(keyPath: "sublayerTransform.translation.x")
        (animation.fromValue, animation.toValue, animation.duration) = (0, travel, duration)
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        // A 30 puntos por segundo, más fotogramas no se notan.
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        layer?.add(animation, forKey: Self.key)
    }
}
