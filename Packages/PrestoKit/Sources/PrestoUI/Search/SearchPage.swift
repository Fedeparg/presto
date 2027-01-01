import SwiftUI

/// La página Buscar: el título donde en las demás, el campo y, debajo, las categorías, lo que se ofrece
/// mientras se escribe o los resultados. El título y el campo se quedan siempre a la vista.
struct SearchPage: View {
    let landing: PageModel
    let search: SearchModel

    @Environment(RootModel.self) private var root
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        let _ = BodyCount.add("SearchPage")
        VStack(spacing: 0) {
            PageTitle(title: L10n.search.text).frame(maxWidth: .infinity, alignment: .leading)
            SearchHeader(search: search, isFocused: $isFieldFocused)
                .padding(.horizontal, PageLayout.margin)
                .padding(.top, 10)
                .padding(.bottom, 16)
            ZStack {
                // La lista de mientras se escribe está montada desde el principio: así la primera
                // letra solo crea filas, no la vista entera.
                SearchTypingView(search: search)
                    .modifier(SearchLayer(isShown: search.mode == .typing, isTyping: search.mode == .typing))
                if search.isLibraryOnly {
                    if search.mode == .landing { LibraryLandingView().overlay(alignment: .top) { LandingRecents(page: landing) } }
                } else {
                    PageStateView(page: landing)
                        .environment(\.hidesPageTitle, true)
                        // Sin las categorías, porque llegan o porque no hay red, lo reciente ya está y se puede pulsar.
                        .overlay(alignment: .top) { if landing.shown == nil { LandingRecents(page: landing) } }
                        .modifier(SearchLayer(isShown: search.mode == .landing, isTyping: search.mode == .typing))
                }
                switch search.mode {
                case .landing, .typing: EmptyView()
                case .results:
                    if let page = search.resultsPage {
                        SearchResultsView(search: search, page: page).id(ObjectIdentifier(page))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onAppear {
            // Las categorías avisan solas de que se han pintado; con texto escrito o en la biblioteca no están.
            if search.mode != .landing || search.isLibraryOnly { landing.contentAppeared() }
            // Al volver atrás a unos resultados no se roba el teclado: el espacio sigue pausando.
            if case .results = search.mode, search.handledFocusRequest == search.focusRequest { return }
            focusField()
        }
        .onChange(of: search.focusRequest) { focusField() }
        // Tapado por la letra a pantalla completa, el campo no puede quedarse con el teclado: Esc
        // borraría lo buscado en vez de cerrarla y el espacio no pausaría.
        .onChange(of: root.isLyricsFullScreen) { _, isCovered in
            if isCovered { isFieldFocused = false }
        }
        .modifier(SearchAnnouncements(search: search))
        .modifier(SearchFreshness(search: search, revision: root.source.libraryRevision))
    }

    private func focusField() {
        search.handledFocusRequest = search.focusRequest
        // Al recibir el foco, el campo selecciona lo que ya tiene escrito. Si estaba en él, se
        // suelta antes para que ⌘F lo seleccione otra vez.
        if isFieldFocused { isFieldFocused = false }
        // En la misma pasada en que aparece, el campo aún no puede recibir el foco.
        Task { isFieldFocused = true }
    }
}

/// Una de las capas que están siempre montadas, una encima de otra: la que no toca, ni se ve, ni se pulsa, ni se lee.
struct SearchLayer: ViewModifier {
    let isShown: Bool
    let isTyping: Bool

    func body(content: Content) -> some View {
        content
            // Lo que sale al escribir se ve con la letra; el fundido es para dejar de verlo.
            .animation(isTyping ? nil : Motion.replace) { $0.opacity(isShown ? 1 : 0) }
            .allowsHitTesting(isShown)
            // Transparente no es lo mismo que quitada: sin esto, el tabulador se paraba en lo que no se ve.
            .disabled(!isShown)
            .accessibilityHidden(!isShown)
    }
}

/// Lo que con VoiceOver no se sabría. Va aparte para no volver a evaluar la página con cada letra.
private struct SearchAnnouncements: ViewModifier {
    let search: SearchModel

    func body(content: Content) -> some View {
        content
            // Las flechas mueven la selección sin sacar el teclado del campo.
            .onChange(of: search.selectedTitle) { _, title in
                if let title { Announcer.post(title) }
            }
            .onChange(of: Outcome(scope: search.scopeAnnouncement, isEmpty: search.hasNoResults, answer: search.catalogAnswer)) { old, new in
                // El anuncio del ámbito ya dice si no hay nada, y cuánto hay.
                if let scope = new.scope {
                    Announcer.post(scope)
                    search.scopeAnnounced()
                } else if new.isEmpty, !old.isEmpty {
                    Announcer.post(L10n.searchNoResults.text(search.text))
                } else if let answer = new.answer, answer != old.answer, let summary = search.resultSummary {
                    // Tardan lo que tarde la red: sin esto, tras Intro no se oía nada.
                    Announcer.post(summary)
                }
            }
    }

    private struct Outcome: Equatable {
        let scope: String?
        let isEmpty: Bool
        let answer: SearchModel.CatalogAnswer?
    }
}

/// Lo encontrado en la biblioteca es una foto de cuando se buscó: se vuelve a buscar si la biblioteca cambia con
/// la página a la vista y, si ha cambiado mientras no se veía, al volver a ella. Va aparte para no evaluar la
/// página con cada cambio.
private struct SearchFreshness: ViewModifier {
    let search: SearchModel
    let revision: LibraryRevision?

    func body(content: Content) -> some View {
        content
            .onAppear { search.refreshLibrary() }
            .onChange(of: revision?.value) { search.refreshLibrary() }
    }
}

/// El campo y, a su derecha como en Música, dónde se busca. En una ventana estrecha, debajo. El campo no se estira
/// con la página: mide lo que hace falta para lo que se escribe en él.
private struct SearchHeader: View {
    static let fieldWidth: CGFloat = 480

    let search: SearchModel
    var isFocused: FocusState<Bool>.Binding

    @Environment(\.pageLayout) private var layout
    @Environment(\.textScale) private var textScale

    var body: some View {
        let isStacked = layout.width < 620 * textScale
        let arrangement = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 14))
        arrangement {
            SearchField(search: search, isFocused: isFocused).frame(maxWidth: Self.fieldWidth * textScale)
            ScopePicker(scope: Binding { search.scope } set: { search.setScope($0) }, room: layout.width - 2 * PageLayout.margin)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Dónde se busca. Si los dos nombres no caben a lo ancho, un menú, que solo enseña el elegido.
struct ScopePicker: View {
    @Binding var scope: SearchScope
    /// Lo que hay a lo ancho.
    let room: CGFloat

    @Environment(\.textScale) private var textScale
    /// La del control de al lado.
    private var menuHeight: CGFloat { textScale > 1.25 ? 36 : 28 }

    var body: some View {
        // Con `ViewThatFits` se volvían a medir los dos con cada letra que se escribe: 2 ms de los 13 de una tecla.
        if ScopeSegments.width(textScale: textScale) <= room {
            ScopeSegments(scope: $scope, textScale: textScale).fixedSize().controlSize(ScopeSegments.size(textScale: textScale))
        } else {
            Menu {
                Picker(L10n.searchScope.text, selection: $scope) {
                    ForEach(SearchScope.allCases, id: \.self) { Text(verbatim: $0.title.text) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 6) {
                    Text(verbatim: scope.title.text).lineLimit(1).minimumScaleFactor(0.8)
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small).foregroundStyle(.secondary)
                }
                .prestoFont(.body)
                .padding(.horizontal, 14)
                .frame(height: menuHeight)
                .background(.quaternary.opacity(0.7), in: .capsule)
                .contentShape(.capsule)
            }
            // Con el borde del sistema tampoco haría caso de la letra.
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .accessibilityLabel(L10n.searchScope.text)
            .accessibilityValue(scope.title.text)
        }
    }
}

/// El control segmentado del sistema. Es el mismo que pone `Picker` con `.segmented`, que no hace caso de la
/// letra que se le pida: con el texto al 200 %, los nombres se quedaban a 13 puntos.
private struct ScopeSegments: NSViewRepresentable {
    @Binding var scope: SearchScope
    let textScale: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func size(textScale: CGFloat) -> ControlSize { textScale > 1.25 ? .extraLarge : .large }

    private static var widths: [CGFloat: CGFloat] = [:]
    /// Lo que ocupa con ese tamaño de texto.
    static func width(textScale: CGFloat) -> CGFloat {
        if let width = widths[textScale] { return width }
        let control = control(textScale: textScale)
        control.controlSize = textScale > 1.25 ? .extraLarge : .large
        widths[textScale] = control.intrinsicContentSize.width
        return control.intrinsicContentSize.width
    }

    private static func control(textScale: CGFloat) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: SearchScope.allCases.map(\.title.text), trackingMode: .selectOne, target: nil, action: nil)
        control.font = font(textScale: textScale)
        return control
    }

    private static func font(textScale: CGFloat) -> NSFont { .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize * textScale) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = Self.control(textScale: textScale)
        control.target = context.coordinator
        control.action = #selector(Coordinator.choose)
        // Lo que lee VoiceOver es la celda.
        control.cell?.setAccessibilityLabel(L10n.searchScope.text)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.choice = $scope
        control.selectedSegment = SearchScope.allCases.firstIndex(of: scope) ?? 0
        control.font = Self.font(textScale: textScale)
    }

    @MainActor
    final class Coordinator: NSObject {
        var choice: Binding<SearchScope>?

        @objc func choose(_ control: NSSegmentedControl) { choice?.wrappedValue = SearchScope.allCases[control.selectedSegment] }
    }
}

private struct SearchField: View {
    let search: SearchModel
    var isFocused: FocusState<Bool>.Binding
    @TextScaled private var height = 32

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(search.scope.prompt.text, text: Binding { search.text } set: { search.setText($0) }, prompt: Text(verbatim: ""))
                .textFieldStyle(.plain)
                // Con el cursor en el campo, el sistema corta su texto de ayuda a media letra en vez de
                // acortarlo.
                .accessibilityLabel(search.scope.prompt.text)
                .background(alignment: .leading) {
                    if search.text.isEmpty {
                        Text(verbatim: search.scope.prompt.text).lineLimit(1).foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                }
                .focused(isFocused)
                .onSubmit {
                    search.submit()
                    // Intro suelta el campo; con algo abierto en la lista, sigue haciendo falta.
                    isFocused.wrappedValue = true
                }
                .onKeyPress(.downArrow) { search.move(1) ? .handled : .ignored }
                .onKeyPress(.upArrow) { search.move(-1) ? .handled : .ignored }
                .onKeyPress(.escape) { escape() }
                .onExitCommand { _ = escape() }
                .onChange(of: isFocused.wrappedValue, initial: true) { search.isFieldFocused = isFocused.wrappedValue }
                .onDisappear { search.isFieldFocused = false }
            if !search.text.isEmpty {
                Button {
                    search.setText("")
                    isFocused.wrappedValue = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.searchClear.text)
            }
        }
        .prestoFont(.title3)
        .padding(.horizontal, 12)
        .frame(height: height)
        .background(.quaternary.opacity(0.7), in: .capsule)
        .overlay { Capsule().strokeBorder(isFocused.wrappedValue ? AnyShapeStyle(Color.accentColor.opacity(0.7)) : AnyShapeStyle(.separator), lineWidth: isFocused.wrappedValue ? 2 : 0.5) }
    }

    private func escape() -> KeyPress.Result {
        if !search.escape() { isFocused.wrappedValue = false }
        return .handled
    }
}

// MARK: Mientras se escribe

/// Las sugerencias del catálogo o lo encontrado en la biblioteca, según el ámbito.
private struct SearchTypingView: View {
    let search: SearchModel

    @PlayerClearance private var playerClearance

    @Environment(RootModel.self) private var root

    var body: some View {
        ZStack {
            list
            if search.hasNoResults { NoResultsView(text: search.text) }
        }
    }

    /// Las filas se identifican por su posición: al escribir se cambia lo que enseñan en vez de
    /// crear otras, que cuesta varias veces más.
    private var list: some View {
        ScrollViewReader { reader in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 2) {
                    switch search.scope {
                    case .appleMusic: suggestions
                    case .library: library
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PageLayout.margin - 8)
            }
            .contentMargins(.bottom, playerClearance, for: .scrollContent)
            .onChange(of: search.selection) { _, new in
                if let new { reader.scrollTo(new) }
            }
        }
    }

    @ViewBuilder private var suggestions: some View {
        let suggestions = search.shownSuggestions, selection = search.selection
        if !suggestions.isEmpty || search.suggestionsFailed {
            SearchGroupTitle(title: L10n.searchSuggestions.text)
        }
        if search.suggestionsFailed {
            Label { Text(verbatim: L10n.searchSuggestionsFailed.text) } icon: { Image(systemName: "wifi.exclamationmark") }
                .prestoFont(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.top, 6)
        }
        ForEach(Array(suggestions.enumerated()), id: \.offset) { index, suggestion in
            row(.suggestion(suggestion), index: index, selection: selection)
        }
    }

    @ViewBuilder private var library: some View {
        let songs = search.typingLibrarySongs, groups = search.libraryGroups, selection = search.selection
        let shown = SearchModel.typingCards
        // Posición del primer elemento de cada grupo en el orden de las flechas.
        let starts = groups.reduce(into: [songs.count]) { $0.append($0[$0.count - 1] + min($1.cards.count, shown)) }
        if !songs.isEmpty {
            SearchGroupTitle(title: L10n.songs.text, seeAll: search.library.songs.count > songs.count ? search.library.songsRoute : nil, open: root.open)
            ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                row(.librarySong(song), index: index, selection: selection)
            }
        }
        ForEach(Array(groups.enumerated()), id: \.offset) { position, group in
            SearchGroupTitle(title: group.kind.text, seeAll: group.seeAll(ifMoreThan: shown), open: root.open)
            ForEach(Array(group.cards.prefix(shown).enumerated()), id: \.offset) { index, card in
                row(.libraryCard(card), index: starts[position] + index, selection: selection)
            }
        }
    }

    private func row(_ item: SearchModel.Item, index: Int, selection: Int?) -> some View {
        SearchRow(item: item, isSelected: index == selection, target: item.target(in: search.library.songsRoute), root: root) { search.activate(item) }
            .id(index)
    }
}

/// Una línea de la lista que se ve mientras se escribe.
private struct SearchRow: View {
    let item: SearchModel.Item
    let isSelected: Bool
    /// Sobre qué es el menú. `nil` en un término: solo se puede buscar.
    let target: LibraryTarget?
    let root: RootModel
    let action: () -> Void

    @Environment(\.textScale) private var textScale
    @TextScaled private var termHeight = 28
    @TextScaled private var height = 42

    var body: some View {
        HStack(spacing: 10) {
            leading
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(verbatim: title)
                    if isExplicit { ExplicitBadge() }
                }
                if let subtitle {
                    Text(verbatim: subtitle).prestoFont(.subheadline).foregroundStyle(RowInk.detail)
                }
            }
            Spacer(minLength: 0)
        }
        .prestoFont(.body)
        .prestoLineLimit(1)
        .foregroundStyle(RowInk.main)
        .environment(\.isRowSelected, isSelected)
        .padding(.horizontal, 8)
        .padding(.vertical, textScale == 1 ? 0 : 4)
        .frame(minHeight: isTerm ? termHeight : height)
        .background {
            if isSelected { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(SelectionInk.fill) }
        }
        .contentShape(Rectangle())
        // Un gesto y no un botón: crear la fila cuesta bastante menos, y se crean al teclear.
        .onTapGesture(perform: action)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, action)
        .modifier(SearchRowMenu(target: target, isSelected: isSelected, root: root))
    }

    private var isTerm: Bool { if case .suggestion(.term) = item { true } else { false } }

    private var card: MediaCard? { item.card }

    private var title: String {
        item.title
    }

    private var subtitle: String? {
        item.subtitle
    }

    private var isExplicit: Bool {
        if case .librarySong(let track) = item { return track.isExplicit }
        return card?.isExplicit == true
    }

    @ViewBuilder private var leading: some View {
        if isTerm {
            Image(systemName: "magnifyingglass").prestoFont(.subheadline).frame(width: 34).opacity(0.6).accessibilityHidden(true)
        } else if case .librarySong(let track) = item {
            ArtworkView(track.artwork, side: TrackColumns.artwork, cornerRadius: 4).id(track.artwork)
        } else {
            ArtworkView(card?.artwork, side: TrackColumns.artwork, cornerRadius: 4, isCircle: card?.shape == .circle, placeholder: card?.shape == .circle ? "music.microphone" : "music.note").id(card?.artwork)
        }
    }
}

/// El menú de lo que hay en la fila, el mismo que en cualquier otro sitio.
private struct SearchRowMenu: ViewModifier {
    let target: LibraryTarget?
    let isSelected: Bool
    let root: RootModel

    func body(content: Content) -> some View {
        content
            // Siempre puesto, aunque salga vacío y entonces no se abra: las filas cambian de contenido con
            // cada letra, y poner y quitar el menú las crearía otra vez.
            .contextMenu { if let target { LibraryMenuItems(target: target, root: root) } }
            // Si es favorito se pregunta al acercarse a ella y no al salir: sería una petición por letra.
            .onHover { if $0 { load() } }
            .onChange(of: isSelected) { if isSelected { load() } }
            .modifier(MenuAccessibility(target: target, root: root))
    }

    private func load() {
        guard root.source.canEditLibrary else { return }
        switch target {
        case .track(let track, let route): root.source.loadFavorite(of: track, at: 0, in: route)
        case .card(let card): root.source.loadFavorite(of: card)
        case nil: break
        }
    }
}

/// El título de un grupo mientras se escribe. Si hay más de lo que se ve, pulsarlo lleva a la lista entera, como
/// en las filas de cualquier página (`SectionTitle`), con la letra que toca aquí.
private struct SearchGroupTitle: View {
    let title: String
    var seeAll: Route?
    var open: (Route) -> Void = { _ in }

    var body: some View {
        SectionTitle(title: title, seeAll: seeAll, font: .subheadline.weight(.semibold), open: open)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.top, 8)
    }
}

/// Buscando en la biblioteca, sin nada escrito.
private struct LibraryLandingView: View {
    var body: some View {
        ContentUnavailableView {
            Label { Text(verbatim: L10n.searchLibraryPrompt.text).prestoFont(.unavailable) } icon: { Image(systemName: "music.note.square.stack") }
        } description: {
            Text(verbatim: L10n.searchPrompt.text).prestoFont(.unavailable)
        }
        .centeredAbovePlayer()
    }
}

struct NoResultsView: View {
    let text: String

    var body: some View {
        ContentUnavailableView {
            Label { Text(verbatim: L10n.searchNoResults.text(text)).prestoFont(.unavailable) } icon: { Image(systemName: "magnifyingglass") }
        } description: {
            Text(verbatim: L10n.searchNoResultsHint.text).prestoFont(.unavailable)
        }
        .centeredAbovePlayer()
    }
}

extension SearchModel.Item {
    /// - Parameter songs: la lista de la que salen las canciones de la biblioteca: es lo que suena detrás.
    func target(in songs: Route?) -> LibraryTarget? {
        if case .librarySong(let track) = self { return .track(track, route: songs ?? .search) }
        return card.flatMap { $0.hasMenu ? .card($0) : nil }
    }

    var card: MediaCard? {
        switch self {
        case .suggestion(.item(let card)), .libraryCard(let card): card
        default: nil
        }
    }

    var title: String {
        switch self {
        case .suggestion(.term(_, let display)): display
        case .librarySong(let track): track.title
        default: card?.title ?? ""
        }
    }

    var subtitle: String? {
        switch self {
        case .librarySong(let track): track.artist
        default: card?.subtitle
        }
    }
}

extension SearchModel {
    /// Lo que está elegido con las flechas mientras se escribe, para anunciarlo.
    var selectedTitle: String? {
        guard mode == .typing, selection != nil, let item = selectedItem else { return nil }
        return [item.title, item.subtitle].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
