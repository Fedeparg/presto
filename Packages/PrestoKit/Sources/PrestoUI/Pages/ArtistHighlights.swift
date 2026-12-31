import SwiftUI

/// Medidas del primer bloque de un artista. Los anchos en los que cambia son los de la web de Apple:
/// el lanzamiento y las canciones comparten una misma rejilla de columnas iguales.
struct ArtistHighlightsLayout: Hashable {
    static let rows = 3
    static let releaseSide: CGFloat = 160
    static let songSide: CGFloat = 40
    /// Separación entre columnas. En las canciones es su margen izquierdo, donde va la estrella.
    static let gap = TrackColumns.inset

    /// Columnas a la vista, contando la del lanzamiento.
    let columns: Int
    let columnWidth: CGFloat
    /// No caben una al lado de otra: el lanzamiento va encima.
    let isStacked: Bool
    /// Tampoco cabe el texto del lanzamiento al lado de su carátula.
    let isReleaseStacked: Bool
    let rowHeight: CGFloat
    let titleHeight: CGFloat

    var step: CGFloat { columnWidth + Self.gap }
    var songsHeight: CGFloat { CGFloat(Self.rows) * rowHeight }
    var height: CGFloat { titleHeight + Self.titleGap + songsHeight }
    static let titleGap: CGFloat = 8

    /// - Parameter textScale: cuánto crece el texto del sistema (`@ScaledMetric` con base 1).
    init(width: CGFloat, textScale: CGFloat = 1) {
        // Lo que cabe se mide en letras, no en puntos: el mismo criterio que `PageLayout`.
        columns = switch width / max(1, textScale) {
        case ..<740: 1
        case ..<1000: 2
        case ..<1320: 3
        default: 4
        }
        isStacked = columns == 1
        columnWidth = ((max(194, width - 2 * PageLayout.margin) - CGFloat(columns - 1) * Self.gap) / CGFloat(columns)).rounded(.down)
        isReleaseStacked = columnWidth - Self.releaseSide - 16 < 130 * textScale
        rowHeight = max(54, (54 * textScale).rounded())
        titleHeight = max(20, (20 * textScale).rounded())
    }

    static func columns(for songs: Int) -> Int { (songs + rows - 1) / rows }
}

/// Lo primero bajo la foto de un artista: su último lanzamiento, o lo que Apple destaque, y sus
/// canciones más populares en columnas de tres.
///
/// Con el lanzamiento encima son dos elementos de la página y no uno: juntos pueden no caber en la ventana,
/// y al llevar las canciones a la vista quedarían medio tapadas por el reproductor.
struct ArtistHighlightsView: View {
    let highlights: ArtistHighlights
    let page: PageModel
    /// Lleva estas canciones a la vista en la página, en vertical. En horizontal lo hace la propia fila.
    let reveal: () -> Void

    /// Las canciones, para llevarlas a la vista en la página (⌘L y las flechas).
    static let songsID = "highlights.songs"
    /// Separación entre el lanzamiento y las canciones cuando van uno encima de otras.
    private static let stackedGap: CGFloat = 22

    @Environment(\.pageLayout) private var pageLayout
    @Environment(\.textScale) private var textScale

    var body: some View {
        let _ = BodyCount.add("ArtistHighlightsView")
        let layout = ArtistHighlightsLayout(width: pageLayout.width, textScale: textScale)
        if let release = highlights.release, layout.isStacked || highlights.songs.isEmpty {
            ArtistReleaseView(release: release, layout: layout)
                .frame(maxWidth: layout.isStacked ? .infinity : layout.columnWidth, alignment: .leading)
                .padding(.horizontal, PageLayout.margin)
                .padding(.bottom, highlights.songs.isEmpty ? 0 : Self.stackedGap - ArtistPage.spacing)
            if !highlights.songs.isEmpty { songs(layout, release: nil).id(Self.songsID) }
        } else {
            songs(layout, release: highlights.release).id(Self.songsID)
        }
    }

    private func songs(_ layout: ArtistHighlightsLayout, release: ArtistHighlights.Release?) -> some View {
        // El lanzamiento es la primera columna y se desplaza con las demás.
        let offset = release == nil ? 0 : 1
        let items = uniqueItems(highlights.songs)
        return HorizontalScroller(
            id: "highlights", page: page, step: layout.step, visible: layout.columns, height: layout.height,
            snaps: true, revealed: page.selection.revealed.map { $0 / ArtistHighlightsLayout.rows + offset }
        ) {
            HStack(alignment: .top, spacing: 0) {
                if let release { ArtistReleaseView(release: release, layout: layout).frame(width: layout.columnWidth, alignment: .leading) }
                VStack(alignment: .leading, spacing: ArtistHighlightsLayout.titleGap) {
                    SectionTitle(title: highlights.title, seeAll: highlights.seeAll)
                        .frame(height: layout.titleHeight)
                        // Mientras pasan las canciones, su título se queda a la izquierda.
                        .visualEffect { content, proxy in
                            content.offset(x: max(0, PageLayout.margin - proxy.frame(in: .scrollView(axis: .horizontal)).minX))
                        }
                        .padding(.leading, ArtistHighlightsLayout.gap)
                    LazyHGrid(rows: Array(repeating: GridItem(.fixed(layout.rowHeight), spacing: 0), count: ArtistHighlightsLayout.rows), spacing: 0) {
                        ForEach(items) { item in
                            TopSongCell(
                                track: item.value, detail: highlights.details.indices.contains(item.index) ? highlights.details[item.index] : "", index: item.index, page: page,
                                size: CGSize(width: layout.step, height: layout.rowHeight),
                                isLast: item.index % ArtistHighlightsLayout.rows == ArtistHighlightsLayout.rows - 1 || item.index == items.count - 1
                            )
                        }
                    }
                    .frame(height: layout.songsHeight, alignment: .top)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(highlights.title)
            }
            .padding(.leading, release == nil ? PageLayout.margin - ArtistHighlightsLayout.gap : PageLayout.margin)
            .padding(.trailing, PageLayout.margin)
        }
        .modifier(TrackKeyboard(page: page, rows: ArtistHighlightsLayout.rows) { _ in reveal() })
    }
}

/// El lanzamiento destacado: la carátula en grande y, a su lado, la fecha, el título y cuántas canciones.
private struct ArtistReleaseView: View {
    let release: ArtistHighlights.Release
    let layout: ArtistHighlightsLayout

    @Environment(RootModel.self) private var root

    var body: some View {
        let side = ArtistHighlightsLayout.releaseSide
        let stack = layout.isReleaseStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 16))
        VStack(alignment: .leading, spacing: ArtistHighlightsLayout.titleGap) {
            SectionTitle(title: release.heading).frame(height: layout.titleHeight)
            stack {
                CardLink(card: release.card) {
                    ArtworkView(release.card.artwork, side: side).contentShape(Rectangle())
                }
                // Lo mismo que el texto: un solo elemento basta, para VoiceOver y para el tabulador.
                .focusable(false)
                .accessibilityHidden(true)
                .modifier(CardPlayButton(card: release.card, artworkSize: CGSize(width: side, height: side)))
                .modifier(LibraryCardMenu(card: release.card))
                VStack(alignment: .leading, spacing: 10) {
                    CardLink(card: release.card) { text }
                        // El título primero, aunque se vea debajo de la fecha.
                        .accessibilityLabel([release.card.title, release.card.isExplicit ? L10n.explicit.text : nil, release.date, release.detail].compactMap(\.self).joined(separator: ", "))
                        .accessibilityInputLabels([Text(verbatim: release.card.title)])
                        .modifier(LibraryCardMenu(card: release.card))
                        .modifier(CardFavoriteLoad(card: release.card))
                        .accessibilityAction(named: Text(verbatim: L10n.play.text)) { root.source.play(release.card) }
                    if root.source.canEditLibrary { ReleaseAddButton(card: release.card) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let date = release.date { Text(verbatim: date).prestoFont(.subheadline).foregroundStyle(.secondary).prestoLineLimit(1) }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(verbatim: release.card.title).prestoFont(.title3).prestoLineLimit(2)
                if release.card.isExplicit { ExplicitBadge() }
            }
            if let detail = release.detail { Text(verbatim: detail).prestoFont(.body).foregroundStyle(.secondary).prestoLineLimit(3) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Añade el lanzamiento a la biblioteca. Si ya está, solo lo dice: quitarlo va en el menú.
struct ReleaseAddButton: View {
    let card: MediaCard

    @Environment(RootModel.self) private var root
    @TextScaled private var side = 26.0

    var body: some View {
        // También se añade y se quita desde el menú de la misma tarjeta, y Apple puede no aceptarlo.
        let _ = root.source.libraryRevision?.value
        let membership = root.source.libraryMenu(for: .card(card))?.membership
        ZStack {
            if let membership {
                let canAdd = membership == .canAdd, title = (canAdd ? L10n.addToLibrary : .inLibrary).text
                // El mismo botón antes y después: si al pulsarlo lo cambiara otra vista, VoiceOver perdería el cursor.
                Button {
                    root.source.editLibrary(.addToLibrary, on: .card(card))
                } label: {
                    Label(title, systemImage: canAdd ? "plus" : "checkmark").labelStyle(.iconOnly).symbolReplaceTransition()
                        .foregroundStyle(canAdd ? .primary : .secondary)
                        .frame(width: side, height: side).contentShape(.circle)
                }
                .buttonStyle(.plain)
                .background(.quaternary.opacity(canAdd ? 1 : 0), in: .circle)
                .disabled(!canAdd)
                .help(title)
                .transition(.opacity)
            }
        }
        .prestoFont(.callout.weight(.semibold))
        .frame(height: side)
        .animation(.snappy, value: membership)
    }
}

/// Una canción popular. Clic selecciona, doble clic reproduce, como en cualquier lista.
private struct TopSongCell: View {
    let track: TrackRow
    let detail: String
    let index: Int
    let page: PageModel
    let size: CGSize
    let isLast: Bool

    @Environment(RootModel.self) private var root
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovering = false

    var body: some View {
        let _ = BodyCount.add("TopSongCell")
        let selection = page.selection
        let isSelected = selection.contains(index)
        HStack(spacing: 12) {
            TrackLeadingCell(track: track, index: index, leading: .artwork, width: ArtistHighlightsLayout.songSide, route: page.route, isHovering: isHovering || UIAutomation.simulatesHover)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(verbatim: track.title)
                    if track.isExplicit { ExplicitBadge() }
                }
                Text(verbatim: detail).prestoFont(.subheadline).foregroundStyle(secondary(isSelected))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .allowsHitTesting(false)
            // El hueco de «…», que va encima.
            Color.clear.frame(width: TrackColumns.more, height: 1)
        }
        .prestoFont(.body)
        .lineLimit(1)
        .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .opacity(track.isPlayable ? 1 : 0.4)
        .padding(.leading, ArtistHighlightsLayout.gap)
        .padding(.trailing, 6)
        .frame(width: size.width, height: size.height)
        .background {
            // Las elegidas seguidas de una misma columna forman un bloque.
            let row = index % ArtistHighlightsLayout.rows
            if isSelected {
                SelectionBackground(joinsAbove: row > 0 && selection.contains(index - 1), joinsBelow: row < ArtistHighlightsLayout.rows - 1 && selection.contains(index + 1))
            }
        }
        .overlay(alignment: .bottom) {
            if !isSelected, !isLast {
                Rectangle().fill(.separator).frame(height: 0.5).padding(.leading, ArtistHighlightsLayout.gap + ArtistHighlightsLayout.songSide + 12)
            }
        }
        .overlay(alignment: .leading) {
            TrackFavoriteStar(track: track, index: index, route: page.route, isActive: selection.focused == index || isHovering || UIAutomation.simulatesHover)
                .padding(.leading, 2)
        }
        .contentShape(Rectangle())
        .contextMenu { TrackMenu(track: track, index: index, page: page, root: root) }
        .onTap(TrackTap(page: ObjectIdentifier(page), index: index, id: track.id)) { page.click(index, $0) } doubleTap: { root.play(track, in: page.route) }
        .modifier(TrackAccessibility(track: track, route: page.route) { page.click(index, .toggle) })
        .overlay(alignment: .trailing) {
            // Siempre a la vista, como en la web de Apple. Para VoiceOver, solo en la elegida.
            TrackMoreButton(track: track, index: index, page: page)
                .foregroundStyle(secondary(isSelected))
                .accessibilityHidden(!isSelected && !isHovering)
                .padding(.trailing, 6)
        }
        .onHover { inside in
            isHovering = inside
            guard track.isPlayable else { return }
            if inside { root.source.prepare(track, in: page.route) } else { root.source.cancelPreparation(of: track) }
        }
        .environment(\.isRowSelected, isSelected)
    }

    private func secondary(_ isSelected: Bool) -> AnyShapeStyle {
        isSelected ? AnyShapeStyle(.white.opacity(contrast == .increased ? 1 : 0.85)) : AnyShapeStyle(.secondary)
    }
}
