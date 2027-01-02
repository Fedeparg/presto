import SwiftUI

/// Estrella que marca o desmarca un favorito. Con la edición apagada solo enseña si lo es.
struct FavoriteStar: View {
    let isFavorite: Bool
    let canEdit: Bool
    let set: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Veces que se ha marcado aquí. El salto acompaña al clic, no a los estados que llegan de Apple.
    @State private var marked = 0

    var body: some View {
        let _ = BodyCount.add("FavoriteStar")
        if canEdit {
            // Un conmutador, para que se anuncie como tal, con su valor.
            Toggle(isOn: Binding { isFavorite } set: { isOn in
                if isOn, !reduceMotion { marked += 1 }
                set(isOn)
            }) {
                star
            }
            .toggleStyle(StarToggleStyle())
            .help((isFavorite ? L10n.removeFromFavorites : .addToFavorites).text)
            .accessibilityLabel(L10n.isFavorite.text)
        } else {
            star.accessibilityLabel(L10n.isFavorite.text)
        }
    }

    private var star: some View {
        Image(systemName: isFavorite ? "star.fill" : "star")
            .symbolEffect(.bounce, value: marked)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct StarToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: { configuration.label.contentShape(Rectangle()) }.buttonStyle(.plain)
    }
}

/// La estrella de una fila, a la izquierda, como en Música: siempre a la vista en las favoritas; en
/// las demás, con el ratón encima o recién elegida, para poder marcarla.
///
/// Es una vista aparte para que un cambio de favorita no repinte la fila. No sabe si la fila está elegida,
/// que solo cambia su color: lo mira la estrella, si la hay (`isRowSelected`). Así elegir miles no rehace esta
/// vista en cada fila que se ve.
///
/// Where there is no star, a popular song of an album shows its dot here.
struct TrackFavoriteStar: View {
    let track: TrackRow
    let index: Int
    let route: Route
    /// La fila es la señalada: tiene el ratón encima o es la última elegida. Con miles elegidas a la vez,
    /// un botón en cada una costaba más que todo lo demás de la fila.
    let isActive: Bool

    static let minimumWidth: CGFloat = 20

    @Environment(RootModel.self) private var root
    @Environment(\.textScale) private var textScale

    var body: some View {
        let _ = BodyCount.add("TrackFavoriteStar")
        let source = root.source
        let isFavorite = source.favorites?.isFavorite(track: track.id) == true
        // Los vídeos no se marcan.
        let canEdit = source.canEditLibrary && !track.isVideo
        let isShown = isFavorite || (canEdit && isActive)
        ZStack {
            if isShown {
                FavoriteStar(isFavorite: isFavorite, canEdit: canEdit) {
                    source.editLibrary(.setFavorite($0), on: .track(track, route: route))
                }
                .font(.caption.scaled(by: TrackColumns.starScale(textScale)))
                .modifier(RowStarColor(isFavorite: isFavorite))
            } else if source.isPopular(track, in: route) {
                // It shares the star's place, and the star wins, as in Apple Music.
                let side = TrackColumns.popular * TrackColumns.starScale(textScale)
                Circle().fill(RowInk.detail).frame(width: side, height: side).opacity(track.isPlayable ? 1 : 0.4)
            }
        }
        // Ocupa lo de siempre, pero se puede pulsar en los 20 puntos que Apple da como mínimo.
        .frame(width: max(TrackColumns.star, Self.minimumWidth), height: 28)
        .padding(.horizontal, min(0, (TrackColumns.star - Self.minimumWidth) / 2))
        .onAppear { source.loadFavorite(of: track, at: index, in: route) }
    }
}

struct RowStarColor: ViewModifier {
    let isFavorite: Bool
    @Environment(\.isRowSelected) private var isSelected
    @Environment(\.isSelectionEmphasized) private var isEmphasized

    func body(content: Content) -> some View {
        content.foregroundStyle(isSelected && isEmphasized ? AnyShapeStyle(SelectionInk.main) : isFavorite ? AnyShapeStyle(PageMark.favorite) : AnyShapeStyle(PageInk.secondary))
    }
}

/// El color de una estrella marcada sobre el fondo de la página. En oscuro, amarillo, como en Música. En claro ese
/// amarillo apenas se distingue del blanco (1,5:1, y un símbolo pide 3:1): va un ocre. Con «Aumentar
/// contraste», el del texto. Sobre el color de una carátula, `PageMark.favorite`.
struct FavoriteStarColor: ShapeStyle {
    static let light = HexColor(red: 0.70, green: 0.43, blue: 0)

    func resolve(in environment: EnvironmentValues) -> Color {
        if environment.colorScheme == .dark { return .yellow }
        return environment.colorSchemeContrast == .increased ? .primary : Self.light.color
    }
}

extension EnvironmentValues {
    /// La fila de canción en la que está la vista está elegida: su fondo es el de `SelectionInk`.
    @Entry var isRowSelected = false
}
