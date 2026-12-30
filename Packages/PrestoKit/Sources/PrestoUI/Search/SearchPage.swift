import SwiftUI

/// La página Buscar: el campo arriba y, debajo, las categorías, lo que se ofrece mientras se
/// escribe o los resultados.
struct SearchPage: View {
    let landing: PageModel
    let search: SearchModel

    @FocusState private var isFieldFocused: Bool

    var body: some View {
        let _ = BodyCount.add("SearchPage")
        VStack(spacing: 0) {
            SearchField(search: search, isFocused: $isFieldFocused)
                .padding(.horizontal, PageLayout.margin)
                .padding(.top, 2)
                .padding(.bottom, 14)
            ZStack {
                // La lista de mientras se escribe está montada desde el principio: así la primera
                // letra solo crea filas, no la vista entera.
                SearchTypingView(search: search)
                    // Lo que sale al escribir se ve con la letra; el fundido es para dejar de verlo.
                    .animation(search.mode == .typing ? nil : Motion.replace) { $0.opacity(search.mode == .typing ? 1 : 0) }
                    .allowsHitTesting(search.mode == .typing)
                    .accessibilityHidden(search.mode != .typing)
                PageStateView(page: landing)
                    .animation(search.mode == .typing ? nil : Motion.replace) { $0.opacity(search.mode == .landing ? 1 : 0) }
                    .allowsHitTesting(search.mode == .landing)
                    .accessibilityHidden(search.mode != .landing)
                switch search.mode {
                case .landing, .typing: EmptyView()
                case .results:
                    if let page = search.catalogPage {
                        SearchResultsView(search: search, page: page).id(ObjectIdentifier(page))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onAppear {
            // Las categorías avisan solas de que se han pintado; con texto escrito no están.
            if search.mode != .landing { landing.contentAppeared() }
            // Al volver atrás a unos resultados no se roba el teclado: el espacio sigue pausando.
            if case .results = search.mode, search.handledFocusRequest == search.focusRequest { return }
            focusField()
        }
        .onChange(of: search.focusRequest) { focusField() }
        .modifier(SearchAnnouncements(search: search))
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

/// Lo que con VoiceOver no se sabría. Va aparte para no volver a evaluar la página con cada letra.
private struct SearchAnnouncements: ViewModifier {
    let search: SearchModel

    func body(content: Content) -> some View {
        content
            // Las flechas mueven la selección sin sacar el teclado del campo.
            .onChange(of: search.selectedTitle) { _, title in
                if let title { Announcer.post(title) }
            }
            .onChange(of: search.hasNoResults) { _, isEmpty in
                if isEmpty { Announcer.post(L10n.searchNoResults.text(search.text)) }
            }
    }
}

private struct SearchField: View {
    let search: SearchModel
    var isFocused: FocusState<Bool>.Binding
    @TextScaled private var height = 32

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(L10n.searchPrompt.text, text: Binding { search.text } set: { search.setText($0) })
                .textFieldStyle(.plain)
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

/// Dos columnas, para que las sugerencias, que llegan después, no muevan lo de la biblioteca.
private struct SearchTypingView: View {
    let search: SearchModel

    @Environment(\.pageLayout) private var layout
    @Environment(\.textScale) private var textScale
    @TextScaled private var suggestionsWidth = 300

    var body: some View {
        ZStack {
            columns
            if search.hasNoResults { NoResultsView(text: search.text) }
        }
    }

    /// Las filas se identifican por su posición: al escribir se cambia lo que enseñan en vez de
    /// crear otras, que cuesta varias veces más.
    private var columns: some View {
        let selection = search.selection
        let suggestions = search.shownSuggestions
        let songs = search.typingLibrarySongs
        let groups = search.typingLibraryCards
        // Posición del primer elemento de cada bloque en el orden de las flechas.
        var starts: [Int] = [suggestions.count + songs.count]
        for group in groups { starts.append(starts[starts.count - 1] + group.cards.count) }
        // Con el texto ampliado en una ventana estrecha no caben las dos: una debajo de otra.
        let isStacked = layout.width < 540 * textScale
        let arrangement = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 18)) : AnyLayout(HStackLayout(alignment: .top, spacing: 30))
        return ScrollViewReader { reader in
            ScrollView(.vertical) {
                arrangement {
                    VStack(alignment: .leading, spacing: 2) {
                        if !search.library.isEmpty || !suggestions.isEmpty || search.suggestionsFailed {
                            SearchSectionTitle(title: L10n.searchSuggestions.text)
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
                    .frame(width: isStacked ? nil : suggestionsWidth, alignment: .leading)
                    .frame(maxWidth: isStacked ? .infinity : nil, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        if !search.library.isEmpty {
                            SearchSectionTitle(title: L10n.searchInLibrary.text)
                            ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                                row(.librarySong(song), index: suggestions.count + index, selection: selection)
                            }
                            ForEach(Array(groups.enumerated()), id: \.offset) { position, group in
                                SearchGroupTitle(title: group.kind.text)
                                ForEach(Array(group.cards.enumerated()), id: \.offset) { index, card in
                                    row(.libraryCard(card), index: starts[position] + index, selection: selection)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, PageLayout.margin - 8)
            }
            .contentMargins(.bottom, PageLayout.playerClearance, for: .scrollContent)
            .onChange(of: search.selection) { _, new in
                if let new { reader.scrollTo(new) }
            }
        }
    }

    private func row(_ item: SearchModel.Item, index: Int, selection: Int?) -> some View {
        SearchRow(item: item, isSelected: index == selection) { search.activate(item) }
            .id(index)
    }
}

/// Una línea de la lista que se ve mientras se escribe.
private struct SearchRow: View {
    let item: SearchModel.Item
    let isSelected: Bool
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
                    Text(verbatim: subtitle).prestoFont(.subheadline).foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
                }
            }
            Spacer(minLength: 0)
        }
        .prestoFont(.body)
        .prestoLineLimit(1)
        .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 8)
        .padding(.vertical, textScale == 1 ? 0 : 4)
        .frame(minHeight: isTerm ? termHeight : height)
        .background {
            if isSelected { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor) }
        }
        .contentShape(Rectangle())
        // Un gesto y no un botón: crear la fila cuesta bastante menos, y se crean al teclear.
        .onTapGesture(perform: action)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, action)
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

struct SearchSectionTitle: View {
    let title: String

    var body: some View {
        Text(verbatim: title)
            .prestoFont(.title3.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct SearchGroupTitle: View {
    let title: String

    var body: some View {
        Text(verbatim: title)
            .prestoFont(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension SearchModel.Item {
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
