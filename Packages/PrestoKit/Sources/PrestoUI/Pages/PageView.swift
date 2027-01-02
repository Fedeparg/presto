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

    var body: some View {
        ZStack {
            if let content = page.shown {
                PageContentView(content: content, page: page)
                    .onAppear { page.contentAppeared() }
                    // Abajo, encima de la cápsula: arriba taparía el título y la carátula.
                    .overlay(alignment: .bottom) { PageNotice(page: page).floats(over: page) }
                    // Entero desde el primer fotograma: lo que se funde es el esqueleto, por encima.
                    .transition(.identity)
            } else if let message = page.state.errorMessage, !page.state.isRefreshing {
                PageErrorView(message: message, fix: page.state.errorFix) { page.reload() }
                    .onAppear { page.errorAppeared() }
            } else if page.wait == .brief {
                Color.clear.transition(.identity).task { await page.keepWaiting() }
            } else {
                PageSkeletonView(route: page.route)
                    .onAppear { page.skeletonAppeared() }
                    .task(id: page.wait) { await page.keepWaiting() }
                    .allowsHitTesting(false)
                    .zIndex(1)
                    .transition(page.wait == .long ? Motion.fade : .identity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension PageContent {
    public var title: String {
        switch self {
        case .shelves(let title, _), .grid(let title, _), .tracks(let title, _), .placeholder(let title, _, _): title
        case .detail(let header, _, _): header.title
        case .artist(let header, _): header.name
        case .libraryArtist(let artist): artist.card.title
        case .concert(let concert): concert.title
        }
    }
}

private struct PageContentView: View {
    let content: PageContent
    let page: PageModel

    @Environment(\.pageLayout) private var layout
    @Environment(\.textScale) private var textScale
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Group {
            switch content {
            case .shelves(let title, let shelves): ShelvesPage(title: title, shelves: shelves, page: page)
            case .grid(let title, let cards) where page.route == .libraryArtists: LibraryArtistsPage(title: title, cards: cards, page: page)
            case .grid(let title, let cards): GridPage(title: title, cards: cards, page: page)
            case .tracks(let title, let tracks) where page.route == .librarySongs: SongsPage(title: title, tracks: tracks, page: page)
            case .tracks(let title, let tracks): TracksPage(title: title, tracks: tracks, page: page)
            case .detail(let header, let tracks, let more): DetailPage(header: header, tracks: tracks, more: more, page: page)
            case .artist(let header, let shelves): ArtistPage(header: header, shelves: shelves, page: page)
            case .libraryArtist(let artist): LibraryArtistPage(artist: artist, page: page)
            case .concert(let concert): ConcertPage(concert: concert, page: page)
            case .placeholder(let title, let message, let symbol): PlaceholderPage(title: title, message: message, symbol: symbol)
            }
        }
        .modifier(ArtworkPrefetch(version: page.contentVersion, side: ArtworkForecast.gridSide(of: page.route, layout: layout, textScale: textScale), run: prefetchArtwork))
    }

    /// Cuando la página ya está quieta, baja al disco lo que aparecerá con el primer scroll.
    private func prefetchArtwork() async {
        try? await Task.sleep(for: .milliseconds(400))
        await PageResizing.shared.settled()
        guard !Task.isCancelled else { return }
        let requests = ArtworkForecast.requests(for: content, of: page.route, layout: layout, textScale: textScale, scale: displayScale)
        guard !requests.isEmpty else { return }
        let prefetcher = ArtworkPrefetcher()
        prefetcher.start(requests)
        // Se mantiene hasta que se sale de la página o cambia el contenido.
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        prefetcher.stop()
    }
}

/// Only while the page is seen: one that is kept mounted does not take the network from it.
private struct ArtworkPrefetch: ViewModifier {
    let version: Int, side: CGFloat
    let run: () async -> Void

    @Environment(\.isPageShown) private var isPageShown

    private struct Key: Hashable { let version: Int, side: CGFloat, isPageShown: Bool }

    func body(content: Content) -> some View {
        content.task(id: Key(version: version, side: side, isPageShown: isPageShown)) { if isPageShown { await run() } }
    }
}

/// Qué carátulas conviene tener en disco antes de que hagan falta.
enum ArtworkForecast {
    static let limit = 120

    /// Lo que mide la imagen que se pide para cada elemento de una rejilla. Con otra medida es otra dirección: se bajaría una que
    /// no se enseña. Los artistas de la biblioteca van en una lista, con la foto pequeña, si caben las dos columnas.
    static func gridSide(of route: Route, layout: PageLayout, textScale: CGFloat) -> CGFloat {
        let isList = route == .libraryArtists && LibraryArtistsLayout.listWidth(in: layout.width, textScale: textScale) != nil
        return isList ? LibraryArtistsLayout.avatar : ArtworkStep.size(layout.cardSide)
    }

    static func requests(for content: PageContent, of route: Route, layout: PageLayout, textScale: CGFloat, scale: CGFloat) -> [ArtworkRequest] {
        var requests: [ArtworkRequest] = []
        func add(_ artwork: ArtworkSpec?, _ size: CGSize) {
            guard requests.count < limit, let request = ArtworkRequest(artwork, size: size, scale: scale) else { return }
            requests.append(request)
        }
        func add(_ artwork: ArtworkSpec?, _ side: CGFloat) { add(artwork, CGSize(width: side, height: side)) }
        func add(_ shelves: [Shelf]) {
            // Lo que se ve de cada fila y una pantalla más hacia la derecha.
            for shelf in shelves where shelf.style == .cards || shelf.style == .concerts {
                let isOfVideos = shelf.isOfVideos, side = ArtworkStep.size(isOfVideos ? layout.videoWidth : layout.cardSide)
                for card in shelf.items.prefix(layout.columns * 2) { add(card.artwork, (isOfVideos ? .wide : MediaCard.Shape.square).size(width: side)) }
            }
        }
        switch content {
        case .shelves(_, let shelves): add(shelves)
        case .grid(_, let cards):
            let side = gridSide(of: route, layout: layout, textScale: textScale)
            let isOfVideos = cards.areVideos
            for card in cards.prefix(limit) { add(card.artwork, (isOfVideos ? card : card.inMixedRow).shape.size(width: side)) }
        // Canciones no las enseña.
        case .tracks where route == .librarySongs: break
        case .tracks(_, let tracks): for track in tracks.prefix(limit) { add(track.artwork, TrackColumns.artwork) }
        case .detail(_, let tracks, let more):
            for track in tracks.prefix(limit / 2) { add(track.artwork, TrackColumns.artwork) }
            add(more)
        // La foto se ve desde el primer momento: solo hace falta adelantar las filas.
        case .artist(let header, let shelves):
            add(header.highlights?.release?.card.artwork, ArtistHighlightsLayout.releaseSide)
            for track in header.highlights?.songs ?? [] { add(track.artwork, ArtistHighlightsLayout.songSide) }
            add(shelves)
        case .libraryArtist(let artist): for album in artist.albums.prefix(limit) { add(album.card.artwork, LibraryArtistPage.coverSide) }
        case .concert, .placeholder: break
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
                if page.route == .search { LandingRecents(page: page) }
                ForEach(uniqueItems(shelves)) { ShelfView(shelf: $0.value, page: page).preparesNext(after: $0.index, in: shelves) }
                if shelves.isEmpty { EmptyListNotice(page: page) }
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
    @State private var place = GridPlace()

    var body: some View {
        let items = uniqueItems(cards), isOfVideos = cards.areVideos
        let shown = { (card: MediaCard) in isOfVideos ? card : card.inMixedRow }
        ScrollViewReader { reader in
            PageScrollView(page: page) {
                VStack(alignment: .leading, spacing: 18) {
                    PageTitle(title: title).id(ListTop.id)
                    CardGrid(items: items, columns: layout.columns, spacing: layout.gridSpacing, place: place, upcoming: CaptionPainter.shared.prepare, sketch: { cards in
                        CardRowSketch.canDraw(cards) ? CardRowSketch(cards: cards.map(shown), side: layout.cardSide, spacing: layout.gridSpacing) : nil
                    }) { item in
                        GridCard(card: shown(item.value), side: layout.cardSide)
                            .focused($focusedItem, equals: item.id)
                            .modifier(CardFavoriteLoad(card: item.value, index: item.index, cards: cards))
                    }
                    .padding(.horizontal, PageLayout.margin)
                    if cards.isEmpty { EmptyListNotice(page: page) }
                }
            }
            // Con el teclado en una tarjeta, las flechas recorren la rejilla.
            .onMoveCommand { direction in
                guard let index = items.firstIndex(where: { $0.id == focusedItem }),
                      let target = KeyboardStep.target(from: index, direction, columns: layout.columns, count: items.count) else { return }
                reader.scrollTo(CardRow.holding(target, of: items, columns: layout.columns))
                Task { focusedItem = items[target].id }
            }
            .onChange(of: focusedItem) { _, card in place.set(focused: card, columns: layout.columns) }
            .onChange(of: layout.columns) { old, columns in keepPlace(of: items, from: old, to: columns, reader: reader) }
            .modifier(ArrangementReveal(page: page, reader: reader) { _ -> String? in nil })
        }
    }

    /// Con otras columnas se sigue viendo lo mismo, y el teclado no se va de su tarjeta.
    private func keepPlace(of items: [UniqueItem<MediaCard>], from old: Int, to columns: Int, reader: ScrollViewProxy) {
        let focused = place.focused.flatMap { id in items.firstIndex { $0.id == id } }
        let isNear = place.isReturning || focused.map { place.isMounted(CardRow.holding($0, of: items, columns: old)) } == true
        // Arriba del todo ya se está.
        if let index = place.first(of: items, columns: old), index > 0 {
            if index < columns { reader.scrollTo(ListTop.id, anchor: .top) } else { reader.scrollTo(CardRow.holding(index, of: items, columns: columns), anchor: .top) }
        }
        // Si se había quedado lejos, no se va a buscarla.
        guard let focused, isNear else { return place.giveBack(nil) }
        let id = items[focused].id, row = CardRow.holding(focused, of: items, columns: columns)
        place.giveBack {
            // Su tarjeta se monta de nuevo en otra fila, que con menos columnas puede haber quedado más abajo.
            reader.scrollTo(row)
            var isBack = false
            for _ in 0..<40 {
                if !isBack, place.isSeen(row) {
                    // Puede seguir apuntada la de antes, que ya no está: sin soltarla, pedir la misma no hace nada.
                    focusedItem = nil
                    await Task.yield()
                    isBack = true
                }
                // Mientras la de antes se va, el sistema suelta el teclado más de una vez.
                if isBack, focusedItem == nil { focusedItem = id }
                try? await Task.sleep(for: .milliseconds(20))
                if Task.isCancelled || (focusedItem ?? id) != id { return }
            }
        }
    }
}

private struct GridCard: View {
    let card: MediaCard
    let side: CGFloat

    var body: some View {
        if let concert = card.concert { ConcertCardView(card: card, concert: concert, side: side) } else { MediaCardView(card: card, side: side) }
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

    @Environment(\.pageBreakpoints) private var breakpoints
    @Environment(\.textScale) private var textScale

    var body: some View {
        let _ = BodyCount.add("TracksPage")
        let style = TrackRowStyle.songs(page.state.content?.tracks ?? tracks, isWide: breakpoints.isWide, showsTime: breakpoints.showsTime, textScale: textScale)
        let items = uniqueItems(tracks)
        ScrollViewReader { reader in
            PageScrollView(page: page) {
                VStack(alignment: .leading, spacing: 0) {
                    PageTitle(title: title).padding(.bottom, 14).id(ListTop.id)
                    if tracks.isEmpty { EmptyListNotice(page: page) } else { TrackColumnHeader(style: style, page: page) }
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            TrackRowView(track: item.value, index: item.index, style: style, page: page, isLast: item.index == items.count - 1)
                        }
                    }
                }
            }
            .modifier(TrackKeyboard(page: page) { reader.scrollTo(items[$0].id) })
            .modifier(TrackReveal(page: page) { if items.indices.contains($0) { reader.scrollTo(items[$0].id) } })
            .modifier(ArrangementReveal(page: page, reader: reader) { items.indices.contains($0) ? items[$0].id : nil })
        }
    }
}

struct PlaceholderPage: View {
    let title: String
    let message: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: title)
            ContentUnavailableView {
                Label { Text(verbatim: message).prestoFont(.title3) } icon: { Image(systemName: symbol) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct PageErrorView: View {
    let message: String
    var fix: PageErrorFix?
    let retry: () -> Void

    @Environment(\.openSettings) private var openSettings
    @Environment(\.openURL) private var openURL

    var body: some View {
        ContentUnavailableView {
            Label { Text(verbatim: L10n.loadFailed.text).prestoFont(.unavailable) } icon: { Image(systemName: fix == nil ? "wifi.exclamationmark" : "person.crop.circle.badge.exclamationmark") }
        } description: {
            Text(verbatim: message).prestoFont(.unavailable)
        } actions: {
            // La letra va en el texto: a la de un botón del sistema no le llega la de fuera.
            // Reintentar sigue ahí para cuando ya se haya arreglado.
            if let fix {
                Button { open(fix) } label: { Text(verbatim: fix.title.text).prestoFont(.body) }.buttonStyle(.borderedProminent)
            }
            Button(action: retry) { Text(verbatim: L10n.retry.text).prestoFont(.body) }
        }
        .centeredAbovePlayer()
    }

    private func open(_ fix: PageErrorFix) {
        if let address = fix.address { return openURL(address) }
        if let instead = UIAutomation.openSettings { instead() } else { openSettings() }
    }
}

extension View {
    /// Un aviso que ocupa la página: centrado en lo que deja libre la cápsula del reproductor y, si
    /// con el texto ampliado no cabe, desplazable.
    func centeredAbovePlayer() -> some View { modifier(CenteredAbovePlayer()) }
}

private struct CenteredAbovePlayer: ViewModifier {
    @PlayerClearance private var playerClearance

    func body(content: Content) -> some View {
        GeometryReader { proxy in
            ScrollView(.vertical) {
                content.frame(maxWidth: .infinity, minHeight: max(0, proxy.size.height - playerClearance))
            }
            .contentMargins(.bottom, playerClearance, for: .scrollContent)
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// Avisos discretos sobre lo que se ve: se está actualizando porque lo ha pedido el usuario, o no se
/// ha podido y es lo guardado.
struct PageNotice: View {
    let page: PageModel

    /// Lo que tarda la recarga en merecer un aviso: casi todas acaban antes.
    private static let patience = Duration.milliseconds(400)

    @PlayerClearance private var playerClearance

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSlow = false

    var body: some View {
        let isUpdating = page.isReloading && isSlow, isStale = page.state.errorMessage != nil
        ZStack {
            if isStale {
                NoticeLabel(text: L10n.showingSaved.text, retry: page.reload) { Image(systemName: "wifi.exclamationmark") }
                    .transition(.notice(from: .bottom, reduceMotion: reduceMotion))
            } else if isUpdating {
                NoticeLabel(text: L10n.updating.text) { ProgressView().controlSize(.small) }
                    .transition(.notice(from: .bottom, reduceMotion: reduceMotion))
            }
        }
        .animation(Motion.appear, value: isStale)
        .animation(Motion.appear, value: isUpdating)
        .padding(.bottom, playerClearance)
        .task(id: page.isReloading) {
            isSlow = false
            guard page.isReloading else { return }
            try? await Task.sleep(for: Self.patience)
            isSlow = !Task.isCancelled
        }
    }
}

private struct NoticeLabel<Icon: View>: View {
    let text: String
    /// Vuelve a intentarlo. `nil`: solo informa.
    var retry: (() -> Void)?
    @ViewBuilder let icon: Icon

    @Environment(\.isOnTintedGlass) private var isOnTintedGlass

    var body: some View {
        HStack(spacing: 10) {
            Label { Text(verbatim: text) } icon: { icon }.accessibilityElement(children: .combine)
            if let retry { Button(L10n.retry.text, action: retry).buttonStyle(.plain).foregroundStyle(isOnTintedGlass ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.accentColor)) }
        }
            .prestoFont(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            // El cristal de todo lo que flota sobre la página, y el texto principal: el secundario no se leía
            // encima de las filas.
            .floatingGlass(.capsule)
            .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
            .padding(.horizontal, 12)
            .accessibilityElement(children: .contain)
            .onAppear { Announcer.post(text) }
    }
}
