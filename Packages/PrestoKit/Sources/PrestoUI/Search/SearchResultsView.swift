import AppKit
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
            if search.hasNoResults {
                NoResultsView(text: search.text)
            } else if search.scope == .appleMusic, case .failed(let message) = search.catalog {
                PageErrorView(message: message) { page.reload() }
            } else {
                list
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
            .focusable()
            .focused($isListFocused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.downArrow, .upArrow]) { press in
                // Con ⌘ son del menú Controles; con ⇧ extienden lo elegido en la lista de canciones.
                press.modifiers.contains(.command) ? .ignored : move(press.key == .downArrow ? 1 : -1, extending: press.modifiers.contains(.shift), reader)
            }
            // ⌘A: por «Seleccionar todo» del menú Edición o, si ese menú no lo atiende, por la tecla.
            .onCommand(#selector(NSResponder.selectAll(_:))) { search.selectAllSongs() }
            .onKeyPress(keys: ["a"]) { TrackKeys.isSelectAll($0.modifiers) && search.selectAllSongs() ? .handled : .ignored }
            .onKeyPress(.return) {
                search.submit()
                return .handled
            }
            .onKeyPress(.escape) { search.escape() ? .handled : .ignored }
        }
        // Al elegir una canción, el teclado pasa a la lista: el espacio deja de escribirse en el
        // campo y vuelve a pausar.
        .onChange(of: page.selectedTrack) { _, new in
            ListFocus.follow(selection: new, isFocused: isListFocused) { isListFocused = true }
        }
    }

    private func move(_ step: Int, extending: Bool, _ reader: ScrollViewProxy) -> KeyPress.Result {
        guard search.move(step, extending: extending), let index = page.selection.cursor else { return .ignored }
        reader.scrollTo(SongID(index: index))
        return .handled
    }

    // MARK: Secciones

    @ViewBuilder private var librarySection: some View {
        if !search.library.songs.isEmpty {
            SongList(
                title: L10n.songs.text, tracks: search.songRows, page: page,
                seeAll: search.library.songs.count > SearchModel.resultSongs ? search.library.songsRoute : nil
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

/// Las primeras canciones encontradas, como en cualquier lista, con «Ver todo» si hay más.
private struct SongList: View {
    let title: String
    let tracks: [TrackRow]
    let page: PageModel
    let seeAll: Route?

    @Environment(\.pageBreakpoints) private var breakpoints
    @Environment(RootModel.self) private var root
    @Environment(\.textScale) private var textScale

    var body: some View {
        let style = TrackRowStyle.songs(tracks, isWide: breakpoints.isWide, showsTime: breakpoints.showsTime, textScale: textScale)
        let items = uniqueItems(tracks)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: title).prestoFont(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if let seeAll {
                    SeeAllButton(title: title) { root.open(seeAll) }
                        .onHover { root.prefetcher.hover(seeAll, isInside: $0) }
                }
            }
            .padding(.horizontal, PageLayout.margin)
            .padding(.bottom, 6)
            ForEach(items) { item in
                TrackRowView(track: item.value, index: item.index, style: style, page: page, isLast: item.index == items.count - 1)
                    .id(SongID(index: item.index))
            }
        }
    }
}
