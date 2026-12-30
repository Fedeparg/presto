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

    static let height: CGFloat = 46

    /// Álbum: número y título, y el artista solo si no es el del álbum.
    /// Playlist: carátula, artista y álbum.
    static func detail(_ header: DetailHeader, tracks: [TrackRow], isWide: Bool) -> TrackRowStyle {
        let hasArtwork = tracks.contains { $0.artwork != nil }
        return TrackRowStyle(
            leading: hasArtwork ? .artwork : .number,
            artistBelow: !(hasArtwork && isWide),
            impliedArtist: header.subtitle,
            artistColumn: hasArtwork && isWide,
            albumColumn: hasArtwork && isWide,
            margin: PageLayout.detailMargin
        )
    }

    static func songs(_ tracks: [TrackRow], isWide: Bool) -> TrackRowStyle {
        TrackRowStyle(
            leading: tracks.contains { $0.artwork != nil } ? .artwork : .nothing,
            artistBelow: !isWide, artistColumn: isWide, albumColumn: isWide,
            margin: PageLayout.margin - 10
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
    @State private var isHovering = false

    var body: some View {
        // Se lee del modelo para que un cambio de selección solo repinte las filas visibles.
        let isSelected = page.selectedTrack == index
        HStack(spacing: 12) {
            leading(isSelected)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(verbatim: track.title)
                    if track.isExplicit { ExplicitBadge() }
                }
                if style.artistBelow, track.artist != style.impliedArtist {
                    Text(verbatim: track.artist).font(.system(size: 11)).foregroundStyle(secondary(isSelected))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if style.artistColumn { column(track.artist, isSelected) }
            if style.albumColumn { column(track.album ?? "", isSelected) }
            Text(verbatim: track.durationMs.map(DurationText.format(milliseconds:)) ?? "")
                .monospacedDigit()
                .foregroundStyle(secondary(isSelected))
                .frame(width: TrackColumns.time, alignment: .trailing)
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .opacity(track.isPlayable ? 1 : 0.4)
        .padding(.horizontal, TrackColumns.inset)
        .frame(height: TrackRowStyle.height)
        .background {
            if isSelected { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor) }
        }
        .overlay(alignment: .bottom) {
            if !isSelected && !isLast {
                Rectangle().fill(.separator).frame(height: 0.5)
                    .padding(.leading, TrackColumns.inset + (style.leading == .nothing ? 0 : TrackColumns.leading(style.leading) + 12))
                    .padding(.trailing, TrackColumns.inset)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        // Los dos gestos a la vez: con el doble clic en exclusiva, seleccionar esperaría a descartarlo.
        .gesture(TapGesture(count: 2).onEnded { root.play(track, in: page.route) })
        .simultaneousGesture(TapGesture().onEnded { page.selectedTrack = index })
        .padding(.horizontal, style.margin)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { root.play(track, in: page.route) }
    }

    private func secondary(_ isSelected: Bool) -> AnyShapeStyle {
        isSelected ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary)
    }

    private func column(_ text: String, _ isSelected: Bool) -> some View {
        Text(verbatim: text).foregroundStyle(secondary(isSelected)).frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func leading(_ isSelected: Bool) -> some View {
        switch style.leading {
        case .nothing:
            EmptyView()
        case .number:
            Group {
                if isHovering && track.isPlayable {
                    playButton
                } else {
                    Text(verbatim: "\(track.number ?? index + 1)").monospacedDigit().foregroundStyle(secondary(isSelected))
                }
            }
            .frame(width: TrackColumns.number)
        case .artwork:
            ArtworkView(track.artwork, side: TrackColumns.artwork, cornerRadius: 4)
                .overlay {
                    if isHovering && track.isPlayable {
                        ZStack {
                            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(.black.opacity(0.45))
                            playButton.foregroundStyle(.white)
                        }
                    }
                }
        }
    }

    private var playButton: some View {
        Button { root.play(track, in: page.route) } label: {
            Image(systemName: "play.fill").font(.system(size: 12)).frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.play.text)
    }
}

/// Anchos compartidos por las filas y la cabecera de columnas.
enum TrackColumns {
    static let inset: CGFloat = 10
    static let number: CGFloat = 24
    static let artwork: CGFloat = 34
    static let time: CGFloat = 52

    static func leading(_ leading: TrackRowStyle.Leading) -> CGFloat {
        switch leading {
        case .number: number
        case .artwork: artwork
        case .nothing: 0
        }
    }
}

struct TrackColumnHeader: View {
    let style: TrackRowStyle

    var body: some View {
        HStack(spacing: 12) {
            if style.leading != .nothing { Color.clear.frame(width: TrackColumns.leading(style.leading), height: 1) }
            title(.columnTitle)
            if style.artistColumn { title(.columnArtist) }
            if style.albumColumn { title(.columnAlbum) }
            Text(verbatim: L10n.columnTime.text).frame(width: TrackColumns.time, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, TrackColumns.inset)
        .frame(height: 24)
        .overlay(alignment: .bottom) { Rectangle().fill(.separator).frame(height: 0.5) }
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
            .focusEffectDisabled()
            .onKeyPress(.downArrow) { move(1) }
            .onKeyPress(.upArrow) { move(-1) }
            .onKeyPress(.return) {
                let tracks = page.state.content?.tracks ?? []
                guard let index = page.selectedTrack, tracks.indices.contains(index) else { return .ignored }
                root.play(tracks[index], in: page.route)
                return .handled
            }
            .onChange(of: page.selectedTrack) { _, new in if new != nil { isFocused = true } }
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
