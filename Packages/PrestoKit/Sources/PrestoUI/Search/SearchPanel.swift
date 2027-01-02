import AppKit
import SwiftUI

/// Dónde está el campo del que cuelga el panel.
struct SearchFieldBounds: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// Las medidas del panel, tomadas de Música. Se calculan, no se miden: el panel nace con su alto.
struct SearchPanelLayout: Equatable {
    /// Lo que sobresale del campo por cada lado, lo que se separa de él y lo que deja hasta la cápsula.
    static let overhang: CGFloat = 24, gap: CGFloat = 3, bottomGap: CGFloat = 8
    static let inset: CGFloat = 16, radius: CGFloat = 13, line: CGFloat = 1, termsPadding: CGFloat = 5

    let termHeight: CGFloat
    let artworkSide: CGFloat
    /// Con su raya.
    let rowHeight: CGFloat
    let noticeHeight: CGFloat

    init(textScale: CGFloat) {
        termHeight = (24 * textScale).rounded()
        artworkSide = (46 * (1 + (textScale - 1) / 2)).rounded()
        rowHeight = artworkSide + 17
        noticeHeight = (44 * textScale).rounded()
    }

    func height(of panel: SearchModel.Panel) -> CGFloat {
        if panel.notice != nil { return noticeHeight }
        let terms = panel.terms.isEmpty ? 0 : CGFloat(panel.terms.count) * termHeight + 2 * Self.termsPadding
        return terms + CGFloat(panel.found.count) * rowHeight
    }
}

/// Pone el panel bajo el campo, por encima de la página, cuando hay algo que enseñar.
struct SearchPanelHost: View {
    let search: SearchModel
    let field: Anchor<CGRect>?
    let clicks: SearchClicks

    @PlayerClearance private var playerClearance

    var body: some View {
        let _ = clicks.clearance = playerClearance
        if search.isPanelShown, let field {
            GeometryReader { page in
                let field = page[field], side = min(SearchPanelLayout.overhang, field.minX - 8), top = field.maxY + SearchPanelLayout.gap
                SearchPanel(search: search, room: max(120, page.size.height - top - playerClearance - SearchPanelLayout.bottomGap))
                    .background { SearchClickArea(clicks: clicks, place: .panel) }
                    .frame(width: field.width + 2 * side)
                    .offset(x: field.minX - side, y: top)
            }
        }
    }
}

/// Lo que se ofrece mientras se escribe: los textos y lo encontrado. El teclado no sale del campo.
private struct SearchPanel: View {
    let search: SearchModel
    /// El alto que hay hasta la cápsula.
    let room: CGFloat

    @Environment(RootModel.self) private var root
    @Environment(\.textScale) private var textScale

    var body: some View {
        let _ = BodyCount.add("SearchPanel")
        let panel = search.panel, layout = SearchPanelLayout(textScale: textScale), shape = RoundedRectangle(cornerRadius: SearchPanelLayout.radius, style: .continuous)
        ScrollViewReader { reader in
            ScrollView(.vertical) {
                // Las filas se identifican por su posición: al escribir se cambia lo que enseñan en vez de crear otras,
                // que cuesta varias veces más.
                VStack(spacing: 0) {
                    if let notice = panel.notice {
                        SearchNoticeRow(notice: notice).frame(height: layout.noticeHeight)
                    } else {
                        terms(panel, layout)
                        found(panel, layout)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: search.selection) { _, new in
                if let new { reader.scrollTo(new) }
            }
        }
        .frame(height: min(room, layout.height(of: panel)))
        .clipShape(shape)
        // Entre fila y fila tampoco se pulsa lo de debajo.
        .contentShape(shape)
        .onTapGesture {}
        .floatingGlass(shape)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.searchSuggestions.text)
    }

    @ViewBuilder private func terms(_ panel: SearchModel.Panel, _ layout: SearchPanelLayout) -> some View {
        if !panel.terms.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(panel.terms.enumerated()), id: \.offset) { index, item in
                    row(item, index: index).frame(height: layout.termHeight)
                }
            }
            .padding(.vertical, SearchPanelLayout.termsPadding)
        }
    }

    private func found(_ panel: SearchModel.Panel, _ layout: SearchPanelLayout) -> some View {
        ForEach(Array(panel.found.enumerated()), id: \.offset) { index, item in
            let hasLine = index > 0 || !panel.terms.isEmpty
            row(item, index: panel.terms.count + index)
                .frame(height: layout.rowHeight)
                .overlay(alignment: .top) {
                    Rectangle().fill(.primary.opacity(hasLine ? 0.28 : 0)).frame(height: SearchPanelLayout.line).padding(.horizontal, SearchPanelLayout.inset)
                }
        }
    }

    private func row(_ item: SearchModel.Item, index: Int) -> some View {
        SearchPanelRow(item: item, isSelected: index == search.selection, target: item.target(in: search.library.songsRoute), search: search, root: root)
            .equatable()
            .id(index)
    }
}

/// Lo secundario de una fila. Más marcado que en las listas (`RowInk`): debajo del cristal puede haber cualquier color.
private enum SearchPanelInk: ShapeStyle {
    case detail

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        environment.isRowSelected ? AnyShapeStyle(SelectionInk.detail) : AnyShapeStyle(.primary.opacity(0.68))
    }
}

/// Cuánto de un texto es lo que se ha escrito: eso va en claro y el resto, atenuado.
enum SearchMatch {
    /// De un texto sugerido, hasta donde coincida. Mientras llegan los nuevos siguen los de antes, y así no cambian enteros.
    static func ofTerm(_ term: String, typed: String) -> Int {
        zip(term, typed.drop(while: \.isWhitespace)).prefix { String($0).compare(String($1), options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }.count
    }

    /// De lo encontrado, como en Música: solo si empieza por lo escrito tal cual. Si no, va entero en claro.
    static func ofTitle(_ title: String, typed: String) -> Int {
        let typed = typed.trimmingCharacters(in: .whitespaces)
        return !typed.isEmpty && title.hasPrefix(typed) ? typed.count : title.count
    }
}

/// Por qué no hay nada que ofrecer.
private struct SearchNoticeRow: View {
    let notice: SearchModel.Notice

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: notice == .failed ? "wifi.exclamationmark" : "magnifyingglass").accessibilityHidden(true)
            Text(verbatim: notice.text).prestoLineLimit(2)
            Spacer(minLength: 0)
        }
        .prestoFont(.body)
        .foregroundStyle(.secondary)
        .padding(.horizontal, SearchPanelLayout.inset)
    }
}

/// Una fila del panel. Solo se vuelve a evaluar si cambia algo de lo que enseña: con cada letra se miran todas.
private struct SearchPanelRow: View, @MainActor Equatable {
    let item: SearchModel.Item
    let isSelected: Bool
    /// Sobre qué es el menú. `nil` en un texto: solo se puede buscar.
    let target: LibraryTarget?
    let search: SearchModel
    let root: RootModel

    @State private var isHovering = false

    static func == (old: Self, new: Self) -> Bool {
        old.item == new.item && old.isSelected == new.isSelected && old.target == new.target
    }

    var body: some View {
        let _ = BodyCount.add("SearchPanelRow")
        HStack(spacing: 8) {
            if item.isTerm {
                Image(systemName: "magnifyingglass").prestoFont(.body).foregroundStyle(SearchPanelInk.detail).frame(minWidth: 14)
            } else {
                SearchPanelArtwork(item: item, isHovering: isHovering, search: search)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    SearchPanelTitle(text: item.title, isTerm: item.isTerm, search: search)
                    if item.isExplicit { ExplicitBadge() }
                }
                if let subtitle = item.subtitle { Text(verbatim: subtitle).prestoFont(.subheadline).foregroundStyle(SearchPanelInk.detail) }
            }
            Spacer(minLength: 0)
        }
        .prestoFont(.body)
        .lineLimit(1)
        .environment(\.isRowSelected, isSelected)
        .padding(.horizontal, SearchPanelLayout.inset)
        .frame(maxHeight: .infinity)
        .background {
            if isSelected { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(SelectionInk.fill).padding(.horizontal, 8).padding(.vertical, item.isTerm ? 0 : 5) }
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        // Lo que lleva a otro sitio, con un clic. Lo que suena, como en las listas: uno lo elige y dos lo ponen.
        .onTap(item, select: { _ in if item.plays { search.select(item) } else { search.activate(item) } }, doubleTap: { if item.plays { search.activate(item) } })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.spoken)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default) { search.activate(item) }
        .modifier(SearchRowMenu(target: target, isSelected: isSelected, root: root))
    }
}

/// El título, con lo escrito en claro. Es lo único de la fila que mira el texto: si al teclear siguen las mismas cosas,
/// solo se vuelven a evaluar los títulos.
private struct SearchPanelTitle: View {
    let text: String
    let isTerm: Bool
    let search: SearchModel

    var body: some View {
        let matched = isTerm ? SearchMatch.ofTerm(text, typed: search.text) : SearchMatch.ofTitle(text, typed: search.text)
        if matched == 0 {
            Text(verbatim: text).foregroundStyle(SearchPanelInk.detail)
        } else if matched >= text.count {
            Text(verbatim: text).foregroundStyle(RowInk.main)
        } else {
            Text("\(Text(verbatim: String(text.prefix(matched))))\(Text(verbatim: String(text.dropFirst(matched))).foregroundStyle(SearchPanelInk.detail))").foregroundStyle(RowInk.main)
        }
    }
}

/// La imagen, y encima el botón de reproducir o las barritas si es lo que suena, como en las listas.
private struct SearchPanelArtwork: View {
    let item: SearchModel.Item
    let isHovering: Bool
    let search: SearchModel

    @Environment(RootModel.self) private var root
    @Environment(\.textScale) private var textScale

    var body: some View {
        let card = item.card, track = item.track, mark = track.flatMap { root.player?.marks.mark(for: $0.id) }
        let showsButton = (isHovering || UIAutomation.simulatesHover) && item.plays && track?.isPlayable != false
        let isRound = card?.shape == .circle, artwork = track?.artwork ?? card?.artwork
        ArtworkView(artwork, side: SearchPanelLayout(textScale: textScale).artworkSide, cornerRadius: 5, isCircle: isRound, placeholder: isRound ? "music.microphone" : "music.note", isReused: true)
            .allowsHitTesting(false)
            .overlay {
                if showsButton || mark != nil {
                    ZStack {
                        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.black.opacity(0.45))
                        if showsButton { button(mark).foregroundStyle(.white) } else if let mark { EqualizerIcon(mark: mark, color: .white) }
                    }
                }
            }
    }

    private func button(_ mark: TrackMark?) -> some View {
        let isPlaying = mark != nil && mark != .paused
        return Button {
            if mark != nil, let player = root.player, player.canTogglePlayPause { player.togglePlayPause() } else { search.activate(item) }
        } label: {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill").prestoFont(.title3).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

// MARK: Los clics de fuera

/// Un clic fuera cierra el panel. Si es en la página, no hace nada más, como con un menú; en la barra lateral o en la
/// cápsula, también lo que toque. Con el panel cerrado y algo escrito, uno en el campo lo vuelve a abrir.
@MainActor
final class SearchClicks {
    enum Place { case page, field, scope, panel }

    weak var search: SearchModel?
    weak var root: RootModel?
    private var views: [Place: Weak] = [:]
    private var monitor: Any?
    /// Lo que tapa la cápsula por abajo.
    var clearance: CGFloat = 0

    private struct Weak { weak var view: NSView? }

    fileprivate func set(_ view: NSView, as place: Place) {
        views[place] = Weak(view: view)
        guard place == .page, monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.takes(event) == true } ? nil : event
        }
    }

    fileprivate func stop() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
    }

    /// `true` si se queda con el clic. Los menús y los avisos son otras ventanas: lo suyo no es de aquí.
    private func takes(_ event: NSEvent) -> Bool {
        guard let window = views[.page]?.view?.window, event.window === window else { return false }
        return takes(clickAt: event.locationInWindow, isLeft: event.type == .leftMouseDown)
    }

    /// - Parameter point: en la ventana.
    func takes(clickAt point: NSPoint, isLeft: Bool = true) -> Bool {
        // Under Now Playing everything is still where it was, but the clicks are not for it.
        guard let search, root?.isLyricsFullScreen != true else { return false }
        guard search.isPanelShown else {
            if isLeft, contains(point, in: .field) { search.openPanel() }
            return false
        }
        guard !contains(point, in: .panel), !contains(point, in: .field), !contains(point, in: .scope) else { return false }
        search.closePanel()
        return contains(point, in: .page)
    }

    private func contains(_ point: NSPoint, in place: Place) -> Bool {
        guard let view = views[place]?.view, view.window != nil else { return false }
        var frame = view.bounds
        // La cápsula flota sobre la página: lo suyo no es de la página.
        if place == .page { frame.size.height -= clearance }
        return frame.contains(view.convert(point, from: nil))
    }
}

/// Marca un sitio sin pintar ni quedarse con ningún clic.
struct SearchClickArea: NSViewRepresentable {
    let clicks: SearchClicks
    let place: SearchClicks.Place

    final class Mark: NSView {
        var clicks: SearchClicks?
        var place = SearchClicks.Place.page

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { clicks?.set(self, as: place) } else if place == .page { clicks?.stop() }
        }
    }

    func makeNSView(context: Context) -> Mark {
        let mark = Mark()
        (mark.clicks, mark.place) = (clicks, place)
        mark.setAccessibilityElement(false)
        return mark
    }

    func updateNSView(_ mark: Mark, context: Context) {}
}

// MARK: Lo que dice cada cosa

extension SearchModel.Item {
    /// - Parameter songs: la lista de la que salen las canciones de la biblioteca: es lo que suena detrás.
    func target(in songs: Route?) -> LibraryTarget? {
        if case .librarySong(let track) = self { return .track(track, route: songs ?? .search) }
        return card.flatMap { $0.hasMenu ? .card($0) : nil }
    }

    var isTerm: Bool { if case .suggestion(.term) = self { true } else { false } }

    var card: MediaCard? {
        switch self {
        case .suggestion(.item(let card)), .libraryCard(let card): card
        default: nil
        }
    }

    /// La canción, venga de donde venga.
    var track: TrackRow? {
        switch self {
        case .librarySong(let track): track
        default: if case .track(let track) = card?.playable { track } else { nil }
        }
    }

    /// Suena en vez de llevar a otro sitio.
    var plays: Bool { if case .librarySong = self { true } else { card?.playsOnClick == true } }

    var isExplicit: Bool { if case .librarySong(let track) = self { track.isExplicit } else { card?.isExplicit == true } }

    var title: String {
        switch self {
        case .suggestion(.term(_, let display)): display
        case .librarySong(let track): track.title
        default: card?.title ?? ""
        }
    }

    /// Qué es y de quién. Lo del catálogo ya lo trae; lo de la biblioteca solo dice de quién.
    var subtitle: String? {
        switch self {
        case .suggestion: card?.subtitle
        case .librarySong(let track): Self.joined(.infoSong, track.artist)
        case .libraryCard(let card):
            switch card.route {
            case .album: Self.joined(.infoAlbum, card.subtitle)
            case .artist: L10n.kindArtist.text
            case .playlist: Self.joined(.infoPlaylist, card.subtitle)
            default: card.subtitle
            }
        }
    }

    private static func joined(_ kind: L10n, _ detail: String?) -> String {
        guard let detail, !detail.isEmpty else { return kind.text }
        return "\(kind.text) · \(detail)"
    }

    /// La fila entera, para VoiceOver.
    var spoken: String { [title, isExplicit ? L10n.explicit.text : nil, subtitle].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ") }
}

extension SearchModel {
    /// Lo que está elegido en el panel, para anunciarlo.
    var selectedTitle: String? { mode == .typing && selection != nil ? selectedItem?.spoken : nil }

    /// Cuánto hay en el panel. `nil` si no se ve, si ya se está recorriendo o si se dice por otro lado.
    var panelSummary: String? { isPanelShown && selection == nil && !hasNoResults && scopeAnnouncement == nil ? resultSummary : nil }
}
