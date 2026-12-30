import SwiftUI

/// Resultados de una búsqueda: primero lo de la biblioteca, que ya está, y después el catálogo.
struct SearchResultsView: View {
    let search: SearchModel
    /// Los resultados del catálogo; aquí se guarda el scroll.
    let page: PageModel

    @Environment(\.pageLayout) private var layout
    @Environment(RootModel.self) private var root
    @FocusState private var isListFocused: Bool

    var body: some View {
        let _ = BodyCount.add("SearchResultsView")
        ZStack {
            if search.hasNoResults {
                NoResultsView(text: search.text)
            } else if search.library.isEmpty, case .failed(let message) = search.catalog {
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
                    if !search.library.isEmpty { librarySection }
                    catalogSection
                }
            }
            .focusable()
            .focused($isListFocused)
            .focusEffectDisabled()
            .onKeyPress(.downArrow) { move(1, reader) }
            .onKeyPress(.upArrow) { move(-1, reader) }
            .onKeyPress(.return) {
                search.submit()
                return .handled
            }
            .onKeyPress(.escape) { search.escape() ? .handled : .ignored }
        }
        // Al elegir una canción, el teclado pasa a la lista: el espacio deja de escribirse en el
        // campo y vuelve a pausar.
        .onChange(of: search.libraryPage?.selectedTrack) { _, new in
            if new != nil { page.selectedTrack = nil }
            ListFocus.follow(selection: new, isFocused: isListFocused) { isListFocused = true }
        }
        .onChange(of: page.selectedTrack) { _, new in
            if new != nil { search.libraryPage?.selectedTrack = nil }
            ListFocus.follow(selection: new, isFocused: isListFocused) { isListFocused = true }
        }
    }

    private func move(_ step: Int, _ reader: ScrollViewProxy) -> KeyPress.Result {
        guard search.move(step), let selection = search.songSelection else { return .ignored }
        reader.scrollTo(SongID(isLibrary: selection.isLibrary, index: selection.index))
        return .handled
    }

    // MARK: Secciones

    @ViewBuilder private var librarySection: some View {
        SearchSourceTitle(title: L10n.searchInLibrary.text).padding(.bottom, -10)
        if let songs = search.libraryPage, !search.library.songs.isEmpty {
            SongList(
                title: L10n.songs.text, tracks: search.librarySongRows, page: songs, isLibrary: true,
                seeAll: search.library.songs.count > SearchModel.resultSongs ? search.library.songsRoute : nil
            )
        }
        ForEach(libraryShelves) { ShelfView(shelf: $0, page: page) }
    }

    private var libraryShelves: [Shelf] {
        let groups: [(String, L10n, [MediaCard])] = [
            ("library.albums", .albums, search.library.albums),
            ("library.artists", .artists, search.library.artists),
            ("library.playlists", .playlists, search.library.playlists),
        ]
        return groups.compactMap { id, title, cards in cards.isEmpty ? nil : Shelf(id: id, title: title.text, items: cards) }
    }

    @ViewBuilder private var catalogSection: some View {
        SearchSourceTitle(title: L10n.searchCatalog.text).padding(.bottom, -10)
        switch search.catalog {
        case .loading:
            VStack(alignment: .leading, spacing: 14) {
                SkeletonBar(width: 120, height: 13)
                ForEach(0..<5, id: \.self) { _ in SkeletonBar(width: 320, height: 26) }
            }
            .padding(.horizontal, PageLayout.margin)
            .accessibilityElement()
            .accessibilityLabel(L10n.loading.text)
        case .failed(let message):
            HStack(spacing: 12) {
                Label { Text(verbatim: L10n.searchFailed.text) } icon: { Image(systemName: "wifi.exclamationmark") }
                Button { page.reload() } label: { Text(verbatim: L10n.retry.text).prestoFont(.body) }
            }
            .prestoFont(.callout)
            .foregroundStyle(.secondary)
            .help(message)
            .padding(.horizontal, PageLayout.margin)
        case .empty:
            Text(verbatim: L10n.searchNoCatalog.text)
                .prestoFont(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, PageLayout.margin)
        case .loaded(let shelves):
            ForEach(uniqueItems(shelves)) { shelf in
                if shelf.value.id == SearchModel.songsShelfID, !search.catalogSongRows.isEmpty {
                    SongList(
                        title: shelf.value.title, tracks: search.catalogSongRows, page: page, isLibrary: false,
                        seeAll: shelf.value.seeAll
                    )
                } else {
                    ShelfView(shelf: shelf.value, page: page)
                }
            }
        }
    }
}

/// Identifica una fila de canción de los resultados para llevarla a la vista.
private struct SongID: Hashable {
    let isLibrary: Bool
    let index: Int
}

private struct SearchSourceTitle: View {
    let title: String

    var body: some View {
        Text(verbatim: title)
            .prestoFont(.title.bold())
            .padding(.horizontal, PageLayout.margin)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Las primeras canciones encontradas, como en cualquier lista, con «Ver todo» si hay más.
private struct SongList: View {
    let title: String
    let tracks: [TrackRow]
    let page: PageModel
    let isLibrary: Bool
    let seeAll: Route?

    @Environment(\.pageLayout) private var layout
    @Environment(RootModel.self) private var root
    @Environment(\.textScale) private var textScale

    var body: some View {
        let style = TrackRowStyle.songs(tracks, isWide: layout.isWide, width: layout.width, textScale: textScale)
        let items = uniqueItems(tracks)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: title).prestoFont(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if let seeAll {
                    Button(L10n.searchSeeAll.text) { root.open(seeAll) }
                        .buttonStyle(.plain)
                        .prestoFont(.callout.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .onHover { root.prefetcher.hover(seeAll, isInside: $0) }
                }
            }
            .padding(.horizontal, PageLayout.margin)
            .padding(.bottom, 6)
            ForEach(items) { item in
                TrackRowView(track: item.value, index: item.index, style: style, page: page, isLast: item.index == items.count - 1)
                    .id(SongID(isLibrary: isLibrary, index: item.index))
            }
        }
    }
}
