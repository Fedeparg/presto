import SwiftUI

/// Artistas de la biblioteca, como en Música: la lista a la izquierda y lo del elegido a la derecha.
struct LibraryArtistsPage: View {
    let title: String
    let cards: [MediaCard]
    let page: PageModel

    @Environment(RootModel.self) private var root
    @Environment(\.pageLayout) private var layout
    @Environment(\.textScale) private var textScale

    var body: some View {
        let _ = BodyCount.add("LibraryArtistsPage")
        if !cards.isEmpty, let listWidth = LibraryArtistsLayout.listWidth(in: layout.width, textScale: textScale) {
            HStack(spacing: 0) {
                ArtistList(title: title, cards: cards, artists: root.artists).frame(width: listWidth)
                Divider().ignoresSafeArea()
                ArtistColumn(artists: root.artists, width: layout.width - listWidth - 1)
            }
            .onAppear { root.artists.appeared(in: page) }
            .onDisappear { root.artists.disappeared(from: page) }
        } else {
            // En una columna, todos en rejilla, y cada uno abre su página.
            GridPage(title: title, cards: cards, page: page)
        }
    }
}

/// La página del elegido, con el ancho que le queda.
private struct ArtistColumn: View {
    let artists: LibraryArtistsModel
    let width: CGFloat

    @Environment(\.textScale) private var textScale

    var body: some View {
        ZStack {
            if let detail = artists.detail {
                PageStateView(page: detail)
                    .id(ObjectIdentifier(detail))
                    .environment(\.pageLayout, PageLayout(width: width, textScale: textScale))
                    .environment(\.pageBreakpoints, PageBreakpoints(width: width, textScale: textScale))
                    .transition(.identity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Todos los artistas, uno debajo de otro: flechas, escribir las primeras letras, Intro para reproducir y clic
/// derecho, como en una lista del sistema.
///
/// No es `List`, que es lo que tocaría, porque no sale bien de ninguna manera: creada con más de 200 filas de una vez,
/// su tabla avisa de una «reentrant operation», que según el propio aviso acabará siendo un cierre; y creada con menos
/// y completada después, no avisa, pero cierra la app si se quita mientras se abre un panel lateral. Está medido en
/// `docs/fases/fase-9-portada.md`. Las canciones tampoco van en una `List`.
private struct ArtistList: View {
    let title: String
    let cards: [MediaCard]
    let artists: LibraryArtistsModel

    @Environment(RootModel.self) private var root
    @Environment(\.textScale) private var textScale
    @FocusState private var isFocused: Bool
    /// No se pinta: escribir no recalcula la lista.
    @State private var typing = Typing()

    private final class Typing { var search = TypeSelect() }

    var body: some View {
        let _ = BodyCount.add("ArtistList")
        let rows = [ArtistRow.everyone] + cards.compactMap(ArtistRow.init), items = uniqueItems(rows)
        let height = LibraryArtistsLayout.rowHeight(textScale: textScale)
        ScrollViewReader { reader in
            PageScrollView(offset: Binding { artists.listOffset } set: { artists.listOffset = $0 }) {
                VStack(alignment: .leading, spacing: 0) {
                    // Donde el título de cualquier página, con el margen de las filas.
                    PageTitle(title: title).padding(.horizontal, ArtistListRow.margin + ArtistListRow.inset - PageLayout.margin).padding(.bottom, 8)
                    // Con el alto dicho: el que se calcula sobre la marcha se queda corto al volver y no llega al final.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(items) { item in
                            ArtistListRow(row: item.value, isLast: item.index == items.count - 1, height: height, artists: artists) { isFocused = true }
                                .modifier(ArtistFavoriteLoad(index: item.index - 1, cards: cards))
                        }
                    }
                    .frame(height: height * CGFloat(items.count), alignment: .top)
                }
            }
            .focusable()
            .focused($isFocused)
            // Siempre hay uno elegido, y su color ya dice si la lista tiene el teclado.
            .focusEffectDisabled()
            .environment(\.isArtistListFocused, isFocused)
            .onKeyPress(keys: [.upArrow, .downArrow, .home, .end]) { press in
                guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
                return go(to: ArtistStep.next(press.key, from: place(in: rows), count: rows.count), in: items, reader)
            }
            .onKeyPress(characters: .alphanumerics) { press in
                guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
                return go(to: typing.search.type(press.characters, at: .now, in: rows.map(\.name)), in: items, reader)
            }
            .onKeyPress(.return) {
                guard artists.choice != LibraryArtistsModel.everyone else { return .ignored }
                root.source.playAll(in: artists.choice, shuffled: false)
                return .handled
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .onChange(of: rows.map(\.route)) { artists.listChanged(from: $0, to: $1) }
        .onAppear { artists.listChanged(from: [], to: rows.map(\.route)) }
    }

    private func place(in rows: [ArtistRow]) -> Int? { rows.firstIndex { $0.route == artists.choice } }

    private func go(to index: Int?, in items: [UniqueItem<ArtistRow>], _ reader: ScrollViewProxy) -> KeyPress.Result {
        guard let index else { return .ignored }
        guard artists.choice != items[index].value.route else { return .handled }
        artists.choose(items[index].value.route)
        reader.scrollTo(items[index].id)
        // VoiceOver no sigue a las flechas en una lista que no es del sistema.
        Announcer.post(items[index].value.name)
        return .handled
    }
}

/// Una fila de la lista: un artista, o todos.
private struct ArtistRow: Identifiable, Hashable {
    let id: String
    let name: String
    let route: Route
    /// `nil`: todos.
    let card: MediaCard?

    static let everyone = ArtistRow(id: "todos", name: L10n.allArtists.text, route: LibraryArtistsModel.everyone, card: nil)

    private init(id: String, name: String, route: Route, card: MediaCard?) { (self.id, self.name, self.route, self.card) = (id, name, route, card) }

    init?(_ card: MediaCard) {
        guard let route = card.route else { return nil }
        self.init(id: card.id, name: card.title, route: route, card: card)
    }
}

/// Adónde lleva cada tecla en la lista de artistas.
enum ArtistStep {
    /// En los extremos se queda donde está. `nil` si la tecla no es para la lista.
    static func next(_ key: KeyEquivalent, from place: Int?, count: Int) -> Int? {
        guard count > 0 else { return nil }
        switch key {
        case .home: return 0
        case .end: return count - 1
        case .upArrow: return max(0, (place ?? 0) - 1)
        case .downArrow: return min(count - 1, place.map { $0 + 1 } ?? 0)
        default: return nil
        }
    }
}

/// Escribir las primeras letras de un nombre lleva a él, como en cualquier lista del Mac: sin distinguir mayúsculas
/// ni acentos, y sin los espacios, que son la tecla de pausar.
struct TypeSelect {
    /// Lo que se espera a la letra siguiente antes de empezar otro nombre.
    static let patience = Duration.seconds(1)

    private var typed = ""
    private var last: ContinuousClock.Instant?

    /// El primero que empieza por lo escrito hasta ahora, o `nil`.
    mutating func type(_ letters: String, at now: ContinuousClock.Instant, in names: [String]) -> Int? {
        if let last, last.duration(to: now) > Self.patience { typed = "" }
        last = now
        typed += letters
        return names.firstIndex { $0.filter { !$0.isWhitespace }.range(of: typed, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

private extension EnvironmentValues {
    @Entry var isArtistListFocused = false
}

/// Si es favorito, preguntando a la vez por los que van con él. «Todos» no lo es de nadie.
private struct ArtistFavoriteLoad: ViewModifier {
    let index: Int
    let cards: [MediaCard]

    func body(content: Content) -> some View {
        if cards.indices.contains(index) { content.modifier(CardFavoriteLoad(card: cards[index], index: index, cards: cards)) } else { content }
    }
}

/// Una fila con lo que hace. Mira si es la elegida, y solo cambia lo que se pinta en la que lo es y en la que lo era.
private struct ArtistListRow: View {
    let row: ArtistRow
    let isLast: Bool
    let height: CGFloat
    let artists: LibraryArtistsModel
    /// Al pulsarla, la lista se queda con el teclado.
    let focus: () -> Void

    static let margin: CGFloat = 10, inset: CGFloat = 10

    @Environment(RootModel.self) private var root
    @Environment(\.isArtistListFocused) private var isListFocused
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        let isSelected = artists.choice == row.route
        let isFavorite = row.card.map { root.source.favorites?.isFavorite($0) == true } ?? false
        ArtistRowFace(row: row, isLast: isLast, height: height, isSelected: isSelected, isProminent: isSelected && isListFocused && (root.simulatedActivity ?? appearsActive), isFavorite: isFavorite)
            .equatable()
            .contentShape(Rectangle())
            .onTap(TrackTap(page: ObjectIdentifier(artists), index: 0, id: row.id)) { _ in choose() } doubleTap: { play() }
            .onHover { root.prefetcher.hover(row.route, isInside: $0) }
            .help(row.name)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.name)
            .accessibilityValue(isFavorite ? L10n.isFavorite.text : "")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { choose() }
            .modifier(ArtistRowMenu(card: row.card, play: play))
            .padding(.horizontal, Self.margin)
    }

    private func choose() {
        artists.choose(row.route)
        focus()
    }

    private func play() { if row.card != nil { root.source.playAll(in: row.route, shuffled: false) } }
}

/// Lo que se pinta de una fila.
private struct ArtistRowFace: View, Equatable {
    let row: ArtistRow
    let isLast: Bool
    let height: CGFloat
    let isSelected: Bool
    /// Elegida y con el teclado en la lista.
    let isProminent: Bool
    let isFavorite: Bool

    private static let gap: CGFloat = 10

    nonisolated static func == (old: Self, new: Self) -> Bool {
        old.row == new.row && old.isLast == new.isLast && old.height == new.height && old.isSelected == new.isSelected && old.isProminent == new.isProminent && old.isFavorite == new.isFavorite
    }

    var body: some View {
        let _ = BodyCount.add("ArtistRowFace")
        HStack(spacing: Self.gap) {
            Group {
                if let card = row.card {
                    ArtworkView(card.artwork, side: LibraryArtistsLayout.avatar, isCircle: true, placeholder: card.shape.placeholder)
                } else {
                    Image(systemName: "music.microphone").prestoFont(.title2).foregroundStyle(style(.secondary))
                }
            }
            .frame(width: LibraryArtistsLayout.avatar, height: LibraryArtistsLayout.avatar)
            Text(verbatim: row.name).prestoFont(.body).prestoLineLimit(1)
            if isFavorite { Image(systemName: "star.fill").prestoFont(.caption2).foregroundStyle(style(FavoriteStarColor())) }
            Spacer(minLength: 0)
        }
        .foregroundStyle(style(.primary))
        .padding(.horizontal, ArtistListRow.inset)
        .frame(height: height)
        .background {
            // Como las listas del sistema: del color de énfasis con el teclado en ella y gris si no.
            if isSelected { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isProminent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))) }
        }
        .overlay(alignment: .bottom) {
            if !isSelected, !isLast {
                Rectangle().fill(.separator).frame(height: 0.5)
                    .padding(.leading, ArtistListRow.inset + LibraryArtistsLayout.avatar + Self.gap).padding(.trailing, ArtistListRow.inset)
                    .allowsHitTesting(false)
            }
        }
    }

    private func style(_ usual: some ShapeStyle) -> AnyShapeStyle { isProminent ? AnyShapeStyle(.white) : AnyShapeStyle(usual) }
}

private struct ArtistRowMenu: ViewModifier {
    let card: MediaCard?
    let play: () -> Void

    func body(content: Content) -> some View {
        if let card {
            content.modifier(LibraryCardMenu(card: card)).accessibilityAction(named: Text(verbatim: L10n.play.text), play)
        } else {
            content
        }
    }
}
