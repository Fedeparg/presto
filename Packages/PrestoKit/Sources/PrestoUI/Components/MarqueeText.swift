import SwiftUI

/// Una línea que, si no cabe, se desplaza despacio con los bordes fundidos, como los títulos de Música.
///
/// Da dos vueltas al aparecer y con cada texto nuevo, y se para: quieta no gasta nada. Con «Reducir movimiento» no se
/// mueve y se corta con puntos suspensivos. Quien la use pone la ayuda con el texto entero y lo que dice VoiceOver.
struct MarqueeText: View {
    let text: String

    @State private var room: CGFloat = 0
    @State private var length: CGFloat = 0
    @State private var offset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let run = MarqueeRun(text: text, length: length, room: room, isAllowed: !reduceMotion && !UIAutomation.disablesAnimations)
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
                if run.distance != nil {
                    HStack(spacing: MarqueeRun.gap) {
                        ForEach(0..<2, id: \.self) { _ in Text(verbatim: text).lineLimit(1).fixedSize() }
                    }
                    .offset(x: offset)
                    .frame(width: room, alignment: .leading)
                    .mask { edges(isMoving: offset != 0) }
                }
            }
            .task(id: run) { [$offset] in await Self.move(run, $offset) }
    }

    private static func move(_ run: MarqueeRun, _ offset: Binding<CGFloat>) async {
        offset.wrappedValue = 0
        guard let distance = run.distance else { return }
        for _ in 0..<MarqueeRun.laps {
            try? await Task.sleep(for: MarqueeRun.rest)
            guard !Task.isCancelled else { return }
            withAnimation(.linear(duration: run.duration)) { offset.wrappedValue = -distance }
            try? await Task.sleep(for: .seconds(run.duration))
            guard !Task.isCancelled else { return }
            // Donde ha acabado se ve lo mismo que al empezar.
            offset.wrappedValue = 0
        }
    }

    /// El borde de la izquierda solo se funde en marcha: quieta, la primera letra se ve entera.
    private func edges(isMoving: Bool) -> some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(isMoving ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing).frame(width: MarqueeRun.edge)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: MarqueeRun.edge)
        }
        .animation(nil, value: isMoving)
    }
}

/// Cuánto se mueve una línea, y a qué ritmo.
struct MarqueeRun: Equatable {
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
}
