import SwiftUI

/// Una fila de tarjetas tal como se ve y nada más: carátulas y textos, sin nada que pulsar.
///
/// Es lo primero que se monta de una fila (`CardGridRow`) y cuesta varias veces menos que sus tarjetas: cada pieza es una
/// imagen suelta, sin modificadores propios ni una tarea por carátula. Tiene que quedar igual que ellas, porque después se
/// cambia una cosa por la otra a la vista.
struct CardRowSketch: View {
    let cards: [MediaCard]
    let side: CGFloat
    let spacing: CGFloat

    @Environment(\.displayScale) private var displayScale
    @Environment(\.textScale) private var textScale
    @Environment(\.layoutDirection) private var direction
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.coverPalette) private var palette
    @State private var covers = Covers()
    /// Cambia al llegar carátulas, para repintar.
    @State private var revision = 0

    /// Las imágenes que se están pintando. No se observa: las que ya estaban en memoria no repintan nada.
    @MainActor private final class Covers {
        /// By place in the row, each one with the cover it is: the cards of a row can change.
        var images: [Int: (artwork: ArtworkSpec?, image: NSImage)] = [:]
        var isWaiting = false
    }

    /// Las de un concierto se pintan de otra manera.
    static func canDraw(_ cards: some Sequence<MediaCard>) -> Bool { cards.allSatisfy { $0.concert == nil } }

    private var textHeight: CGFloat { MediaCardView.height(side: 0, textScale: textScale) }

    var body: some View {
        let _ = revision
        let _ = fill()
        ZStack(alignment: .topLeading) {
            ForEach(cards.indices, id: \.self) { index in
                let card = cards[index], size = card.shape.size(width: side), x = CGFloat(index) * (side + spacing)
                cover(index, card, size).offset(x: x)
                caption(card).offset(x: x, y: size.height + MediaCardView.textGap)
            }
        }
        .frame(width: max(0, CGFloat(cards.count) * (side + spacing) - spacing), height: (cards.map { $0.shape.size(width: side).height }.max() ?? 0) + textHeight, alignment: .topLeading)
        .accessibilityHidden(true)
        .task(id: cards.map(\.artwork)) { await load() }
    }

    @ViewBuilder private func cover(_ index: Int, _ card: MediaCard, _ size: CGSize) -> some View {
        let isCircle = card.shape == .circle
        let shape = RoundedRectangle(cornerRadius: isCircle ? size.width / 2 : ArtworkView.cornerRadius, style: isCircle ? .circular : .continuous)
        if let image = covers.images[index]?.image {
            Image(nsImage: image).resizable().scaledToFill().frame(width: size.width, height: size.height).clipShape(shape).overlay { ArtworkBorder(shape: shape) }
        } else if card.artwork?.urlTemplate.isEmpty == false {
            ArtworkView.background(of: card.artwork).frame(width: size.width, height: size.height).clipShape(shape).overlay { ArtworkBorder(shape: shape) }
        } else {
            ArtworkView(nil, size: size, isCircle: isCircle, placeholder: card.shape.placeholder)
        }
    }

    @ViewBuilder private func caption(_ card: MediaCard) -> some View {
        if textScale == 1, direction == .leftToRight, card.opensSomething, let image = CaptionPainter.shared.image(of: card, width: side, scale: displayScale, ink: CaptionInk(scheme, contrast, palette)) {
            Image(decorative: image, scale: displayScale).renderingMode(.template).foregroundStyle(CaptionInk.tint(scheme, palette))
        } else {
            CardCaption(card: card, size: CGSize(width: side, height: textHeight - MediaCardView.textGap))
        }
    }

    private func request(_ card: MediaCard) -> ArtworkRequest? { ArtworkRequest(card.artwork, size: card.shape.size(width: ArtworkStep.size(side)), scale: displayScale) }

    private func fill() {
        for (index, card) in cards.enumerated() where covers.images[index].map({ $0.artwork != card.artwork }) ?? true {
            covers.images[index] = (request(card)?.cachedImage ?? LastArtwork.shared.image(of: card.artwork)).map { (card.artwork, $0) }
        }
    }

    /// Las que falten, a la vez. Si la fila se va antes, se dejan.
    private func load() async {
        let missing = cards.enumerated().compactMap { index, card in covers.images[index] == nil ? request(card).map { (index, card.artwork, $0) } : nil }
        guard !missing.isEmpty else { return }
        let tasks = missing.map { index, artwork, request in
            Task { @MainActor in
                let image = try? await request.load { show($0, of: artwork, at: index) }
                guard let image, !Task.isCancelled else { return }
                LastArtwork.shared.keep(image, of: artwork)
                show(image, of: artwork, at: index)
            }
        }
        await withTaskCancellationHandler { for task in tasks { await task.value } } onCancel: { for task in tasks { task.cancel() } }
    }

    /// Las que llegan juntas se pintan de una vez.
    private func show(_ image: NSImage, of artwork: ArtworkSpec?, at index: Int) {
        guard !Task.isCancelled else { return }
        covers.images[index] = (artwork, image)
        guard !covers.isWaiting else { return }
        covers.isWaiting = true
        Task { @MainActor in
            covers.isWaiting = false
            revision += 1
        }
    }
}

/// Cuántas tarjetas de una fila están ya montadas.
@MainActor
@Observable
final class RowStage {
    private(set) var mounted: Int
    private(set) var isDone: Bool
    @ObservationIgnored let id: CardRowID
    @ObservationIgnored let count: Int
    /// Dónde está en la ventana. Lo apunta la fila en cada paso, sin avisar a nadie.
    @ObservationIgnored nonisolated(unsafe) var frame = CGRect.null

    init(_ id: CardRowID, count: Int, isDone: Bool) { (self.id, self.count, self.isDone, mounted) = (id, count, isDone, isDone ? count : 0) }

    /// Unas pocas más. Con todas, la fila deja de ser un dibujo.
    func mount(_ more: Int) {
        guard !isDone else { return }
        mounted = more < count - mounted ? mounted + more : count
        if mounted == count { isDone = true }
    }
}

/// Convierte en tarjetas las filas dibujadas, cuando dejan de entrar filas nuevas.
///
/// Recorriendo deprisa una biblioteca larga entra una fila en cada fotograma, y sus tarjetas enteras no caben en él. Así, lo que
/// solo se ve pasar no llega a montarse; donde la página se calma se monta a razón de dos por fotograma, primero lo que se ve.
@MainActor
final class GridPace {
    /// Cuánto tiene que llevar sin entrar una fila. Solo lo cambian las pruebas.
    static var calm = Duration.milliseconds(60)
    static let step = Duration.milliseconds(8), perStep = 2

    private unowned let place: GridPlace
    private let hands: CardHands
    private var waiting: [RowStage] = []
    private var lastEntry = ContinuousClock.now
    private var task: Task<Void, Never>?

    init(place: GridPlace, hands: CardHands = .shared) { (self.place, self.hands) = (place, hands) }

    func add(_ row: RowStage) {
        guard !row.isDone, !waiting.contains(where: { $0 === row }) else { return }
        // Puede haber empezado a hacer falta entre que se hizo y que se ve.
        guard !hands.areNeeded else { return row.mount(row.count) }
        waiting.append(row)
        lastEntry = .now
        hands.add(row)
        guard task == nil else { return }
        task = Task { [weak self] in
            while let self, self.advance() { try? await Task.sleep(for: Self.step) }
        }
    }

    func remove(_ row: RowStage) {
        waiting.removeAll { $0 === row }
        hands.remove(row)
    }

    /// - Returns: si queda algo por montar.
    private func advance() -> Bool {
        for row in waiting where row.isDone { remove(row) }
        guard !waiting.isEmpty else {
            task = nil
            return false
        }
        if ContinuousClock.now - lastEntry >= Self.calm { (waiting.first { place.isSeen($0.id) } ?? waiting[0]).mount(Self.perStep) }
        return true
    }
}
