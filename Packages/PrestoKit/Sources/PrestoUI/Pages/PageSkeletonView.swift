import SwiftUI

/// Silueta de la página mientras no hay datos. Mide lo mismo que el contenido real,
/// así al llegar no salta nada. Sin animación: un brillo continuo gastaría CPU.
struct PageSkeletonView: View {
    let route: Route

    @Environment(\.pageLayout) private var layout
    @TextScaled private var titleHeight = 41
    @TextScaled private var shelfTitleHeight = 19
    @Environment(\.textScale) private var textScale
    @Environment(RootModel.self) private var root: RootModel?

    enum Shape { case shelves, grid(MediaCard.Shape), tiles, detail, artist, artistList, savedArtist, songs }

    static func shape(for route: Route) -> Shape {
        switch route {
        case .home, .browse, .radio, .station: .shelves
        case .artist(_, library: true): .savedArtist
        case .artist(_, library: false): .artist
        case .search: .tiles
        case .recentlyAdded, .libraryAlbums, .shelf, .libraryPlaylists, .pins, .madeForYou: .grid(.square)
        case .libraryArtists: .artistList
        case .libraryMusicVideos: .grid(.wide)
        case .librarySongs: .songs
        case .album, .playlist, .concert: .detail
        }
    }

    var body: some View {
        // Lo que hay de alto en la ventana: la foto de un artista depende de ello.
        GeometryReader { proxy in page(pageHeight: proxy.size.height + proxy.safeAreaInsets.top) }
            .accessibilityElement()
            .accessibilityLabel(L10n.loading.text)
    }

    private func page(pageHeight: CGFloat) -> some View {
        // Dentro de un scroll desactivado para colocarse bajo la barra de herramientas igual que el contenido.
        ScrollView(.vertical) {
            Group {
                switch Self.shape(for: route) {
                case .shelves: shelves
                case .grid(let shape): grid(shape)
                case .tiles: tiles
                case .songs: songs
                case .detail: detail
                case .artist: artist(pageHeight: pageHeight)
                case .artistList: artistList
                case .savedArtist: savedArtist
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDisabled(true)
        .scrollIndicators(.never)
    }

    @ViewBuilder private var title: some View {
        if let title = route.sectionTitle {
            PageTitle(title: title)
        } else {
            SkeletonBar(width: 220, height: 26).frame(height: titleHeight).padding(.horizontal, PageLayout.margin)
        }
    }

    private func artist(pageHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            Rectangle().fill(.quaternary)
                .frame(height: ArtistHero.height(width: layout.width, pageHeight: pageHeight) - ArtistHero.toolbarHeight)
            highlights
            ForEach(0..<2, id: \.self) { _ in shelf(isLarge: false) }
        }
    }

    /// El último lanzamiento y las canciones populares, colocados como en `ArtistHighlightsView`.
    private var highlights: some View {
        let sizes = ArtistHighlightsLayout(width: layout.width, textScale: textScale)
        let release = VStack(alignment: .leading, spacing: ArtistHighlightsLayout.titleGap) {
            SkeletonBar(width: 130, height: 13).frame(height: sizes.titleHeight)
            HStack(spacing: 16) {
                SkeletonBlock(width: ArtistHighlightsLayout.releaseSide, height: ArtistHighlightsLayout.releaseSide, cornerRadius: 8)
                VStack(alignment: .leading, spacing: 8) {
                    SkeletonBar(width: 70, height: 10)
                    SkeletonBar(width: 120, height: 13)
                    SkeletonBar(width: 80, height: 11)
                }
            }
        }
        let songs = VStack(alignment: .leading, spacing: ArtistHighlightsLayout.titleGap) {
            SkeletonBar(width: 170, height: 13).frame(height: sizes.titleHeight)
            HStack(spacing: ArtistHighlightsLayout.gap) {
                ForEach(0..<max(1, sizes.columns - 1), id: \.self) { _ in
                    VStack(spacing: 0) {
                        ForEach(0..<ArtistHighlightsLayout.rows, id: \.self) { row in
                            HStack(spacing: 12) {
                                SkeletonBlock(width: ArtistHighlightsLayout.songSide, height: ArtistHighlightsLayout.songSide, cornerRadius: 4)
                                VStack(alignment: .leading, spacing: 6) {
                                    SkeletonBar(width: [150, 110, 170][row % 3], height: 11)
                                    SkeletonBar(width: [90, 130, 100][row % 3], height: 10)
                                }
                            }
                            .frame(width: sizes.columnWidth, height: sizes.rowHeight, alignment: .leading)
                        }
                    }
                }
            }
        }
        return Group {
            if sizes.isStacked {
                VStack(alignment: .leading, spacing: 22) { release; songs }
            } else {
                HStack(alignment: .top, spacing: ArtistHighlightsLayout.gap) { release.frame(width: sizes.columnWidth, alignment: .leading); songs }
            }
        }
        .padding(.horizontal, PageLayout.margin)
    }

    private var shelves: some View {
        VStack(alignment: .leading, spacing: 26) {
            title.padding(.bottom, -6)
            if route == .home { shelf(isLarge: true) }
            ForEach(0..<3, id: \.self) { _ in shelf(isLarge: false) }
        }
    }

    private func shelf(isLarge: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SkeletonBar(width: 150, height: 13).frame(height: shelfTitleHeight)
            HStack(alignment: .top, spacing: isLarge ? layout.largeCardSpacing : layout.cardSpacing) {
                ForEach(0..<(isLarge ? layout.largeColumns : layout.columns + 1), id: \.self) { _ in
                    if isLarge {
                        SkeletonBlock(width: layout.largeCardWidth, height: layout.largeCardHeight, cornerRadius: LargeCardView.cornerRadius)
                    } else {
                        SkeletonCard(side: layout.cardSide, shape: .square)
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.leading, PageLayout.margin)
        .frame(width: 0, alignment: .leading)
    }

    private func grid(_ shape: MediaCard.Shape) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            title
            LazyVGrid(columns: layout.gridColumns, alignment: .leading, spacing: 22) {
                ForEach(0..<layout.columns * 4, id: \.self) { _ in SkeletonCard(side: layout.cardSide, shape: shape) }
            }
            .padding(.horizontal, PageLayout.margin)
        }
    }

    /// Las categorías de Buscar, como en `ShelfView`.
    private var tiles: some View {
        let grid = layout.categoryGrid(textScale: textScale)
        return VStack(alignment: .leading, spacing: 26) {
            title.padding(.bottom, -6)
            // Encima va la fila de verdad (`SearchPage`), que no espera a nadie.
            if let recents = root?.search.recents, !recents.items(inLibrary: false).isEmpty { Color.clear.frame(height: RecentSearchesRow.height(textScale: textScale)) }
            VStack(alignment: .leading, spacing: 10) {
                SkeletonBar(width: 150, height: 13).frame(height: shelfTitleHeight)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(grid.side), spacing: grid.spacing), count: grid.columns), alignment: .leading, spacing: PageLayout.minimumSpacing) {
                    ForEach(0..<grid.columns * 4, id: \.self) { _ in SkeletonBlock(width: grid.side, height: TileCardView.height(width: grid.side), cornerRadius: 9) }
                }
            }
            .padding(.horizontal, PageLayout.margin)
        }
    }

    /// La lista de Artistas y, a la derecha, los álbumes de todos. Sin sitio, la rejilla.
    @ViewBuilder private var artistList: some View {
        if let listWidth = LibraryArtistsLayout.listWidth(in: layout.width, textScale: textScale) {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    title.padding(.horizontal, 20 - PageLayout.margin)
                    VStack(spacing: 0) {
                        ForEach(0..<16, id: \.self) { row in
                            HStack(spacing: 10) {
                                SkeletonBlock(width: LibraryArtistsLayout.avatar, height: LibraryArtistsLayout.avatar, cornerRadius: LibraryArtistsLayout.avatar / 2)
                                SkeletonBar(width: [110, 80, 100][row % 3], height: 11)
                            }
                            .frame(maxWidth: .infinity, minHeight: LibraryArtistsLayout.rowHeight(textScale: textScale), alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .frame(width: listWidth)
                Divider()
                PageSkeletonView(route: .libraryAlbums).environment(\.pageLayout, PageLayout(width: layout.width - listWidth - 1, textScale: textScale))
            }
        } else {
            grid(.circle)
        }
    }

    /// Un artista de la biblioteca, como en `LibraryArtistPage`.
    private var savedArtist: some View {
        let style = TrackRowStyle(leading: .number, artistBelow: false, artistColumn: false, albumColumn: false, margin: PageLayout.margin - TrackColumns.inset, textScale: textScale, showsTime: TrackRowStyle.showsTime(width: layout.width, textScale: textScale))
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                SkeletonBar(width: 200, height: 22).frame(height: 36 * textScale)
                Divider()
                SkeletonBar(width: 130, height: 10)
                SkeletonBlock(width: LibraryArtistPage.coverSide, height: LibraryArtistPage.coverSide, cornerRadius: 8).padding(.top, 14)
                SkeletonBar(width: 170, height: 15)
                SkeletonBar(width: 100, height: 10)
            }
            .padding(.horizontal, PageLayout.margin)
            .padding(.bottom, 12)
            rows(style: style, count: 14)
        }
    }

    /// La tabla de Canciones, con sus filas alternas.
    private var songs: some View {
        let columns = SongColumns(width: layout.width, scale: textScale, showsPlays: false)
        return VStack(spacing: 0) {
            SongHeader(columns: columns)
            ForEach(0..<40, id: \.self) { row in
                ZStack(alignment: .leading) {
                    if !row.isMultiple(of: 2) { Rectangle().fill(SelectionInk.stripe) }
                    ForEach(columns.columns.filter { SongColumns.isText($0.field) }, id: \.field) { column in
                        SkeletonBar(width: column.width * [0.5, 0.35, 0.6][(row + Int(column.x)) % 3], height: 10).offset(x: column.text.lowerBound)
                    }
                }
                .frame(height: columns.rowHeight)
            }
        }
    }

    private var detail: some View {
        let header = DetailHeaderLayout(width: layout.width, textScale: textScale), side = header.artworkSide
        let stack = header.isStacked ? AnyLayout(VStackLayout(alignment: .center, spacing: 18)) : AnyLayout(HStackLayout(alignment: .center, spacing: DetailHeaderLayout.spacing))
        let style = TrackRowStyle(leading: .number, artistBelow: false, artistColumn: false, albumColumn: false, margin: TrackRowStyle.detailMargin, textScale: textScale, showsTime: TrackRowStyle.showsTime(width: layout.width, textScale: textScale))
        return VStack(alignment: .leading, spacing: 0) {
            stack {
                SkeletonBlock(width: side, height: side, cornerRadius: 6)
                VStack(alignment: header.isStacked ? .center : .leading, spacing: 12) {
                    SkeletonBar(width: 240, height: 22)
                    SkeletonBar(width: 160, height: 20)
                    SkeletonBar(width: 110, height: 11)
                }
            }
            .frame(maxWidth: header.isStacked ? .infinity : nil)
            .padding(.horizontal, PageLayout.detailMargin)
            .padding(.bottom, 26)
            rows(style: style, count: 14)
        }
    }

    private func rows(style: TrackRowStyle, count: Int) -> some View {
        ForEach(0..<count, id: \.self) { index in
            HStack(spacing: 12) {
                switch style.leading {
                case .artwork: SkeletonBlock(width: TrackColumns.artwork, height: TrackColumns.artwork, cornerRadius: 4)
                case .number: SkeletonBar(width: 12, height: 11).frame(width: style.leadingWidth)
                case .nothing: EmptyView()
                }
                SkeletonBar(width: [180, 130, 220, 160][index % 4], height: 11).frame(maxWidth: .infinity, alignment: .leading)
                if style.artistColumn { SkeletonBar(width: [90, 120, 70][index % 3], height: 11).frame(maxWidth: .infinity, alignment: .leading) }
                if style.albumColumn { SkeletonBar(width: [120, 80, 140][index % 3], height: 11).frame(maxWidth: .infinity, alignment: .leading) }
                if style.showsTime { SkeletonBar(width: 28, height: 11).frame(width: style.timeWidth, alignment: .trailing) }
                Color.clear.frame(width: TrackColumns.more, height: 1)
            }
            .padding(.horizontal, TrackColumns.inset)
            .frame(height: style.height)
            .padding(.horizontal, style.margin)
        }
    }
}

private struct SkeletonCard: View {
    let side: CGFloat
    let shape: MediaCard.Shape

    @Environment(\.textScale) private var textScale

    var body: some View {
        let isCircle = shape == .circle, size = shape.size(width: side), textHeight = MediaCardView.height(side: 0, textScale: textScale)
        VStack(alignment: isCircle ? .center : .leading, spacing: 0) {
            SkeletonBlock(width: size.width, height: size.height, cornerRadius: isCircle ? side / 2 : 8)
            SkeletonBar(width: side * 0.7, height: 10).padding(.top, 11)
            SkeletonBar(width: side * 0.45, height: 10).padding(.top, 5)
        }
        .frame(width: side, height: size.height + textHeight, alignment: .top)
    }
}

/// Las tarjetas de una fila que aún no ha llegado, con la altura que va a tener.
struct SkeletonRow: View {
    let size: CGSize
    let spacing: CGFloat
    let count: Int

    var body: some View {
        HStack(alignment: .top, spacing: spacing) {
            ForEach(0..<count, id: \.self) { _ in SkeletonCard(side: size.width, shape: .square) }
        }
        .fixedSize(horizontal: true, vertical: false)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: size.height, maxHeight: size.height, alignment: .topLeading)
        .clipped()
        .accessibilityElement()
        .accessibilityLabel(L10n.loading.text)
    }
}

private struct SkeletonBlock: View {
    let width: CGFloat
    let height: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(.primary.opacity(0.07)).frame(width: width, height: height)
    }
}

struct SkeletonBar: View {
    let width: CGFloat
    let height: CGFloat

    var body: some View { SkeletonBlock(width: width, height: height, cornerRadius: height / 3) }
}

extension Route {
    /// Título de las secciones fijas, para pintarlo antes de tener datos.
    var sectionTitle: String? {
        switch self {
        case .search: L10n.search.text
        case .home: L10n.home.text
        case .browse: L10n.browse.text
        case .radio: L10n.radio.text
        case .recentlyAdded: L10n.recentlyAdded.text
        case .libraryArtists: L10n.artists.text
        case .libraryAlbums: L10n.albums.text
        case .librarySongs: L10n.songs.text
        case .shelf(_, let title): title
        case .libraryPlaylists: L10n.allPlaylists.text
        case .pins: L10n.pins.text
        case .libraryMusicVideos: L10n.musicVideos.text
        case .madeForYou: L10n.madeForYou.text
        case .album, .playlist, .artist, .station, .concert: nil
        }
    }
}
