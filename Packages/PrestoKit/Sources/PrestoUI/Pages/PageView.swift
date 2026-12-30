import SwiftUI

/// Página de cualquier ruta. La de Buscar lleva el campo encima de su contenido.
struct PageView: View {
    let page: PageModel

    @Environment(RootModel.self) private var root

    var body: some View {
        let _ = BodyCount.add("PageView")
        if page.route == .search, root.search.source != nil {
            SearchPage(landing: page, search: root.search)
        } else {
            PageStateView(page: page)
        }
    }
}

/// Contenido si lo hay, esqueleto si aún no, error si falla.
struct PageStateView: View {
    let page: PageModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let content = page.state.content {
                PageContentView(content: content, page: page)
                    .onAppear { page.contentAppeared() }
                    .overlay(alignment: .top) {
                        ZStack {
                            if page.state.errorMessage != nil { StaleNotice().transition(.notice(reduceMotion: reduceMotion)) }
                        }
                        .animation(Motion.appear, value: page.state.errorMessage != nil)
                    }
                    // Entero desde el primer fotograma: lo que se funde es el esqueleto, por encima.
                    .transition(.identity)
            } else if let message = page.state.errorMessage, !page.state.isRefreshing {
                PageErrorView(message: message) { page.reload() }
                    .onAppear { page.errorAppeared() }
            } else {
                PageSkeletonView(route: page.route)
                    .onAppear { page.skeletonAppeared() }
                    .allowsHitTesting(false)
                    .zIndex(1)
                    .transition(Motion.fade)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // No se ve en la barra, pero es el nombre de la ventana en el menú Ventana, en Mission
        // Control y para VoiceOver.
        .navigationTitle(page.state.content?.title ?? "Presto")
    }
}

extension PageContent {
    var title: String {
        switch self {
        case .shelves(let title, _), .grid(let title, _), .tracks(let title, _), .placeholder(let title, _): title
        case .detail(let header, _, _): header.title
        case .artist(let header, _): header.name
        }
    }
}

private struct PageContentView: View {
    let content: PageContent
    let page: PageModel

    @Environment(\.pageLayout) private var layout
    @Environment(\.displayScale) private var displayScale

    private struct PrefetchKey: Hashable { let version: Int; let side: CGFloat }

    var body: some View {
        Group {
            switch content {
            case .shelves(let title, let shelves): ShelvesPage(title: title, shelves: shelves, page: page)
            case .grid(let title, let cards): GridPage(title: title, cards: cards, page: page)
            case .tracks(let title, let tracks): TracksPage(title: title, tracks: tracks, page: page)
            case .detail(let header, let tracks, let more): DetailPage(header: header, tracks: tracks, more: more, page: page)
            case .artist(let header, let shelves): ArtistPage(header: header, shelves: shelves, page: page)
            case .placeholder(let title, let message): PlaceholderPage(title: title, message: message)
            }
        }
        .task(id: PrefetchKey(version: page.contentVersion, side: layout.cardSide)) { await prefetchArtwork() }
    }

    /// Cuando la página ya está quieta, baja al disco lo que aparecerá con el primer scroll.
    private func prefetchArtwork() async {
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        let requests = ArtworkForecast.requests(for: content, layout: layout, scale: displayScale)
        guard !requests.isEmpty else { return }
        let prefetcher = ArtworkPrefetcher()
        prefetcher.start(requests)
        // Se mantiene hasta que se sale de la página o cambia el contenido.
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        prefetcher.stop()
    }
}

/// Qué carátulas conviene tener en disco antes de que hagan falta.
enum ArtworkForecast {
    static let limit = 120

    static func requests(for content: PageContent, layout: PageLayout, scale: CGFloat) -> [ArtworkRequest] {
        var requests: [ArtworkRequest] = []
        func add(_ artwork: ArtworkSpec?, _ size: CGSize) {
            guard requests.count < limit, let request = ArtworkRequest(artwork, size: size, scale: scale) else { return }
            requests.append(request)
        }
        func add(_ artwork: ArtworkSpec?, _ side: CGFloat) { add(artwork, CGSize(width: side, height: side)) }
        func add(_ shelves: [Shelf]) {
            // Lo que se ve de cada fila y una pantalla más hacia la derecha.
            for shelf in shelves where shelf.style == .cards {
                for card in shelf.items.prefix(layout.columns * 2) { add(card.artwork, layout.cardSide) }
            }
        }
        switch content {
        case .shelves(_, let shelves): add(shelves)
        case .grid(_, let cards): for card in cards.prefix(limit) { add(card.artwork, card.shape.size(width: layout.cardSide)) }
        case .tracks(_, let tracks): for track in tracks.prefix(limit) { add(track.artwork, TrackColumns.artwork) }
        case .detail(_, let tracks, let more):
            for track in tracks.prefix(limit / 2) { add(track.artwork, TrackColumns.artwork) }
            add(more)
        // La foto se ve desde el primer momento: solo hace falta adelantar las filas.
        case .artist(let header, let shelves):
            add(header.highlights?.release?.card.artwork, ArtistHighlightsLayout.releaseSide)
            for track in header.highlights?.songs ?? [] { add(track.artwork, ArtistHighlightsLayout.songSide) }
            add(shelves)
        case .placeholder: break
        }
        return requests
    }
}

struct ShelvesPage: View {
    let title: String
    let shelves: [Shelf]
    let page: PageModel

    var body: some View {
        PageScrollView(page: page) {
            LazyVStack(alignment: .leading, spacing: 26) {
                PageTitle(title: title).padding(.bottom, -6)
                ForEach(uniqueItems(shelves)) { ShelfView(shelf: $0.value, page: page) }
            }
        }
    }
}

struct GridPage: View {
    let title: String
    let cards: [MediaCard]
    let page: PageModel

    @Environment(\.pageLayout) private var layout
    @FocusState private var focusedItem: String?

    var body: some View {
        let items = uniqueItems(cards)
        ScrollViewReader { reader in
            PageScrollView(page: page) {
                VStack(alignment: .leading, spacing: 18) {
                    PageTitle(title: title)
                    LazyVGrid(columns: layout.gridColumns, alignment: .leading, spacing: 22) {
                        ForEach(items) { item in
                            MediaCardView(card: item.value, side: layout.cardSide).focused($focusedItem, equals: item.id)
                        }
                    }
                    .padding(.horizontal, PageLayout.margin)
                    if cards.isEmpty {
                        ContentUnavailableView(L10n.emptyPage.text, systemImage: "music.note").frame(maxWidth: .infinity, minHeight: 300)
                    }
                }
            }
            // Con el teclado en una tarjeta, las flechas recorren la rejilla.
            .onMoveCommand { direction in
                guard let index = items.firstIndex(where: { $0.id == focusedItem }),
                      let target = KeyboardStep.target(from: index, direction, columns: layout.columns, count: items.count) else { return }
                reader.scrollTo(items[target].id)
                Task { focusedItem = items[target].id }
            }
        }
    }
}

extension PageLayout {
    var gridColumns: [GridItem] {
        Array(repeating: GridItem(.fixed(cardSide), spacing: gridSpacing, alignment: .topLeading), count: columns)
    }
}

struct TracksPage: View {
    let title: String
    let tracks: [TrackRow]
    let page: PageModel

    @Environment(\.pageLayout) private var layout
    @Environment(\.textScale) private var textScale

    var body: some View {
        let _ = BodyCount.add("TracksPage")
        let style = TrackRowStyle.songs(tracks, isWide: layout.isWide, width: layout.width, textScale: textScale)
        let items = uniqueItems(tracks)
        ScrollViewReader { reader in
            PageScrollView(page: page) {
                VStack(alignment: .leading, spacing: 0) {
                    PageTitle(title: title).padding(.bottom, 14)
                    TrackColumnHeader(style: style)
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            TrackRowView(track: item.value, index: item.index, style: style, page: page, isLast: item.index == items.count - 1)
                        }
                    }
                }
            }
            .modifier(TrackKeyboard(page: page) { reader.scrollTo(items[$0].id) })
        }
    }
}

struct PlaceholderPage: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: title)
            ContentUnavailableView {
                Label { Text(verbatim: message).prestoFont(.title3) } icon: { Image(systemName: "hammer") }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct PageErrorView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label { Text(verbatim: L10n.loadFailed.text).prestoFont(.unavailable) } icon: { Image(systemName: "wifi.exclamationmark") }
        } description: {
            Text(verbatim: message).prestoFont(.unavailable)
        } actions: {
            // La letra va en el texto: a la de un botón del sistema no le llega la de fuera.
            Button(action: retry) { Text(verbatim: L10n.retry.text).prestoFont(.body) }
        }
    }
}

/// Aviso discreto: la actualización ha fallado y se ve lo guardado.
private struct StaleNotice: View {
    var body: some View {
        Label { Text(verbatim: L10n.showingSaved.text) } icon: { Image(systemName: "wifi.exclamationmark") }
            .prestoFont(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: .capsule)
            .padding(.top, 4)
            .onAppear { Announcer.post(L10n.showingSaved.text) }
    }
}
