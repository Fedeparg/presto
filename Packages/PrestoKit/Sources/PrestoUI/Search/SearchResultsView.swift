import SwiftUI

/// Resultados de una búsqueda, en la biblioteca o en el catálogo.
struct SearchResultsView: View {
    let search: SearchModel
    /// Los resultados del catálogo o las canciones de la biblioteca; aquí se guarda el scroll.
    let page: PageModel

    @Environment(\.pageLayout) private var layout
    @FocusState private var isListFocused: Bool

    var body: some View {
        let _ = BodyCount.add("SearchResultsView")
        ZStack {
            if search.resultsAreEmpty {
                NoResultsView(text: search.resultsText)
            } else if search.scope == .appleMusic, case .failed(let message) = search.catalog {
                PageErrorView(message: message, fix: page.state.errorFix) { page.reload() }
            } else {
                list
                    // Lo del catálogo que ya se veía sigue ahí si al repetir la búsqueda no contesta nadie, o tarda.
                    .overlay(alignment: .bottom) { if search.scope == .appleMusic { PageNotice(page: page) } }
            }
        }
    }

    private var list: some View {
        ScrollViewReader { reader in
            PageScrollView(page: page) {
                LazyVStack(alignment: .leading, spacing: 24) {
                    switch search.scope {
                    case .library: librarySection
                    case .appleMusic: catalogSection
                    }
                }
            }
            .emphasizesSelection(isListFocused)
            .focusable()
            .focused($isListFocused)
            // Con alguna canción elegida, el foco se ve en ella; sin ninguna, en el marco del sistema.
            .focusEffectDisabled(page.hasSelection)
            .onKeyPress(keys: [.downArrow, .upArrow]) { press in
                // Con ⌘ son del menú Controles; con ⇧ extienden lo elegido en la lista de canciones.
                press.modifiers.contains(.command) ? .ignored : move(press.key == .downArrow ? 1 : -1, extending: press.modifiers.contains(.shift), reader)
            }
            .onSelectAll { search.selectAllSongs() } deselect: { page.deselectAll() }
            .onKeyPress(.return) {
                search.playInResults()
                return .handled
            }
            .onKeyPress(.escape) { search.escape() ? .handled : .ignored }
            .modifier(TrackReveal(page: page) { reader.scrollTo(SongID(index: $0)) })
        }
        // Al elegir una canción, el teclado pasa a la lista: el espacio deja de escribirse en el
        // campo y vuelve a pausar.
        .background(SelectionFocus(page: page, isFocused: $isListFocused))
    }

    private func move(_ step: Int, extending: Bool, _ reader: ScrollViewProxy) -> KeyPress.Result {
        guard search.moveInResults(step, extending: extending), let index = page.selection.cursor else { return .ignored }
        reader.scrollTo(SongID(index: index))
        return .handled
    }

    // MARK: Secciones

    @ViewBuilder private var librarySection: some View {
        if !search.resultsLibrary.songs.isEmpty {
            SongList(
                title: L10n.songs.text, tracks: search.songRows, page: page,
                seeAll: search.resultsLibrary.songs.count > SearchModel.resultSongs ? search.resultsLibrary.songsRoute : nil
            )
        }
        ForEach(search.libraryGroups, id: \.id) { group in
            ShelfView(shelf: Shelf(id: group.id, title: group.kind.text, items: group.cards, seeAll: group.seeAll(ifMoreThan: layout.columns)), page: page)
        }
    }

    @ViewBuilder private var catalogSection: some View {
        if case .loaded(let shelves) = search.catalog {
            ForEach(uniqueItems(shelves)) { shelf in
                if shelf.value.id == SearchModel.songsShelfID, !search.songRows.isEmpty {
                    SongList(title: shelf.value.title, tracks: search.songRows, page: page, seeAll: shelf.value.seeAll)
                } else {
                    ShelfView(shelf: shelf.value, page: page)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                SkeletonBar(width: 120, height: 13)
                ForEach(0..<5, id: \.self) { _ in SkeletonBar(width: 320, height: 26) }
            }
            .padding(.horizontal, PageLayout.margin)
            .accessibilityElement()
            .accessibilityLabel(L10n.loading.text)
        }
    }
}

/// Identifica una fila de canción de los resultados para llevarla a la vista.
private struct SongID: Hashable {
    let index: Int
}

/// Las primeras canciones encontradas, como en cualquier lista, con el título que lleva a la lista entera si hay más.
private struct SongList: View {
    let title: String
    let tracks: [TrackRow]
    let page: PageModel
    let seeAll: Route?

    @Environment(\.pageBreakpoints) private var breakpoints
    @Environment(\.textScale) private var textScale

    var body: some View {
        let style = TrackRowStyle.songs(tracks, isWide: breakpoints.isWide, showsTime: breakpoints.showsTime, textScale: textScale)
        let items = uniqueItems(tracks)
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(title: title, seeAll: seeAll)
            .padding(.horizontal, PageLayout.margin)
            .padding(.bottom, 6)
            ForEach(items) { item in
                TrackRowView(track: item.value, index: item.index, style: style, page: page, isLast: item.index == items.count - 1)
                    .id(SongID(index: item.index))
            }
        }
    }
}
