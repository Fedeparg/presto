import SwiftUI

/// Lo que la página que se ve pone en la barra de herramientas, como en Música: ordenar la lista, compartir y
/// «…». El campo de buscar en ella es `PageFindField`.
///
/// Con la letra a pantalla completa no hay nada: la página está debajo.
struct PageToolbar: ToolbarContent {
    let root: RootModel

    var body: some ToolbarContent {
        if !root.nowPlaying.removesPageButtons, let page = root.toolbarPage {
            // Es de toda la biblioteca, así que va en la página que la enseña entera.
            if page.route == .librarySongs, let play = root.player?.actions.playLibraryMix {
                ToolbarItem(placement: .primaryAction) { LibraryMixButton(play: play) }
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
            // El de una playlist va en las cabeceras de sus columnas y en el menú Visualización.
            if page.abilities.memory != nil {
                ToolbarItem(placement: .primaryAction) { PageSortButton(page: page) }
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
            if let card = page.card {
                ToolbarItemGroup(placement: .primaryAction) {
                    PageShareButton(card: card, root: root)
                    PageMoreButton(card: card, root: root)
                }
            }
        }
    }
}

extension PageModel {
    /// Lo que enseña la página, como en una tarjeta suya: un álbum, una playlist o un artista. `nil` si es una
    /// lista de cosas, o si aún no ha llegado.
    var card: MediaCard? {
        switch state.content {
        case .detail(let header, let tracks, _): return header.card(for: route, tracks: tracks)
        case .artist(let header, _): return MediaCard(id: header.id ?? route.name, title: header.name, artwork: header.artwork, shape: .circle, route: route)
        case .libraryArtist(let artist): return artist.card
        case .grid(let title, _): return route.isArtist ? MediaCard(id: route.name, title: title, shape: .circle, route: route) : nil
        default: return nil
        }
    }
}

/// La misma orden que en el menú Controles, para quien no conozca el atajo.
private struct LibraryMixButton: View {
    let play: @MainActor () -> Void

    var body: some View {
        Button(action: play) { Label(L10n.libraryMix.text, systemImage: "wand.and.stars") }
            .help(L10n.libraryMixHelp.text)
    }
}

/// Compartir la dirección de la página en Apple Music. Lo que no está en el catálogo no la tiene.
private struct PageShareButton: View {
    let card: MediaCard
    let root: RootModel

    var body: some View {
        if let address = root.source.links(of: .card(card)).address {
            ShareLink(item: address, subject: Text(verbatim: card.title)) { Label(L10n.share.text, systemImage: "square.and.arrow.up") }
                .help(L10n.share.text)
        }
    }
}

/// El mismo menú que el «…» de la cabecera, que al bajar por la lista deja de verse.
///
/// Sus órdenes llegan un momento después que el botón. El sistema las construye todas aunque nadie lo abra: hechas
/// mientras coloca la barra, la app se quedaba parada más de 100 ms justo cuando el álbum acababa de verse. Con la
/// barra ya puesta cuestan mucho menos (`docs/fases/fase-10-fluidez.md`).
///
/// Abierto antes de tenerlas saldría vacío, y ya no se rellena. Por eso no se espera si se puede ir a abrir: con el
/// ratón encima, con el teclado en él o si lo que lo abre no avisa antes.
struct PageMoreButton: View {
    let card: MediaCard
    let root: RootModel
    /// Más de lo que tarda en colocarse la barra. Si ya se está desplazando la página, cuando pare.
    var settle: @MainActor () async -> Void = {
        try? await Task.sleep(for: .milliseconds(300))
        await MotionSettings.shared.settled()
    }
    /// VoiceOver y «Control por botón» lo abren sin pasar por él.
    var opensUnannounced: @MainActor () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.isSwitchControlEnabled }
    /// Donde se mira si el teclado está en la barra: ahí, `@FocusState` no se entera.
    var window: @MainActor () -> NSWindow? = { NSApplication.shared.mainWindow }

    /// De qué página son las órdenes que tiene.
    @State private var filled: MediaCard.ID?
    @State private var isPointed = false

    var body: some View {
        let isFilled = isPointed || filled == card.id || opensUnannounced()
        Menu { if isFilled { LibraryMenuItems(target: .card(card), root: root) } } label: { Label(L10n.more.text, systemImage: "ellipsis") }
            .menuIndicator(.hidden)
            .help(L10n.more.text)
            .onHover { inside in
                isPointed = inside
                filled = card.id
            }
            .task(id: card.id) {
                let keyboard = window()?.observe(\.firstResponder, options: .initial) { [$filled, id = card.id] window, _ in
                    MainActor.assumeIsolated { if window.isKeyboardInToolbar { $filled.wrappedValue = id } }
                }
                defer { keyboard?.invalidate() }
                await settle()
                if !Task.isCancelled { filled = card.id }
            }
    }
}

extension NSWindow {
    /// La barra de herramientas va fuera del contenido.
    fileprivate var isKeyboardInToolbar: Bool {
        guard let view = firstResponder as? NSView, let contentView else { return false }
        return !view.isDescendant(of: contentView)
    }
}

private struct PageSortButton: View {
    let page: PageModel

    var body: some View {
        Menu { SortMenuItems(page: page) } label: { Label(L10n.sortBy.text, systemImage: "line.3.horizontal.decrease") }
            .menuIndicator(.hidden)
            .help(L10n.sortBy.text)
            .accessibilityValue(page.sortDescription)
    }
}

/// Los criterios y el sentido, en el botón de la barra y en el menú Visualización.
struct SortMenuItems: View {
    let page: PageModel

    var body: some View {
        let shown = page.shownSort
        Picker(L10n.sortBy.text, selection: Binding { shown?.field } set: { page.choose($0) }) {
            // Una playlist tiene su propio orden, que no es ninguno de estos.
            if page.abilities.natural == nil { Text(verbatim: L10n.sortPlaylistOrder.text).tag(ListSort.Field?.none) }
            ForEach(page.sortableFields, id: \.self) { field in Text(verbatim: page.title(of: field)).tag(Optional(field)) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        if let shown {
            Picker(L10n.sortBy.text, selection: Binding { shown.isReversed } set: { page.sort(by: ListSort(page.shownSort?.field ?? shown.field, reversed: $0)) }) {
                Text(verbatim: L10n.sortAscending.text).tag(false)
                Text(verbatim: L10n.sortDescending.text).tag(true)
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }
}

extension ListSort.Field {
    var title: L10n {
        switch self {
        case .title: .columnTitle
        case .artist: .columnArtist
        case .album: .columnAlbum
        case .genre: .columnGenre
        case .time: .columnTime
        case .favorite: .columnFavorite
        case .plays: .columnPlays
        }
    }
}

extension PageModel {
    /// Por qué se puede ordenar ahora. Las reproducciones pueden no saberse.
    var sortableFields: [ListSort.Field] { abilities.fields.filter { $0 != .plays || songPlays?.isKnown == true } }

    /// Un criterio del menú. Conserva el sentido, salvo en los que interesa ver antes lo que más tiene.
    func choose(_ field: ListSort.Field?) {
        guard field != shownSort?.field else { return }
        sort(by: field.map { ListSort($0, reversed: $0.startsReversed || (shownSort?.isReversed == true && shownSort?.field.startsReversed == false)) })
    }
}

extension ListSort {
    var direction: L10n { isReversed ? .sortDescending : .sortAscending }
}

extension PageModel {
    /// El orden en el que está la lista, lo haya pedido el usuario o venga así. `nil`: el de la playlist.
    var shownSort: ListSort? { request.sort ?? abilities.natural }

    func title(of field: ListSort.Field) -> String { (route == .libraryArtists ? .sortName : field.title).text }

    /// «Artista, ascendente».
    var sortDescription: String {
        guard let shownSort else { return L10n.sortPlaylistOrder.text }
        return title(of: shownSort.field) + ", " + shownSort.direction.text
    }

    /// Lo que pone el campo cuando está vacío.
    var findPrompt: String {
        switch route {
        case .album: L10n.findInAlbum.text
        case .playlist: L10n.findInPlaylist.text
        default: L10n.findIn.text(route.sectionTitle ?? state.content?.title ?? "")
        }
    }
}

/// El campo de la barra de herramientas para buscar en la lista de la página: es el del sistema (`searchable`).
///
/// Va en una vista vacía, al lado de la página y no alrededor: al ponerlo y quitarlo de una página a otra, o con
/// la letra a pantalla completa, un modificador que la envolviera la montaría de cero.
struct PageFindField: View {
    let root: RootModel

    @FocusState private var isFocused: Bool

    var body: some View {
        if let page = root.toolbarPage, page.abilities.canFilter, !root.nowPlaying.removesPageButtons {
            Color.clear
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .background { FindFieldWidth(prompt: page.findPrompt) }
                .searchable(text: Binding { page.request.filter } set: { page.filter($0) }, placement: .toolbar, prompt: Text(verbatim: page.findPrompt))
                .searchFocused($isFocused)
                // Intro pasa a la lista, con la primera elegida: otra vez, y suena.
                .onSubmit(of: .search) { page.selectFirstFound() }
                .onChange(of: isFocused) { _, isFocused in page.isFilterFocused = isFocused }
                .onChange(of: root.findRequest) { isFocused = true }
                // De una lista a otra el campo es el mismo: el teclado no se queda en él.
                .onChange(of: ObjectIdentifier(page)) { isFocused = false }
                .onDisappear { page.isFilterFocused = false }
        }
    }
}

extension PageModel {
    /// En una lista larga, lo buscado puede no estar todavía: lo que se ve es lo de antes, y se espera.
    func selectFirstFound() {
        guard request.isFiltering else { return }
        guard let listing else { return selectFirst() }
        Task { [weak self, request, touches] in
            await listing.value
            // Mientras tanto se puede haber escrito otra letra o elegido otra cosa.
            if let self, self.request == request, self.touches == touches { selectFirst() }
        }
    }

    private func selectFirst() {
        guard let track = shown?.tracks.first else { return }
        click(0)
        say(TrackSpeech.label(track))
    }
}

/// «Buscar en la página» y «Ordenar por», en la barra de menús: todo lo de la barra de herramientas tiene que
/// estar también ahí.
struct PageMenu: View {
    let root: RootModel?

    var body: some View {
        let page = root.flatMap { $0.isLyricsFullScreen ? nil : $0.page(for: $0.navigation.current) }
        Menu(L10n.sortBy.text) {
            if let page, !page.abilities.fields.isEmpty {
                SortMenuItems(page: page)
            } else {
                // Un submenú se abre siempre: vacío parecería roto. Se ve qué hay, apagado.
                ForEach(ListSort.Field.allCases, id: \.self) { field in Button(field.title.text) {}.disabled(true) }
            }
        }
    }
}

/// ⌥⌘F, «Buscar» en Música: en la lista que se ve. El de todo Apple Music es ⌘F.
struct FindInPageButton: View {
    let root: RootModel?

    var body: some View {
        Button { root?.findInPage() } label: { Label(L10n.findInPage.text, systemImage: "magnifyingglass") }
            .labelStyle(.titleAndIcon)
            .keyboardShortcut("f", modifiers: [.command, .option])
            .disabled(root?.canFindInPage != true)
    }
}

extension RootModel {
    var canFindInPage: Bool { !isLyricsFullScreen && page(for: navigation.current).abilities.canFilter }

    func findInPage() { if canFindInPage { findRequest += 1 } }
}
