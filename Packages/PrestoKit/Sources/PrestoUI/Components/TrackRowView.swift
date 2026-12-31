import AppKit
import SwiftUI

/// Cómo se pinta una lista de canciones.
struct TrackRowStyle: Hashable {
    enum Leading { case number, artwork, nothing }

    var leading: Leading
    /// Segunda línea con el artista.
    var artistBelow: Bool
    /// Artista que no hace falta repetir en cada fila: el del álbum.
    var impliedArtist: String?
    var artistColumn: Bool
    var albumColumn: Bool
    /// Separación entre el borde del contenido y la fila.
    var margin: CGFloat
    /// Cuánto crece el texto del sistema (`@ScaledMetric` con base 1). Lo lee la página una vez, no cada fila.
    var textScale: CGFloat = 1
    /// En la columna más estrecha, con un panel abierto, la duración se comería el título.
    var showsTime = true

    static func showsTime(width: CGFloat, textScale: CGFloat) -> Bool { width >= 360 * textScale }

    /// Todas las filas miden lo mismo: la lista perezosa puede calcular su alto sin montarlas.
    var height: CGFloat { max(46, (46 * textScale).rounded()) }
    var timeWidth: CGFloat { max(TrackColumns.time, (TrackColumns.time * textScale).rounded()) }
    var leadingWidth: CGFloat {
        switch leading {
        case .number: max(TrackColumns.number, (TrackColumns.number * textScale).rounded())
        case .artwork: TrackColumns.artwork
        case .nothing: 0
        }
    }

    /// El de un álbum: el número queda a 10 puntos del borde de la carátula.
    static let detailMargin = PageLayout.detailMargin + 10 - TrackColumns.inset

    /// Álbum: número y título, y el artista solo si no es el del álbum.
    /// Playlist: carátula, artista y álbum.
    static func detail(_ header: DetailHeader, tracks: [TrackRow], isWide: Bool, showsTime: Bool = true, textScale: CGFloat) -> TrackRowStyle {
        let hasArtwork = tracks.contains { $0.artwork != nil }
        return TrackRowStyle(
            leading: hasArtwork ? .artwork : .number,
            artistBelow: !(hasArtwork && isWide),
            impliedArtist: header.subtitle,
            artistColumn: hasArtwork && isWide,
            albumColumn: hasArtwork && isWide,
            margin: detailMargin,
            textScale: textScale,
            showsTime: showsTime
        )
    }

    static func songs(_ tracks: [TrackRow], isWide: Bool, showsTime: Bool = true, textScale: CGFloat) -> TrackRowStyle {
        TrackRowStyle(
            leading: tracks.contains { $0.artwork != nil } ? .artwork : .nothing,
            artistBelow: !isWide, artistColumn: isWide, albumColumn: isWide,
            margin: PageLayout.margin - TrackColumns.inset, textScale: textScale, showsTime: showsTime
        )
    }
}

/// Fila de una canción. Clic selecciona (con ⌘ añade o quita, con ⇧ extiende), doble clic reproduce.
///
/// Lo único que hace es mirar qué le toca a ella de lo elegido: así un clic no rehace todas las filas que
/// se ven, solo las que cambian.
struct TrackRowView: View {
    let track: TrackRow
    let index: Int
    let style: TrackRowStyle
    let page: PageModel
    let isLast: Bool

    var body: some View {
        // Se lee del modelo para que un cambio de selección solo llegue a las filas visibles.
        TrackRowContent(track: track, index: index, style: style, page: page, isLast: isLast, selection: RowSelection(page.selection, row: index))
    }
}

/// Lo que le toca a una fila de lo que hay elegido en su lista.
struct RowSelection: Equatable {
    /// Está elegida.
    let isSelected: Bool
    /// Es la última que se ha tocado.
    let isFocused: Bool
    /// También lo está la de encima, o la de debajo. Solo cuenta si lo está ella.
    let joinsAbove: Bool
    let joinsBelow: Bool

    init(_ selection: TrackSelection, row: Int) {
        isSelected = selection.contains(row)
        isFocused = selection.focused == row
        joinsAbove = isSelected && selection.contains(row - 1)
        joinsBelow = isSelected && selection.contains(row + 1)
    }
}

private struct TrackRowContent: View {
    let track: TrackRow
    let index: Int
    let style: TrackRowStyle
    let page: PageModel
    let isLast: Bool
    let selection: RowSelection

    @Environment(RootModel.self) private var root
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovering = false

    var body: some View {
        let _ = BodyCount.add("TrackRowView")
        let isSelected = selection.isSelected
        // La fila señalada: el ratón está encima o es la última que se ha tocado. Solo ella lleva los
        // botones (la estrella, los enlaces y «…»): con todas elegidas, hacerlos en cada una costaba más
        // que pintarlas.
        let isActive = selection.isFocused || isHovering || UIAutomation.simulatesHover
        HStack(spacing: 12) {
            if style.leading != .nothing {
                // Elegida solo cambia el color del número: con carátula no hay nada que rehacer.
                TrackLeadingCell(track: track, index: index, leading: style.leading, width: style.leadingWidth, route: page.route, isSelected: isSelected && style.leading == .number, isHovering: isHovering || UIAutomation.simulatesHover)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(verbatim: track.title)
                    if track.isExplicit { ExplicitBadge() }
                }
                .allowsHitTesting(false)
                if style.artistBelow, track.artist != style.impliedArtist {
                    TrackArtistName(track: track, route: page.route, isActive: isActive).prestoFont(.subheadline).foregroundStyle(secondary(isSelected))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if style.artistColumn { column(TrackArtistName(track: track, route: page.route, isActive: isActive), isSelected) }
            if style.albumColumn { column(TrackAlbumName(track: track, route: page.route, isActive: isActive), isSelected) }
            // El hueco de «…», que va encima: la duración no se mueve al aparecer.
            Color.clear.frame(width: TrackColumns.more, height: 1)
            if style.showsTime {
                Text(verbatim: track.durationMs.map(DurationText.format(milliseconds:)) ?? "")
                    .monospacedDigit()
                    .foregroundStyle(secondary(isSelected))
                    .frame(width: style.timeWidth, alignment: .trailing)
                    .allowsHitTesting(false)
            }
        }
        .prestoFont(.body)
        .lineLimit(1)
        .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .opacity(track.isPlayable ? 1 : 0.4)
        .padding(.horizontal, TrackColumns.inset)
        .frame(height: style.height)
        .background {
            if isSelected { SelectionBackground(joinsAbove: selection.joinsAbove, joinsBelow: selection.joinsBelow) }
        }
        .overlay(alignment: .bottom) {
            if !isSelected && !isLast {
                Rectangle().fill(.separator).frame(height: 0.5)
                    .padding(.leading, TrackColumns.inset + (style.leading == .nothing ? 0 : style.leadingWidth + 12))
                    .padding(.trailing, TrackColumns.inset)
            }
        }
        .overlay(alignment: .leading) {
            TrackFavoriteStar(track: track, index: index, route: page.route, isActive: isActive)
                .environment(\.isRowSelected, isSelected)
                .padding(.leading, 3)
        }
        .contentShape(Rectangle())
        .onTap(TrackTap(page: ObjectIdentifier(page), index: index, id: track.id)) { page.click(index, $0) } doubleTap: { root.play(track, in: page.route) }
        .contextMenu { TrackMenu(track: track, index: index, page: page, root: root) }
        .modifier(TrackAccessibility(track: track, route: page.route, isSelected: isSelected) { page.click(index, .toggle) })
        // Encima de la fila y no dentro: pulsarlo no la selecciona ni cuenta para el doble clic, y
        // Control por voz y el teclado lo encuentran aunque la fila sea un solo elemento.
        .overlay(alignment: .trailing) {
            if isActive {
                TrackMoreButton(track: track, index: index, page: page)
                    .foregroundStyle(secondary(isSelected))
                    .padding(.trailing, TrackColumns.inset + (style.showsTime ? style.timeWidth + 12 : 0))
            }
        }
        .onHover { inside in
            isHovering = inside
            guard track.isPlayable else { return }
            // Con el ratón encima se deja lista: si se pulsa, suena casi al instante.
            if inside { root.source.prepare(track, in: page.route) } else { root.source.cancelPreparation(of: track) }
        }
        .padding(.horizontal, style.margin)
    }

    private func secondary(_ isSelected: Bool) -> AnyShapeStyle {
        isSelected ? AnyShapeStyle(.white.opacity(contrast == .increased ? 1 : 0.85)) : AnyShapeStyle(.secondary)
    }

    private func column(_ text: some View, _ isSelected: Bool) -> some View {
        text.foregroundStyle(secondary(isSelected)).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Número o carátula de la fila; en la canción que suena, las barritas, y con el ratón
/// encima, el botón de reproducir o pausar.
///
/// Es una vista aparte porque es la única parte de la fila que depende del reproductor.
struct TrackLeadingCell: View {
    let track: TrackRow
    let index: Int
    let leading: TrackRowStyle.Leading
    let width: CGFloat
    let route: Route
    let isSelected: Bool
    let isHovering: Bool

    @Environment(RootModel.self) private var root

    var body: some View {
        let _ = BodyCount.add("TrackLeadingCell")
        let mark = root.player?.marks.mark(for: track.id)
        let showsButton = isHovering && track.isPlayable
        switch leading {
        case .nothing:
            EmptyView()
        case .number:
            ZStack {
                if showsButton {
                    playButton(mark).transition(.opacity)
                } else if let mark {
                    EqualizerIcon(mark: mark, color: isSelected ? .white : .accentColor).transition(.opacity)
                } else {
                    Text(verbatim: "\(track.number ?? index + 1)").monospacedDigit()
                        .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
                        .transition(.opacity)
                }
            }
            .frame(width: width)
            .animation(.snappy, value: showsButton)
            .animation(.snappy, value: mark != nil)
        case .artwork:
            ArtworkView(track.artwork, side: width, cornerRadius: 4)
                .allowsHitTesting(false)
                .overlay {
                    ZStack {
                        if showsButton || mark != nil {
                            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(.black.opacity(0.45)).transition(.opacity)
                        }
                        if showsButton {
                            playButton(mark).foregroundStyle(.white).transition(.opacity)
                        } else if let mark {
                            EqualizerIcon(mark: mark, color: .white).transition(.opacity)
                        }
                    }
                    .animation(.snappy, value: showsButton)
                    .animation(.snappy, value: mark != nil)
                }
        }
    }

    private func playButton(_ mark: TrackMark?) -> some View {
        let isPlaying = mark != nil && mark != .paused
        return Button { root.playOrPause(track, in: route) } label: {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .prestoFont(.callout)
                .symbolReplaceTransition()
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.snappy, value: isPlaying)
    }
}

/// Dónde se pulsa. Con la canción: si la lista cambia entre los dos clics, el segundo es en otra.
struct TrackTap: Hashable {
    let page: ObjectIdentifier
    let index: Int
    let id: TrackRow.ID
}

/// El fondo de una fila elegida. Las elegidas seguidas forman un solo bloque, como en las listas del
/// sistema: solo se redondean las esquinas de los extremos.
struct SelectionBackground: View {
    /// La fila de encima, o la de debajo, también está elegida.
    let joinsAbove: Bool
    let joinsBelow: Bool

    static let radius: CGFloat = 6

    var body: some View {
        UnevenRoundedRectangle(cornerRadii: Self.radii(joinsAbove: joinsAbove, joinsBelow: joinsBelow), style: .continuous).fill(Color.accentColor)
    }

    static func radii(joinsAbove: Bool, joinsBelow: Bool) -> RectangleCornerRadii {
        let top = joinsAbove ? 0 : radius, bottom = joinsBelow ? 0 : radius
        return RectangleCornerRadii(topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top)
    }
}

/// «…»: el menú contextual de una canción con un clic normal.
struct TrackMoreButton: View {
    let track: TrackRow
    let index: Int
    let page: PageModel

    @Environment(RootModel.self) private var root

    var body: some View {
        let _ = BodyCount.add("TrackMoreButton")
        Menu { TrackMenu(track: track, index: index, page: page, root: root) } label: {
            Label(L10n.more.text, systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .prestoFont(.body)
                .frame(width: TrackColumns.more, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.more.text)
        .accessibilityLabel(L10n.more.text)
    }
}

/// Órdenes de una canción: lo mismo con el clic derecho que con «…».
///
/// Si la fila es una de varias elegidas, las órdenes son para todas ellas; si no, para esa fila y
/// lo elegido se queda como está, que es lo que hace cualquier lista del Mac.
struct TrackMenu: View {
    let track: TrackRow
    let index: Int
    let page: PageModel
    let root: RootModel

    var body: some View {
        // Se mira al abrir el menú, no al pintar la fila.
        if let tracks = root.selectedTracks(around: index, in: page) {
            SelectionMenuItems(tracks: tracks, route: page.route, root: root)
        } else {
            LibraryMenuItems(target: .track(track, route: page.route), root: root)
        }
    }
}

/// Anchos compartidos por las filas y la cabecera de columnas.
enum TrackColumns {
    /// A la izquierda deja el hueco de la estrella.
    static let inset: CGFloat = 20
    static let star: CGFloat = 16
    /// La estrella crece con el texto hasta llenar su hueco, que es el margen de la fila y no crece.
    static func starScale(_ textScale: CGFloat) -> CGFloat { min(textScale, 1.5) }
    static let number: CGFloat = 24
    static let artwork: CGFloat = 34
    static let time: CGFloat = 52
    static let more: CGFloat = 24
}

struct TrackColumnHeader: View {
    let style: TrackRowStyle

    var body: some View {
        HStack(spacing: 12) {
            if style.leading != .nothing { Color.clear.frame(width: style.leadingWidth, height: 1) }
            title(.columnTitle)
            if style.artistColumn { title(.columnArtist) }
            if style.albumColumn { title(.columnAlbum) }
            Color.clear.frame(width: TrackColumns.more, height: 1)
            if style.showsTime { Text(verbatim: L10n.columnTime.text).frame(width: style.timeWidth, alignment: .trailing) }
        }
        .prestoFont(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, TrackColumns.inset)
        .frame(height: (24 * style.textScale).rounded())
        .overlay(alignment: .bottom) { Rectangle().fill(.separator).frame(height: 0.5).padding(.horizontal, TrackColumns.inset - 10) }
        .padding(.horizontal, style.margin)
        .accessibilityHidden(true)
    }

    private func title(_ key: L10n) -> some View {
        Text(verbatim: key.text).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Adónde lleva cada flecha.
enum TrackStep {
    /// La dirección de una tecla de flecha.
    static func direction(_ key: KeyEquivalent) -> MoveCommandDirection? {
        switch key {
        case .downArrow: .down
        case .upArrow: .up
        case .leftArrow: .left
        case .rightArrow: .right
        default: nil
        }
    }

    /// `nil` si no hay nada que elegir. En los bordes se queda donde está.
    ///
    /// - Parameter rows: canciones de cada columna; se llenan de arriba abajo. `nil`: una sola lista.
    static func next(from current: Int?, _ direction: MoveCommandDirection, count: Int, rows: Int?) -> Int? {
        guard count > 0 else { return nil }
        guard let current else { return 0 }
        let isFirst = rows.map { current % $0 == 0 } ?? false, isLast = rows.map { current % $0 == $0 - 1 } ?? false
        switch direction {
        case .down: return isLast ? current : min(current + 1, count - 1)
        case .up: return isFirst ? current : max(current - 1, 0)
        case .right:
            // La última columna puede ser más corta: se va a su última canción.
            guard let rows, current / rows < (count - 1) / rows else { return current }
            return min(current + rows, count - 1)
        case .left:
            guard let rows, current >= rows else { return current }
            return current - rows
        @unknown default: return current
        }
    }
}

/// Teclado en una lista de canciones: flechas para moverse (con ⇧ extienden lo elegido), ⌘A para
/// elegirlas todas e Intro para reproducir.
struct TrackKeyboard: ViewModifier {
    let page: PageModel
    /// Canciones de cada columna, si están en columnas: entonces también valen las flechas laterales.
    var rows: Int?
    let scrollTo: (Int) -> Void

    @Environment(RootModel.self) private var root
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($isFocused)
            // Con alguna fila seleccionada, el foco se ve en ella; sin ninguna, en el marco del sistema.
            .focusEffectDisabled(page.hasSelection)
            .onKeyPress(keys: [.downArrow, .upArrow, .leftArrow, .rightArrow]) { move($0) }
            .onKeyPress(.return) {
                // Con varias elegidas, la primera que se pueda reproducir; la cola sigue siendo la lista.
                guard let track = TrackKeys.played(page.selection, in: tracks) else { return .ignored }
                root.play(track, in: page.route)
                return .handled
            }
            // ⌘A llega por «Seleccionar todo» del menú Edición; si ese menú no lo atiende, por la tecla.
            .onCommand(#selector(NSResponder.selectAll(_:))) { page.selectAll(count: tracks.count) }
            .onKeyPress(keys: ["a"]) { press in
                guard TrackKeys.isSelectAll(press.modifiers) else { return .ignored }
                page.selectAll(count: tracks.count)
                return .handled
            }
            .background(SelectionFocus(page: page, isFocused: $isFocused))
    }

    private var tracks: [TrackRow] { page.state.content?.tracks ?? [] }

    private func move(_ press: KeyPress) -> KeyPress.Result {
        guard let step = TrackKeys.step(press.key, press.modifiers, from: page.selection, count: tracks.count, rows: rows) else { return .ignored }
        page.moveSelection(to: step.row, extending: step.extends)
        scrollTo(step.row)
        return .handled
    }
}

/// Lo que hace cada tecla en una lista de canciones. Aparte de la vista, para poder probarlo.
enum TrackKeys {
    /// Adónde lleva una flecha y si extiende lo elegido (⇧). `nil` si la tecla no es para la lista:
    /// no hay canciones, la flecha es lateral y la lista no va en columnas, o lleva ⌘, que es del menú
    /// Controles (canción siguiente, volumen).
    static func step(_ key: KeyEquivalent, _ modifiers: EventModifiers, from selection: TrackSelection, count: Int, rows: Int?) -> (row: Int, extends: Bool)? {
        guard !modifiers.contains(.command), let direction = TrackStep.direction(key) else { return nil }
        if rows == nil, direction == .left || direction == .right { return nil }
        // La lista puede haber encogido desde el último toque.
        guard let row = TrackStep.next(from: selection.cursor.map { min($0, count - 1) }, direction, count: count, rows: rows) else { return nil }
        return (row, modifiers.contains(.shift))
    }

    /// ⌘A, sin más teclas.
    static func isSelectAll(_ modifiers: EventModifiers) -> Bool {
        modifiers.intersection([.command, .shift, .option, .control]) == .command
    }

    /// La canción que reproduce Intro: de las elegidas, la primera que se pueda reproducir y, si no
    /// se puede ninguna, la primera. `nil` sin nada elegido.
    static func played(_ selection: TrackSelection, in tracks: [TrackRow]) -> TrackRow? {
        let chosen = selection.rows.lazy.filter(tracks.indices.contains).map { tracks[$0] }
        return chosen.first(where: \.isPlayable) ?? chosen.first
    }
}
