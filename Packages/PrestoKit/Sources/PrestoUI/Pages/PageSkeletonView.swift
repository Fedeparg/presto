import SwiftUI

/// Silueta de la página mientras no hay datos. Mide lo mismo que el contenido real,
/// así al llegar no salta nada. Sin animación: un brillo continuo gastaría CPU.
struct PageSkeletonView: View {
    let route: Route

    @Environment(\.pageLayout) private var layout
    @TextScaled private var titleHeight = 41
    @TextScaled private var shelfTitleHeight = 19
    @ScaledMetric(relativeTo: .body) private var textScale = 1.0

    enum Shape { case shelves, grid(MediaCard.Shape), tracks, detail, artist }

    static func shape(for route: Route) -> Shape {
        switch route {
        case .home, .browse, .radio, .artist(_, library: true), .station: .shelves
        case .artist(_, library: false): .artist
        case .search, .recentlyAdded, .libraryAlbums, .shelf, .libraryPlaylists, .pins, .madeForYou: .grid(.square)
        case .libraryArtists: .grid(.circle)
        case .libraryMusicVideos: .grid(.wide)
        case .librarySongs: .tracks
        case .album, .playlist: .detail
        }
    }

    var body: some View {
        // Dentro de un scroll desactivado para colocarse bajo la barra de herramientas igual que el contenido.
        ScrollView(.vertical) {
            Group {
                switch Self.shape(for: route) {
                case .shelves: shelves
                case .grid(let shape): grid(shape)
                case .tracks: tracks
                case .detail: detail
                case .artist: artist
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDisabled(true)
        .scrollIndicators(.never)
        .accessibilityElement()
        .accessibilityLabel(L10n.loading.text)
    }

    @ViewBuilder private var title: some View {
        if let title = route.sectionTitle {
            PageTitle(title: title)
        } else {
            SkeletonBar(width: 220, height: 26).frame(height: titleHeight).padding(.horizontal, PageLayout.margin)
        }
    }

    private var artist: some View {
        VStack(alignment: .leading, spacing: 26) {
            Rectangle().fill(.quaternary)
                .frame(height: ArtistHero.height(width: layout.width) - ArtistHero.toolbarHeight)
            ForEach(0..<2, id: \.self) { _ in shelf(isLarge: false) }
        }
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
                ForEach(0..<(isLarge ? layout.columns : layout.columns + 1), id: \.self) { _ in
                    if isLarge {
                        SkeletonBlock(width: layout.largeCardWidth, height: layout.largeCardHeight, cornerRadius: 9)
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

    private var tracks: some View {
        let style = TrackRowStyle(leading: .artwork, artistBelow: !layout.isWide, artistColumn: layout.isWide, albumColumn: layout.isWide, margin: PageLayout.margin - TrackColumns.inset, textScale: textScale)
        return VStack(alignment: .leading, spacing: 0) {
            title.padding(.bottom, 14)
            TrackColumnHeader(style: style)
            rows(style: style, count: 24)
        }
    }

    private var detail: some View {
        let side = DetailHeaderView.artworkSide(isWide: layout.isWide)
        let style = TrackRowStyle(leading: .number, artistBelow: false, artistColumn: false, albumColumn: false, margin: TrackRowStyle.detailMargin, textScale: textScale)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 32) {
                SkeletonBlock(width: side, height: side, cornerRadius: 6)
                VStack(alignment: .leading, spacing: 12) {
                    SkeletonBar(width: 240, height: 22)
                    SkeletonBar(width: 160, height: 20)
                    SkeletonBar(width: 110, height: 11)
                }
            }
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
                SkeletonBar(width: 28, height: 11).frame(width: style.timeWidth, alignment: .trailing)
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

    @TextScaled private var textHeight = MediaCardView.height(side: 0)

    var body: some View {
        let isCircle = shape == .circle, size = shape.size(width: side)
        VStack(alignment: isCircle ? .center : .leading, spacing: 0) {
            SkeletonBlock(width: size.width, height: size.height, cornerRadius: isCircle ? side / 2 : 8)
            SkeletonBar(width: side * 0.7, height: 10).padding(.top, 11)
            SkeletonBar(width: side * 0.45, height: 10).padding(.top, 5)
        }
        .frame(width: side, height: size.height + textHeight, alignment: .top)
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
        case .album, .playlist, .artist, .station: nil
        }
    }
}
