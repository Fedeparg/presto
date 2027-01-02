import SwiftUI

/// La página Buscar: el título donde en las demás, el campo y, debajo, las categorías o los resultados. El título y el
/// campo se quedan siempre a la vista. Lo que se ofrece mientras se escribe cuelga del campo, por encima (`SearchPanel`):
/// escribir no vuelve a evaluar nada de aquí.
struct SearchPage: View {
    let landing: PageModel
    let search: SearchModel

    @Environment(RootModel.self) private var root
    @FocusState private var isFieldFocused: Bool
    @State private var clicks = SearchClicks()

    var body: some View {
        let _ = BodyCount.add("SearchPage")
        VStack(spacing: 0) {
            PageTitle(title: L10n.search.text).frame(maxWidth: .infinity, alignment: .leading)
            SearchHeader(search: search, isFocused: $isFieldFocused, clicks: clicks)
                .padding(.horizontal, PageLayout.margin)
                .padding(.top, 10)
                .padding(.bottom, 16)
            ZStack {
                if search.isLibraryOnly {
                    if search.resultsPage == nil { LibraryLandingView().overlay(alignment: .top) { LandingRecents(page: landing) } }
                } else {
                    PageStateView(page: landing)
                        .environment(\.hidesPageTitle, true)
                        // Sin las categorías, porque llegan o porque no hay red, lo reciente ya está y se puede pulsar.
                        .overlay(alignment: .top) { if landing.shown == nil { LandingRecents(page: landing) } }
                        .modifier(SearchLayer(isShown: search.resultsPage == nil))
                }
                if let page = search.resultsPage { SearchResultsView(search: search, page: page).id(ObjectIdentifier(page)) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background { SearchClickArea(clicks: clicks, place: .page) }
        .overlayPreferenceValue(SearchFieldBounds.self) { SearchPanelHost(search: search, field: $0, clicks: clicks) }
        .onAppear {
            (clicks.search, clicks.root) = (search, root)
            // Las categorías avisan solas de que se han pintado; con resultados o en la biblioteca no están.
            if search.resultsPage != nil || search.isLibraryOnly { landing.contentAppeared() }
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

/// Una capa que sigue montada aunque no toque verla, para volver a ella sin montarla: entonces ni se ve, ni se pulsa, ni se lee.
struct SearchLayer: ViewModifier {
    let isShown: Bool

    func body(content: Content) -> some View {
        content
            // Al buscar se quita de golpe, que encima salen los resultados; el fundido es para volver a verlo.
            .animation(isShown ? Motion.replace : nil) { $0.opacity(isShown ? 1 : 0) }
            .allowsHitTesting(isShown)
            // Transparente no es lo mismo que quitada: sin esto, el tabulador se paraba en lo que no se ve.
            .disabled(!isShown)
            .accessibilityHidden(!isShown)
    }
}

/// Lo que con VoiceOver no se sabría. Va aparte para no volver a evaluar la página con cada letra.
private struct SearchAnnouncements: ViewModifier {
    let search: SearchModel

    /// La respuesta cuya cuenta ya se ha dicho con el ámbito.
    @State private var toldAnswer: Int?

    func body(content: Content) -> some View {
        content
            // Las flechas mueven la selección sin sacar el teclado del campo.
            .onChange(of: search.selectedTitle) { _, title in
                if let title { Announcer.post(title) }
            }
            // Cuántas cosas hay, al dejar de escribir: con cada letra taparía lo que se va tecleando.
            .task(id: search.answers) {
                try? await Task.sleep(for: Self.pause)
                guard !Task.isCancelled, search.answers != toldAnswer, let summary = search.panelSummary else { return }
                Announcer.post(summary)
            }
            .onChange(of: Outcome(scope: search.scopeAnnouncement, isEmpty: search.hasNoResults, answer: search.catalogAnswer)) { old, new in
                // El anuncio del ámbito ya dice si no hay nada, y cuánto hay.
                if let scope = new.scope {
                    Announcer.post(scope)
                    toldAnswer = search.answers
                    search.scopeAnnounced()
                } else if new.isEmpty, !old.isEmpty {
                    Announcer.post(L10n.searchNoResults.text(search.text))
                } else if let answer = new.answer, answer != old.answer, let summary = search.resultSummary {
                    // Tardan lo que tarde la red: sin esto, tras Intro no se oía nada.
                    Announcer.post(summary)
                }
            }
    }

    private static let pause = Duration.milliseconds(700)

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
    let clicks: SearchClicks

    @Environment(\.pageLayout) private var layout
    @Environment(\.textScale) private var textScale

    var body: some View {
        let isStacked = layout.width < 620 * textScale
        let arrangement = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 14))
        arrangement {
            SearchField(search: search, isFocused: isFocused)
                .background { SearchClickArea(clicks: clicks, place: .field) }
                .anchorPreference(key: SearchFieldBounds.self, value: .bounds) { $0 }
                .frame(maxWidth: Self.fieldWidth * textScale)
            ScopePicker(scope: Binding { search.scope } set: { search.setScope($0) }, room: layout.width - 2 * PageLayout.margin)
                .background { SearchClickArea(clicks: clicks, place: .scope) }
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
                .onChange(of: isFocused.wrappedValue, initial: true) { old, new in
                    search.isFieldFocused = new
                    if old, !new { closePanelUnlessBack() }
                }
                .onDisappear {
                    search.isFieldFocused = false
                    search.closePanel()
                }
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

    /// Con el teclado en otro sitio, el panel sobra. Intro y ⌘F sueltan el campo para volver a cogerlo: eso no es irse.
    private func closePanelUnlessBack() {
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            if !search.isFieldFocused { search.closePanel() }
        }
    }

    private func escape() -> KeyPress.Result {
        if !search.escape() { isFocused.wrappedValue = false }
        return .handled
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
