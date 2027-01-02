import AppKit
import SwiftUI

/// Canciones, como en Música: una tabla con una línea por canción, sin carátulas.
///
/// No es `Table`, que al recorrerla perdía la cuarta parte de los fotogramas: cada una de sus celdas es una vista entera. Aquí
/// las canciones van dibujadas de unas pocas en unas pocas (`SongBlock`) y lo que se pulsa es una sola pieza que está donde
/// esté el ratón (`SongHands`). Tampoco es una lista perezosa, que no suelta lo que ya ha montado: los dibujos son los que
/// caben en la ventana y pocos más, y al desplazarse los que salen por un lado entran por el otro. Las cifras, en `docs/fases/fase-10-tabla-canciones.md`.
struct SongsPage: View {
    let title: String
    let tracks: [TrackRow]
    let page: PageModel

    @Environment(RootModel.self) private var root
    @Environment(\.pageLayout) private var layout
    @Environment(\.textScale) private var textScale
    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var usesSwitchControl
    @Environment(\.offersEveryMenuAction) private var offersAll
    @PlayerClearance private var playerClearance
    @State private var place: SongPlace
    @State private var position: ScrollPosition
    /// Los anchos que se han cambiado. Vacío: llenan la página.
    @State private var chosen: [ListSort.Field: CGFloat]

    init(title: String, tracks: [TrackRow], page: PageModel) {
        (self.title, self.tracks, self.page) = (title, tracks, page)
        _position = State(initialValue: page.scrollOffset > 0 ? ScrollPosition(y: page.scrollOffset) : ScrollPosition())
        _place = State(initialValue: SongPlace(count: tracks.count, offset: page.scrollOffset))
        _chosen = State(initialValue: SongWidths(defaults: page.memory.defaults).load())
    }

    var body: some View {
        let _ = BodyCount.add("SongsPage")
        let columns = SongColumns(width: layout.width, scale: textScale, showsPlays: page.songPlays?.isKnown == true, chosen: chosen)
        ScrollView(.vertical) {
            rows(columns)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(height: CGFloat(tracks.count) * columns.rowHeight, alignment: .topLeading)
                .background(alignment: .topLeading) { TableAnchor(place: place).frame(width: 0, height: 0) }
                .overlay(alignment: .topLeading) { SongHandsLayer(tracks: tracks, columns: columns, page: page, place: place) }
        }
        .contentMargins(.bottom, playerClearance, for: .scrollContent)
        .scrollEdgeEffectHidden(true, for: .top)
        .scrollPosition($position)
        .onScrollGeometryChange(for: SongPlace.Sight.self) {
            SongPlace.Sight(offset: $0.contentOffset.y + $0.contentInsets.top, height: $0.containerSize.height - $0.contentInsets.top - $0.contentInsets.bottom, covered: $0.contentInsets.bottom)
        } action: { old, new in
            // Las primeras medidas llegan antes de recuperar la posición y la pisarían.
            if place.isTracking { page.scrollOffset = max(0, new.offset) }
            place.look(new, hasMoved: old.offset != new.offset)
        }
        .onContinuousHover(coordinateSpace: .global) { place.hover($0) }
        .safeAreaInset(edge: .top, spacing: 0) { if !tracks.isEmpty { SongHeader(columns: columns, page: page, resize: resize) } }
        // Las columnas van de izquierda a derecha, que es como se dibujan.
        .environment(\.layoutDirection, .leftToRight)
        .overlay { if tracks.isEmpty { EmptyListNotice(page: page).centeredAbovePlayer() } }
        .modifier(TrackKeyboard(page: page) { reveal($0) })
        .modifier(TrackReveal(page: page) { if tracks.indices.contains($0) { reveal($0) } })
        // Al ordenar o buscar, a lo elegido; si no hay nada o se está buscando, al principio.
        .onChange(of: page.arrangements) {
            // This comes before the one below, and without the filter there are more rows than the last time.
            place.measure(count: tracks.count, rowHeight: columns.rowHeight)
            if !page.request.isFiltering, let selected = page.selectedTrack { reveal(selected, centered: true) } else { position.scrollTo(y: 0) }
        }
        .onChange(of: [CGFloat(tracks.count), columns.rowHeight], initial: true) { place.measure(count: tracks.count, rowHeight: columns.rowHeight) }
        .onAppear {
            place.appear(root: root, page: page)
            root.source.loadPlays()
            AfterCommit.run { place.track() }
        }
        .onDisappear { place.disappear() }
    }

    @ViewBuilder private func rows(_ columns: SongColumns) -> some View {
        if usesVoiceOver || usesSwitchControl || offersAll {
            // VoiceOver avanza de un elemento al siguiente, y lo que no está puesto no existe para él: la perezosa va poniendo más.
            LazyVStack(spacing: 0) {
                ForEach(0..<SongBlock.count(tracks.count), id: \.self) { SongBlock(slot: SongSlot(block: $0), tracks: tracks, columns: columns, page: page, root: root, place: place, hasMenus: true) }
            }
        } else {
            SongPool(tracks: tracks, columns: columns, page: page, root: root, place: place)
        }
    }

    /// - Parameter isDone: se ha soltado. Hasta entonces no se guarda.
    private func resize(_ widths: [ListSort.Field: CGFloat], isDone: Bool) {
        // Las que ahora no caben conservan el suyo.
        chosen = widths.isEmpty ? [:] : chosen.merging(widths) { $1 }
        if isDone { SongWidths(defaults: page.memory.defaults).save(chosen) }
    }

    private func reveal(_ row: Int, centered: Bool = false) {
        if let offset = place.offset(toSee: row, centered: centered) { position.scrollTo(y: offset) }
    }
}

// MARK: Dónde está todo

/// Por dónde va la tabla y qué fila tiene el ratón encima.
///
/// Todas las filas miden lo mismo: de un punto se sabe cuál es sin preguntar a ninguna vista.
@MainActor
@Observable
final class SongPlace {
    struct Sight: Equatable {
        var offset: CGFloat = 0
        /// Lo que se ve entre la cabecera y la cápsula.
        var height: CGFloat = 0
        /// Y lo que tapa la cápsula, que también se ve por detrás.
        var covered: CGFloat = 0
    }

    /// La fila con el ratón encima. Mientras la tabla se mueve, ninguna.
    private(set) var pointed: Int?

    /// Los dibujos que hay puestos. Solo cambia al cambiar el alto de la ventana; al desplazarse cambia lo que lleva cada uno.
    private(set) var slots: [SongSlot] = []

    @ObservationIgnored private(set) var count = 0
    @ObservationIgnored private(set) var rowHeight: CGFloat = 24
    /// La página ya se ha visto: su posición se apunta, y se dibuja también lo de los lados.
    @ObservationIgnored private(set) var isTracking = false
    @ObservationIgnored private(set) var sight = Sight()
    /// Dónde está el principio de la tabla, en la ventana. Se apunta en cada paso, sin avisar a nadie.
    @ObservationIgnored nonisolated(unsafe) var origin = CGPoint.zero
    @ObservationIgnored private var pointer: CGPoint?
    @ObservationIgnored private var resting: Task<Void, Never>?
    @ObservationIgnored private var prepared: TrackRow?
    @ObservationIgnored private weak var root: RootModel?
    @ObservationIgnored private weak var page: PageModel?
    @ObservationIgnored private var monitor: Any?
    /// Only says which scroll view is the table's.
    @ObservationIgnored fileprivate weak var anchor: NSView?
    @ObservationIgnored let voices = SongVoices()
    /// Lo que se veía en la última: al abrir se dibuja justo eso, antes de haber medido nada.
    private static var lastHeight: CGFloat = 800

    /// - Parameter offset: por dónde se dejó la página.
    init(count: Int = 0, offset: CGFloat = 0) {
        self.count = count
        sight.offset = max(0, offset)
        fill()
    }

    func appear(root: RootModel, page: PageModel) {
        (self.root, self.page) = (root, page)
        guard monitor == nil else { return }
        // Antes de que le llegue a la ventana: la fila que se pulsa ya tiene con qué atenderlo, aunque la tabla siga en marcha.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.press(event) }
            return event
        }
    }

    func disappear() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        pointer = nil
        leave()
    }

    func track() {
        isTracking = true
        fill()
    }

    func measure(count: Int, rowHeight: CGFloat) {
        (self.count, self.rowHeight) = (count, rowHeight)
        fill()
    }

    /// Los trozos que se ven y un par por cada lado, de uno en uno: con más se abre más tarde y se ocupa más, y avanzando de
    /// varios en varios cada salto cuesta un parón. Las cifras, en el documento.
    private func fill() {
        let height = CGFloat(SongBlock.size) * rowHeight, total = SongBlock.count(count)
        let shown = sight.height > 0 ? sight.height + sight.covered : Self.lastHeight, offset = max(0, sight.offset)
        // Con la página a la vista son siempre los mismos, estén como estén las filas; antes, ni uno de más.
        let top = Int(offset / height), visible = isTracking ? Int((shown / height).rounded(.up)) + 1 : Int(((offset + shown) / height).rounded(.up)) - top
        let spare = isTracking ? Self.spare : 0, needed = min(total, visible + 2 * spare), first = max(0, min(top - spare, total - needed)), window = first..<(first + needed)
        // Los que ya están en su sitio no se tocan; los que se han quedado fuera se llevan los que faltan.
        let present = Set(slots.map(\.block))
        var missing = window.filter { !present.contains($0) }[...]
        let free = slots.filter { !window.contains($0.block) }
        for slot in free { if let block = missing.popFirst() { slot.block = block } }
        if !missing.isEmpty { slots += missing.map(SongSlot.init) } else if slots.count > needed { slots.removeAll { !window.contains($0.block) } }
    }

    private static let spare = 2

    func look(_ new: Sight, hasMoved: Bool) {
        sight = new
        if new.height > 0 { Self.lastHeight = new.height + new.covered }
        fill()
        guard hasMoved else { return }
        MotionSettings.shared.scrolled()
        leave()
        rest()
    }

    // MARK: Ratón

    /// - Parameter phase: con el punto en la ventana.
    func hover(_ phase: HoverPhase) {
        guard case .active(let point) = phase else {
            pointer = nil
            return leave()
        }
        pointer = point
        if MotionSettings.shared.hasScrolled(within: HoverGate.pause) { rest() } else { aim(at: row(at: point)) }
    }

    func press(_ event: NSEvent) {
        guard let content = event.window?.contentView, event.window === anchor?.window else { return }
        let point = content.convert(event.locationInWindow, from: nil)
        content.layoutSubtreeIfNeeded()
        guard isMine(event.locationInWindow, in: content) else { return }
        guard let row = row(at: CGPoint(x: point.x, y: content.isFlipped ? point.y : content.bounds.height - point.y)) else { return }
        aim(at: row)
        content.layoutSubtreeIfNeeded()
    }

    /// The click will reach the table: a panel beside it, the capsule and Now Playing are in the same window, some of them over it.
    /// Asked to the system, which knows what is on top, and not worked out from where each thing is.
    private func isMine(_ point: CGPoint, in content: NSView) -> Bool {
        guard let table = anchor?.enclosingScrollView?.documentView else { return false }
        return content.hitTest(content.superview?.convert(point, from: nil) ?? point)?.isDescendant(of: table) == true
    }

    /// La que hay en un punto de la ventana.
    func row(at point: CGPoint) -> Int? {
        let y = point.y - origin.y
        // Debajo de la cabecera no hay nada que pulsar.
        guard y >= max(0, sight.offset), y < CGFloat(count) * rowHeight, point.x >= origin.x else { return nil }
        return Int(y / rowHeight)
    }

    /// Lo que queda debajo del ratón cuando la tabla se para.
    private func rest() {
        guard resting == nil, pointer != nil else { return }
        resting = Task { [weak self] in
            await MotionSettings.shared.settled(for: HoverGate.pause)
            guard let self, !Task.isCancelled else { return }
            resting = nil
            if let pointer { aim(at: row(at: pointer)) }
        }
    }

    private func aim(at row: Int?) {
        guard row != pointed else { return }
        forget()
        pointed = row
        guard let row, let page, let track = page.shown?.tracks[safe: row], track.isPlayable else { return }
        // Con el ratón encima se deja lista: si se pulsa, suena casi al instante.
        prepared = track
        root?.source.prepare(track, in: page.route)
    }

    private func leave() {
        resting?.cancel()
        resting = nil
        forget()
        if pointed != nil { pointed = nil }
    }

    private func forget() {
        if let prepared { root?.source.cancelPreparation(of: prepared) }
        prepared = nil
    }

    // MARK: Desplazarse

    /// Adónde hay que ir para ver esa fila. `nil`: ya se ve.
    func offset(toSee row: Int, centered: Bool) -> CGFloat? {
        let top = CGFloat(row) * rowHeight, last = max(0, CGFloat(count) * rowHeight - sight.height)
        if centered { return min(last, max(0, top + rowHeight / 2 - sight.height / 2)) }
        if top < sight.offset { return top }
        return top + rowHeight > sight.offset + sight.height ? max(0, top + rowHeight - sight.height) : nil
    }
}

/// Un dibujo de los puestos, y el trozo que lleva ahora.
@MainActor
@Observable
final class SongSlot: Identifiable {
    fileprivate(set) var block: Int
    init(block: Int) { self.block = block }
}

/// Los dibujos puestos. Aparte de la página, que no tiene que rehacerse cuando hay uno más.
private struct SongPool: View {
    let tracks: [TrackRow]
    let columns: SongColumns
    let page: PageModel
    let root: RootModel
    let place: SongPlace

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(place.slots) { slot in
                SongBlock(slot: slot, tracks: tracks, columns: columns, page: page, root: root, place: place)
                    .modifier(SongSlotPlace(slot: slot, height: CGFloat(SongBlock.size) * columns.rowHeight))
            }
        }
    }
}

private struct SongSlotPlace: ViewModifier {
    let slot: SongSlot
    let height: CGFloat

    func body(content: Content) -> some View { content.offset(y: CGFloat(slot.block) * height) }
}

private struct TableAnchor: NSViewRepresentable {
    let place: SongPlace

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        place.anchor = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: Dibujo

/// Unas pocas filas seguidas, en un solo dibujo.
struct SongBlock: View {
    /// Cuántas: menos vistas que poner al desplazarse, y sin repintar de más al elegir una.
    static let size = 4

    let slot: SongSlot
    /// Todas.
    let tracks: [TrackRow]
    let columns: SongColumns
    let page: PageModel
    let root: RootModel
    let place: SongPlace
    /// VoiceOver can open the menu of each row. Only with it on: one per row is 4 % more work on entering Songs.
    var hasMenus = false

    @State private var voice = SongVoices.Ticket()

    static func count(_ rows: Int) -> Int { (rows + size - 1) / size }
    static func rows(_ block: Int, of count: Int) -> Range<Int> { min(count, block * size)..<min(count, (block + 1) * size) }

    var body: some View {
        let _ = BodyCount.add("SongBlock")
        // Al quitar canciones, un trozo puede quedarse sin ninguna antes de que se recoloquen.
        let rows = Self.rows(slot.block, of: self.tracks.count), first = rows.lowerBound, tracks = Array(self.tracks[rows])
        let source = root.source, selection = page.selection, plays = columns[.plays] == nil ? nil : page.songPlays
        let looks = tracks.enumerated().map { index, track in
            let row = first + index
            return SongLook(
                isOdd: !row.isMultiple(of: 2), isSelected: selection.contains(row), hasHands: place.pointed == row || selection.focused == row,
                isFavorite: source.favorites?.isFavorite(track: track.id) == true, plays: plays?.counts[track.id]
            )
        }
        SongDrawing(tracks: tracks, looks: looks, columns: columns).equatable()
            .accessibilityHidden(true)
            .overlay(alignment: .topLeading) {
                ForEach(tracks.indices, id: \.self) { index in
                    if let mark = root.player?.marks.mark(for: tracks[index].id), place.pointed != first + index || !tracks[index].isPlayable {
                        SongEqualizer(mark: mark, isSelected: looks[index].isSelected)
                            .frame(width: SongColumns.mark, height: columns.rowHeight)
                            .offset(x: SongColumns.gap / 2, y: CGFloat(index) * columns.rowHeight)
                    }
                }
            }
            .overlay {
                if voice.block == slot.block {
                    VStack(spacing: 0) {
                        ForEach(tracks.indices, id: \.self) { index in
                            SongVoice(track: tracks[index], row: first + index, plays: looks[index].plays, page: page, root: root, hasMenu: hasMenus).equatable()
                                .environment(\.isRowSelected, looks[index].isSelected)
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
            .frame(height: CGFloat(tracks.count) * columns.rowHeight)
            .onChange(of: slot.block, initial: true) { place.voices.add(voice, for: slot.block) }
            .onDisappear { place.voices.remove(voice) }
            .onChange(of: tracks.map(\.id), initial: true) {
                for (index, track) in tracks.enumerated() { source.loadFavorite(of: track, at: first + index, in: page.route) }
            }
    }
}

/// Lo que cambia en una fila sin que cambie la canción.
struct SongLook: Equatable {
    var isOdd = false
    var isSelected = false
    /// Lleva encima los botones de verdad: aquí no se dibujan.
    var hasHands = false
    var isFavorite = false
    var plays: Int?
}

private struct SongDrawing: View, Equatable {
    let tracks: [TrackRow]
    let looks: [SongLook]
    let columns: SongColumns

    @Environment(\.isSelectionEmphasized) private var isEmphasized
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var texts = SongTexts()

    nonisolated static func == (a: SongDrawing, b: SongDrawing) -> Bool { a.looks == b.looks && a.columns == b.columns && a.tracks == b.tracks }

    var body: some View {
        let _ = BodyCount.add("SongDrawing")
        // Al cambiar el aspecto o quién tiene el teclado hay que volver a pintar.
        let _ = (isEmphasized, scheme, contrast)
        let font = Font.body.scaled(by: columns.scale), height = columns.rowHeight
        Canvas { context, size in
            texts.begin(scale: columns.scale, in: context)
            defer { texts.end() }
            let plain = Color.primary.resolve(in: context.environment), white = SelectionInk.text.resolve(in: context.environment)
            let more = context.resolve(Image(systemName: "ellipsis")), line = texts.text("X", font: font, color: plain, in: context).measure(in: size).height
            for (index, track) in tracks.enumerated() {
                let look = looks[index], top = CGFloat(index) * height, middle = top + height / 2
                let isWhite = look.isSelected && isEmphasized
                let stripe = Path(CGRect(x: 0, y: top, width: size.width, height: height))
                if look.isSelected || look.isOdd { context.fill(stripe, with: .style(look.isSelected ? SelectionInk.fill : .stripe)) }
                let ink = isWhite ? AnyShapeStyle(SelectionInk.main) : AnyShapeStyle(.primary), color = isWhite ? white : plain
                var row = context
                // Lo que no se puede reproducir va apagado, como en las demás listas.
                if !track.isPlayable { row.opacity = 0.4 }
                @MainActor func draw(_ string: String, _ column: SongColumns.Column, less: CGFloat = 0) {
                    let isTrailing = SongColumns.isTrailing(column.field)
                    let text = texts.text(string, font: font, hasFixedDigits: isTrailing, color: color, in: row)
                    var row = row
                    row.opacity *= Double(color.opacity)
                    if isTrailing { return row.draw(text, at: CGPoint(x: column.text.upperBound, y: middle), anchor: .trailing) }
                    row.draw(text, in: CGRect(x: column.text.lowerBound, y: (middle - line / 2).rounded(), width: column.text.upperBound - column.text.lowerBound - less, height: line))
                }
                for column in columns.columns {
                    switch column.field {
                    case .title:
                        draw(track.title, column, less: SongColumns.more * columns.scale - SongColumns.gap + (track.isExplicit ? SongColumns.badge * columns.scale : 0))
                        let right = column.x + column.width - SongColumns.more * columns.scale
                        if track.isExplicit {
                            row.draw(Text(Image(systemName: "e.square.fill")).font(.system(size: 9 * columns.scale)).foregroundStyle(isWhite ? ink : AnyShapeStyle(.secondary)), at: CGPoint(x: right - 5 * columns.scale, y: middle))
                        }
                        if !look.hasHands {
                            var image = more
                            image.shading = isWhite ? .style(SelectionInk.main) : .color(.accentColor)
                            row.draw(image, at: CGPoint(x: right + SongColumns.more * columns.scale / 2, y: middle))
                        }
                    case .time: if let time = track.durationMs { draw(DurationText.format(milliseconds: time), column) }
                    case .artist: draw(track.artist, column)
                    case .album: draw(track.album ?? "", column)
                    case .genre: draw(track.genre ?? "", column)
                    case .plays: if let plays = look.plays { draw(plays.formatted(.number.locale(L10n.locale)), column) }
                    case .favorite:
                        if look.isFavorite, !look.hasHands {
                            row.draw(Text(Image(systemName: "star.fill")).font(.callout.scaled(by: columns.scale)).foregroundStyle(isWhite ? ink : AnyShapeStyle(PageMark.favorite)), at: CGPoint(x: column.x + column.width / 2, y: middle))
                        }
                    }
                }
            }
        }
    }
}

/// The texts of a block, already laid out. Laying them out is most of what drawing it costs, and choosing a row only changes
/// their color. Only those of the last drawing are kept.
///
/// The system draws light text a little bolder, and decides it when laying it out: each text is laid out once per opaque color,
/// and the opacity is for whoever draws it. In dark mode, chosen or not, it is the same white.
@MainActor
private final class SongTexts {
    private struct Key: Hashable {
        let string: String
        let hasFixedDigits: Bool
    }
    /// What a text is laid out with, besides its font.
    private struct Setting: Equatable {
        let scale: CGFloat, pixels: CGFloat
        let weight: LegibilityWeight?
        let locale: Locale
        let scheme: ColorScheme, contrast: ColorSchemeContrast
    }

    private var setting: Setting?
    private var old: [Key: [Color.Resolved: GraphicsContext.ResolvedText]] = [:], new: [Key: [Color.Resolved: GraphicsContext.ResolvedText]] = [:]

    func begin(scale: CGFloat, in context: GraphicsContext) {
        let environment = context.environment
        let setting = Setting(
            scale: scale, pixels: environment.displayScale, weight: environment.legibilityWeight, locale: environment.locale,
            scheme: environment.colorScheme, contrast: environment.colorSchemeContrast
        )
        old = setting == self.setting ? new : [:]
        new = [:]
        self.setting = setting
    }

    func end() { old = [:] }

    /// - Parameter color: its opacity is not in the text.
    func text(_ string: String, font: Font, hasFixedDigits: Bool = false, color: Color.Resolved, in context: GraphicsContext) -> GraphicsContext.ResolvedText {
        let key = Key(string: string, hasFixedDigits: hasFixedDigits)
        var opaque = color
        opaque.opacity = 1
        var known = new[key] ?? old[key] ?? [:]
        defer { new[key] = known }
        if let text = known[opaque] { return text }
        BodyCount.add("SongText")
        let text = context.resolve(Text(verbatim: string).font(hasFixedDigits ? font.monospacedDigit() : font).foregroundStyle(Color(opaque)))
        known[opaque] = text
        return text
    }
}

/// Las barritas de la que suena. Se ven también sobre lo elegido.
private struct SongEqualizer: View {
    let mark: TrackMark
    let isSelected: Bool
    @Environment(\.isSelectionEmphasized) private var isEmphasized

    var body: some View { EqualizerIcon(mark: mark, color: isSelected && isEmphasized ? .white : .accentColor).allowsHitTesting(false).accessibilityHidden(true) }
}

// MARK: Lo que se pulsa

/// Una sola pieza del tamaño de la tabla recibe los clics, el menú y el arrastre, para la fila que tenga el ratón encima.
///
/// Está siempre: un clic no tiene que esperar a que se ponga nada. Encima van los botones de esa fila y de la última tocada.
private struct SongHandsLayer: View {
    let tracks: [TrackRow]
    let columns: SongColumns
    let page: PageModel
    let place: SongPlace

    @Environment(RootModel.self) private var root

    var body: some View {
        let pointed = place.pointed.flatMap { tracks[safe: $0] == nil ? nil : $0 }
        Color.clear
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { click(at: $0.location.y) })
            .contextMenu { if let pointed { TrackMenu(track: tracks[pointed], index: pointed, page: page, root: root) } }
            .modifier(DragSource(root: root) { pointed.map { root.dragged(tracks[$0], at: $0, in: page) } ?? .tracks([], route: page.route) })
            .accessibilityHidden(true)
            // Encima y no dentro: pulsarlos no elige la fila ni cuenta para el doble clic.
            .overlay(alignment: .topLeading) { SongButtons(tracks: tracks, columns: columns, page: page, pointed: pointed) }
            .onGeometryChange(for: CGPoint.self) { [place] in
                place.origin = $0.frame(in: .global).origin
                return .zero
            } action: { _ in }
    }

    /// La fila sale del punto y no de la señalada: entre apretar y soltar, el ratón puede dejar de contar como encima.
    private func click(at y: CGFloat) {
        let row = Int(y / columns.rowHeight)
        guard let track = tracks[safe: row] else { return }
        let kind = DoubleTapDetector.clickKind(), target = TrackTap(page: ObjectIdentifier(page), index: row, id: track.id)
        if DoubleTapDetector.shared.click(kind, on: target, at: DoubleTapDetector.clickTime, within: DoubleTapDetector.systemInterval) { root.play(track, in: page.route) } else { page.click(row, kind) }
    }

}

/// Los botones puestos. Aparte de lo de debajo, que no tiene que rehacer su menú cada vez que se elige.
private struct SongButtons: View {
    let tracks: [TrackRow]
    let columns: SongColumns
    let page: PageModel
    let pointed: Int?

    var body: some View {
        let focused = page.selection.focused
        ZStack(alignment: .topLeading) {
            if let focused, focused != pointed { hands(focused, isPointed: false) }
            if let pointed { hands(pointed, isPointed: true) }
        }
    }

    @ViewBuilder private func hands(_ row: Int, isPointed: Bool) -> some View {
        if let track = tracks[safe: row] {
            SongHands(track: track, row: row, columns: columns, page: page, isPointed: isPointed)
                .environment(\.isRowSelected, page.selection.contains(row))
                .offset(y: CGFloat(row) * columns.rowHeight)
        }
    }
}

/// Los botones de una fila: reproducir, «…» y la estrella.
private struct SongHands: View {
    let track: TrackRow
    let row: Int
    let columns: SongColumns
    let page: PageModel
    let isPointed: Bool

    @Environment(RootModel.self) private var root

    var body: some View {
        let _ = BodyCount.add("SongHands")
        let source = root.source, canEdit = source.canEditLibrary && !track.isVideo
        let isFavorite = source.favorites?.isFavorite(track: track.id) == true
        ZStack(alignment: .topLeading) {
            if isPointed, track.isPlayable {
                TrackPlayButton(track: track, route: page.route, mark: root.player?.marks.mark(for: track.id))
                    .foregroundStyle(RowInk.main)
                    .at(x: SongColumns.gap / 2, width: SongColumns.mark, height: columns.rowHeight)
            }
            if let title = columns[.title] {
                TrackMoreButton(track: track, index: row, page: page)
                    .foregroundStyle(SongTint())
                    .at(x: title.x + title.width - SongColumns.more * columns.scale, width: SongColumns.more * columns.scale, height: columns.rowHeight)
            }
            if let star = columns[.favorite], isFavorite || canEdit {
                FavoriteStar(isFavorite: isFavorite, canEdit: canEdit) { source.editLibrary(.setFavorite($0), on: .track(track, route: page.route)) }
                    .prestoFont(.callout)
                    .modifier(RowStarColor(isFavorite: isFavorite))
                    .at(x: star.x, width: star.width, height: columns.rowHeight)
            }
        }
        .opacity(track.isPlayable ? 1 : 0.4)
    }
}

/// El de «…»: el de énfasis, como en Música, menos sobre una fila elegida.
private struct SongTint: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle { environment.isRowSelected && environment.isSelectionEmphasized ? AnyShapeStyle(SelectionInk.main) : AnyShapeStyle(.tint) }
}

private extension View {
    func at(x: CGFloat, width: CGFloat, height: CGFloat) -> some View { frame(width: width, height: height).offset(x: x) }
}

// MARK: VoiceOver

/// Cuándo se ponen los elementos de accesibilidad de cada trozo: cuando la tabla se calma, de uno en uno. Con VoiceOver o
/// Control por botón, desde el principio.
@MainActor
final class SongVoices {
    @MainActor
    @Observable
    final class Ticket {
        /// El trozo que los tiene puestos.
        fileprivate(set) var block: Int?
    }

    private var waiting: [(ticket: Ticket, block: Int)] = []
    private var lastEntry = ContinuousClock.now
    private var task: Task<Void, Never>?

    func add(_ ticket: Ticket, for block: Int) {
        remove(ticket)
        guard ticket.block != block else { return }
        if CardHands.shared.areNeeded {
            ticket.block = block
            return
        }
        waiting.append((ticket, block))
        lastEntry = .now
        guard task == nil else { return }
        task = Task { [weak self] in
            while let self, self.advance() { try? await Task.sleep(for: GridPace.step) }
        }
    }

    func remove(_ ticket: Ticket) { waiting.removeAll { $0.ticket === ticket } }

    /// - Returns: si queda alguno.
    private func advance() -> Bool {
        guard !waiting.isEmpty else {
            task = nil
            return false
        }
        if ContinuousClock.now - lastEntry >= GridPace.calm {
            let next = waiting.removeFirst()
            next.ticket.block = next.block
        }
        return true
    }
}

/// Lo que lee VoiceOver de una fila. Se compara a mano para que elegir muchas no rehaga sus acciones: si está elegida le llega aparte.
private struct SongVoice: View, Equatable {
    let track: TrackRow
    let row: Int
    let plays: Int?
    let page: PageModel
    let root: RootModel
    let hasMenu: Bool

    nonisolated static func == (a: SongVoice, b: SongVoice) -> Bool { a.row == b.row && a.plays == b.plays && a.page === b.page && a.track == b.track }

    var body: some View {
        let _ = BodyCount.add("SongVoice")
        let element = Color.clear
            .modifier(TrackAccessibility(track: track, route: page.route) { page.click(row, .toggle) })
            .modifier(SongDetails(track: track, plays: plays))
        // The menu the mouse opens is on the layer above, which VoiceOver does not see. Put before the element is made, this one
        // would not be the element's.
        if hasMenu {
            element.contextMenu { TrackMenu(track: track, index: row, page: page, root: root) }
        } else {
            element
        }
    }
}

/// Las columnas que una fila de las de las demás listas no tiene: VoiceOver las guarda en «Más contenido».
private struct SongDetails: ViewModifier {
    let track: TrackRow
    let plays: Int?

    func body(content: Content) -> some View {
        content
            .accessibilityCustomContent(Text(verbatim: L10n.columnGenre.text), track.genre.map(Text.init(verbatim:)) ?? Text(verbatim: ""))
            .accessibilityCustomContent(Text(verbatim: L10n.columnPlays.text), plays.map { Text($0, format: .number.locale(L10n.locale)) } ?? Text(verbatim: ""))
    }
}

// MARK: Cabecera

/// Los títulos de las columnas, siempre a la vista. Pulsar uno ordena por él; otra vez, al revés.
struct SongHeader: View {
    let columns: SongColumns
    /// La página que se ordena. Sin ella (el esqueleto), solo son los títulos.
    var page: PageModel?
    var resize: (_ widths: [ListSort.Field: CGFloat], _ isDone: Bool) -> Void = { _, _ in }

    /// Cómo estaban al empezar a arrastrar: cada paso se cuenta desde ahí.
    @State private var before: SongColumns?
    /// Al entrar en la página salen solo los títulos; los botones y lo de arrastrar se ponen en cuanto se ve. Son 7 ms menos.
    @State private var isLive = false

    var body: some View {
        let height = SongColumns.headerHeight(columns.scale)
        ZStack(alignment: .topLeading) {
            ForEach(columns.columns, id: \.field) { column in
                title(column)
                    .frame(width: column.width, height: height)
                    .offset(x: column.x)
            }
            ForEach(columns.columns, id: \.field) { column in divider.frame(height: height).offset(x: column.x) }
            if let last = columns.columns.last { divider.frame(height: height).offset(x: last.x + last.width) }
            if isLive { ForEach(columns.columns, id: \.field) { column in handle(column).frame(width: Self.grip, height: height).offset(x: column.x + column.width - Self.grip / 2) } }
        }
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .topLeading)
        .overlay(alignment: .bottom) { Rectangle().fill(.separator).frame(height: 1) }
        // Tapa lo que pasa por debajo, también detrás de la barra de herramientas.
        .background(.background, ignoresSafeAreaEdges: [.top, .horizontal])
        .accessibilityHidden(page == nil)
        .onAppear { if page != nil { AfterCommit.run { isLive = true } } }
    }

    private var divider: some View { Rectangle().fill(.separator).frame(width: 1).padding(.vertical, 5).allowsHitTesting(false) }

    private static let grip: CGFloat = 9

    /// La raya de la derecha de una columna, que se arrastra para cambiarle el ancho. Con doble clic, todas como al principio.
    private func handle(_ column: SongColumns.Column) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        if before == nil { before = columns }
                        if let before { resize(before.resized(column.field, by: drag.translation.width), false) }
                    }
                    .onEnded { drag in
                        if let before { resize(before.resized(column.field, by: drag.translation.width), true) }
                        before = nil
                    }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { resize([:], true) })
            .accessibilityHidden(true)
    }

    @ViewBuilder private func title(_ column: SongColumns.Column) -> some View {
        let sort = page?.shownSort.flatMap { $0.field == column.field ? $0 : nil }
        if let page, isLive {
            Button { page.press(column.field) } label: { label(column, sort) }
                .buttonStyle(.plain)
                .help(column.field == .favorite ? column.field.title.text : "")
                .accessibilityLabel("\(L10n.sortBy.text) \(column.field.title.text)")
                .accessibilityInputLabels([Text(verbatim: column.field.title.text)])
                .accessibilityValue(sort?.direction.text ?? "")
                // El ancho, sin el ratón.
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: resize(columns.resized(column.field, by: 20 * columns.scale), true)
                    case .decrement: resize(columns.resized(column.field, by: -20 * columns.scale), true)
                    default: break
                    }
                }
        } else {
            label(column, sort)
        }
    }

    private func label(_ column: SongColumns.Column, _ sort: ListSort?) -> some View {
        HStack(spacing: 3) {
            if column.field == .favorite { Image(systemName: sort == nil ? "star" : "star.fill") } else { Text(verbatim: column.field.title.text).fontWeight(sort == nil ? .regular : .semibold) }
            if let sort {
                if SongColumns.isText(column.field) { Spacer(minLength: 0) }
                if column.field != .favorite { Image(systemName: sort.isReversed ? "chevron.down" : "chevron.up").imageScale(.small).fontWeight(.semibold) }
            }
        }
        .prestoFont(.subheadline)
        .lineLimit(1)
        .padding(.horizontal, column.field == .favorite ? 0 : SongColumns.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: column.field == .favorite ? .center : SongColumns.isTrailing(column.field) ? .trailing : .leading)
        .contentShape(Rectangle())
    }
}
