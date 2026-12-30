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
    static func detail(_ header: DetailHeader, tracks: [TrackRow], isWide: Bool, textScale: CGFloat) -> TrackRowStyle {
        let hasArtwork = tracks.contains { $0.artwork != nil }
        return TrackRowStyle(
            leading: hasArtwork ? .artwork : .number,
            artistBelow: !(hasArtwork && isWide),
            impliedArtist: header.subtitle,
            artistColumn: hasArtwork && isWide,
            albumColumn: hasArtwork && isWide,
            margin: detailMargin,
            textScale: textScale
        )
    }

    static func songs(_ tracks: [TrackRow], isWide: Bool, textScale: CGFloat) -> TrackRowStyle {
        TrackRowStyle(
            leading: tracks.contains { $0.artwork != nil } ? .artwork : .nothing,
            artistBelow: !isWide, artistColumn: isWide, albumColumn: isWide,
            margin: PageLayout.margin - TrackColumns.inset, textScale: textScale
        )
    }
}

/// Fila de una canción. Clic selecciona, doble clic reproduce.
struct TrackRowView: View {
    let track: TrackRow
    let index: Int
    let style: TrackRowStyle
    let page: PageModel
    let isLast: Bool

    @Environment(RootModel.self) private var root
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovering = false

    var body: some View {
        let _ = BodyCount.add("TrackRowView")
        // Se lee del modelo para que un cambio de selección solo repinte las filas visibles.
        let isSelected = page.selectedTrack == index
        HStack(spacing: 12) {
            if style.leading != .nothing {
                TrackLeadingCell(track: track, index: index, leading: style.leading, width: style.leadingWidth, route: page.route, isSelected: isSelected, isHovering: isHovering || UIAutomation.simulatesHover)
            }
            Group {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(verbatim: track.title)
                        if track.isExplicit { ExplicitBadge() }
                    }
                    if style.artistBelow, track.artist != style.impliedArtist {
                        Text(verbatim: track.artist).font(.subheadline).foregroundStyle(secondary(isSelected))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if style.artistColumn { column(track.artist, isSelected) }
                if style.albumColumn { column(track.album ?? "", isSelected) }
                Text(verbatim: track.durationMs.map(DurationText.format(milliseconds:)) ?? "")
                    .monospacedDigit()
                    .foregroundStyle(secondary(isSelected))
                    .frame(width: style.timeWidth, alignment: .trailing)
            }
            .allowsHitTesting(false)
        }
        .font(.body)
        .lineLimit(1)
        .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .opacity(track.isPlayable ? 1 : 0.4)
        .padding(.horizontal, TrackColumns.inset)
        .frame(height: style.height)
        .background {
            if isSelected { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor) }
        }
        .overlay(alignment: .bottom) {
            if !isSelected && !isLast {
                Rectangle().fill(.separator).frame(height: 0.5)
                    .padding(.leading, TrackColumns.inset + (style.leading == .nothing ? 0 : style.leadingWidth + 12))
                    .padding(.trailing, TrackColumns.inset)
            }
        }
        .overlay(alignment: .leading) {
            TrackFavoriteStar(track: track, index: index, route: page.route, isSelected: isSelected, isHovering: isHovering || UIAutomation.simulatesHover)
                .padding(.leading, 3)
        }
        .contentShape(Rectangle())
        .onTap(TrackTap(page: ObjectIdentifier(page), index: index, id: track.id)) { page.selectedTrack = index } doubleTap: { root.play(track, in: page.route) }
        .onHover { inside in
            isHovering = inside
            guard track.isPlayable else { return }
            // Con el ratón encima se deja lista: si se pulsa, suena casi al instante.
            if inside { root.source.prepare(track, in: page.route) } else { root.source.cancelPreparation(of: track) }
        }
        .contextMenu { TrackMenu(track: track, route: page.route, root: root) }
        .padding(.horizontal, style.margin)
        .modifier(TrackAccessibility(track: track, route: page.route, isSelected: isSelected))
    }

    /// Dónde se pulsa. Con la canción: si la lista cambia entre los dos clics, el segundo es en otra.
    private struct TrackTap: Hashable {
        let page: ObjectIdentifier
        let index: Int
        let id: TrackRow.ID
    }

    private func secondary(_ isSelected: Bool) -> AnyShapeStyle {
        isSelected ? AnyShapeStyle(.white.opacity(contrast == .increased ? 1 : 0.85)) : AnyShapeStyle(.secondary)
    }

    private func column(_ text: String, _ isSelected: Bool) -> some View {
        Text(verbatim: text).foregroundStyle(secondary(isSelected)).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Número o carátula de la fila; en la canción que suena, las barritas, y con el ratón
/// encima, el botón de reproducir o pausar.
///
/// Es una vista aparte porque es la única parte de la fila que depende del reproductor.
private struct TrackLeadingCell: View {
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
                    EqualizerIcon(mark: mark, color: isSelected ? .white : .controlAccentColor).transition(.opacity)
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
            ArtworkView(track.artwork, side: TrackColumns.artwork, cornerRadius: 4)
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
                .font(.callout)
                .symbolReplaceTransition()
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.snappy, value: isPlaying)
    }
}

private struct TrackMenu: View {
    let track: TrackRow
    let route: Route
    let root: RootModel

    var body: some View {
        Group {
            Button(L10n.play.text) { root.play(track, in: route) }
            Divider()
            Button(L10n.playNext.text) { root.source.playNext(track, in: route) }
            Button(L10n.playLast.text) { root.source.playLast(track, in: route) }
        }
        .disabled(!track.isPlayable)
        if root.source.canEditLibrary {
            Divider()
            LibraryMenuItems(target: .track(track, route: route), root: root)
        }
    }
}

/// Anchos compartidos por las filas y la cabecera de columnas.
enum TrackColumns {
    /// A la izquierda deja el hueco de la estrella.
    static let inset: CGFloat = 20
    static let star: CGFloat = 16
    static let number: CGFloat = 24
    static let artwork: CGFloat = 34
    static let time: CGFloat = 52
}

struct TrackColumnHeader: View {
    let style: TrackRowStyle

    var body: some View {
        HStack(spacing: 12) {
            if style.leading != .nothing { Color.clear.frame(width: style.leadingWidth, height: 1) }
            title(.columnTitle)
            if style.artistColumn { title(.columnArtist) }
            if style.albumColumn { title(.columnAlbum) }
            Text(verbatim: L10n.columnTime.text).frame(width: style.timeWidth, alignment: .trailing)
        }
        .font(.subheadline.weight(.medium))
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

/// Teclado en una lista de canciones: flechas para moverse, Intro para reproducir.
struct TrackKeyboard: ViewModifier {
    let page: PageModel
    let scrollTo: (Int) -> Void

    @Environment(RootModel.self) private var root
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($isFocused)
            // Con una fila seleccionada, el foco se ve en ella; sin ninguna, en el marco del sistema.
            .focusEffectDisabled(page.selectedTrack != nil)
            .onKeyPress(.downArrow) { move(1) }
            .onKeyPress(.upArrow) { move(-1) }
            .onKeyPress(.return) {
                let tracks = page.state.content?.tracks ?? []
                guard let index = page.selectedTrack, tracks.indices.contains(index) else { return .ignored }
                root.play(tracks[index], in: page.route)
                return .handled
            }
            .onChange(of: page.selectedTrack) { _, new in
                ListFocus.follow(selection: new, isFocused: isFocused) { isFocused = true }
            }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        let count = page.state.content?.tracks.count ?? 0
        guard count > 0 else { return .ignored }
        let next = page.selectedTrack.map { min(max($0 + step, 0), count - 1) } ?? 0
        page.selectedTrack = next
        scrollTo(next)
        return .handled
    }
}
