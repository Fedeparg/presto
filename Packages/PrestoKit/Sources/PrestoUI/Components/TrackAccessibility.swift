import SwiftUI

/// Lo que se dice de una canción sin verla. Aparte de la vista, para poder probarlo.
enum TrackSpeech {
    /// «Título, artista»: lo que identifica la fila.
    static func label(_ track: TrackRow) -> String {
        [track.title, track.artist].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Lo demás: «3 minutos y 7 segundos, explícito, favorito, sonando».
    static func value(_ track: TrackSpeechFormat.Input) -> String {
        var parts: [String] = []
        if let duration = track.durationMs { parts.append(spoken(milliseconds: duration)) }
        if track.isExplicit { parts.append(L10n.explicit.text) }
        if track.isFavorite { parts.append(L10n.isFavorite.text) }
        if track.isSuggestedLess { parts.append(L10n.isSuggestedLess.text) }
        if let mark = track.mark { parts.append((mark == .paused ? L10n.paused : mark == .loading ? .loading : .playing).text) }
        if !track.isPlayable { parts.append(L10n.unavailable.text) }
        return parts.joined(separator: ", ")
    }

    /// El álbum, menos en su página, y el número, solo en ella: lo mismo que se ve.
    static func details(_ track: TrackRow, in route: Route, detail: String? = nil) -> (album: String?, number: String?) {
        let album = [detail, track.album].compactMap(\.self).first { !$0.isEmpty }
        return route.isAlbum ? (nil, track.number.map(String.init)) : (album, nil)
    }

    /// Leído tal cual, «4:07» parece una hora.
    static func spoken(milliseconds: Int) -> String {
        Duration.seconds(DurationText.seconds(milliseconds)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(L10n.locale))
    }
}

/// `TrackSpeech.value` como formato: SwiftUI no lo aplica hasta que alguien lee el texto, y sin
/// VoiceOver nadie lo lee. Poner la duración en palabras en cada fila que aparece sería trabajo tirado.
struct TrackSpeechFormat: FormatStyle {
    struct Input: Hashable {
        var durationMs: Int?
        var isExplicit, isPlayable, isFavorite, isSuggestedLess: Bool
        var mark: TrackMark?

        init(_ track: TrackRow, isFavorite: Bool, isSuggestedLess: Bool = false, mark: TrackMark?) {
            (durationMs, isExplicit, isPlayable) = (track.durationMs, track.isExplicit, track.isPlayable)
            (self.isFavorite, self.isSuggestedLess, self.mark) = (isFavorite, isSuggestedLess, mark)
        }
    }

    func format(_ input: Input) -> String {
        if Thread.isMainThread { MainActor.assumeIsolated { BodyCount.add("TrackSpeech") } }
        return TrackSpeech.value(input)
    }
}

/// La fila es un solo elemento, con las órdenes que con el ratón salen al pasar por encima, con el
/// doble clic o en el menú. Con VoiceOver encendido, todas las del menú; si no, las que se saben sin preguntar
/// nada (Control por voz también las usa).
///
/// Es un modificador aparte porque lee el reproductor y las favoritas: así un cambio de canción no
/// repinta la fila. Si está elegida lo dice `isRowSelected`, y solo lo miran las dos piezas que dependen de
/// ello: elegir miles no vuelve a hacer las órdenes de cada fila que se ve.
struct TrackAccessibility: ViewModifier {
    let track: TrackRow
    let route: Route
    /// Lo que se lee debajo del título cuando no es el artista: «Vértigo · 2025».
    var detail: String?
    /// La añade a lo elegido o la quita, como un ⌘clic: quien no puede hacer ese gesto (VoiceOver,
    /// Control por voz, Control por botón) elige así varias que no van seguidas. `nil`: no se ofrece.
    var toggleSelection: (() -> Void)?

    @Environment(RootModel.self) private var root
    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver
    @Environment(\.offersEveryMenuAction) private var offersAll

    func body(content: Content) -> some View {
        let source = root.source
        let isFavorite = source.favorites?.isFavorite(track: track.id) == true, isSuggestedLess = source.favorites?.isSuggestedLess(track: track.id) == true
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: TrackSpeech.label(track)))
            .accessibilityValue(Text(TrackSpeechFormat.Input(track, isFavorite: isFavorite, isSuggestedLess: isSuggestedLess, mark: root.player?.marks.mark(for: track.id)), format: TrackSpeechFormat()))
            .modifier(TrackDetails(track: track, route: route, detail: detail))
            // Control por voz: basta con decir el título.
            .accessibilityInputLabels([Text(verbatim: track.title)])
            .modifier(SelectedTrait())
            .accessibilityAction { if track.isPlayable { root.play(track, in: route) } }
            .accessibilityActions {
                // De la última a la primera (ver `MenuActions`).
                if let toggleSelection { ToggleSelectionAction(action: toggleSelection) }
                if usesVoiceOver || offersAll {
                    MenuActions(target: .track(track, route: route), root: root, skipsPlay: true)
                } else {
                    // Sin preguntar aquí adónde llevan, que sería una consulta por cada fila que aparece.
                    if route.isArtist {
                        // Es la suya.
                    } else if track.artists.count > 1 {
                        ForEach(track.artists.reversed(), id: \.self) { artist in Button(L10n.goToArtist.text(artist.name)) { root.open(artist.route) } }
                    } else if !track.artist.isEmpty {
                        Button(L10n.goToArtist.text(track.artist)) { go { if case .goToArtist = $0 { true } else { false } } }
                    }
                    if track.album != nil, !route.isAlbum { Button(L10n.goToAlbum.text) { go { if case .goToAlbum = $0 { true } else { false } } } }
                    if source.canEditLibrary, source.favorites != nil, !track.isVideo {
                        Button((isFavorite ? L10n.removeFromFavorites : .addToFavorites).text) {
                            source.editLibrary(.setFavorite(!isFavorite), on: .track(track, route: route))
                        }
                    }
                    if LibraryTarget.track(track, route: route).isQueueable {
                        Button(L10n.playLast.text) { source.playLast(track, in: route) }
                        Button(L10n.playNext.text) { source.playNext(track, in: route) }
                    }
                }
            }
    }

    /// Da la orden del menú, si el menú la tiene.
    private func go(_ isIt: (MenuCommand) -> Bool) {
        let target = LibraryTarget.track(track, route: route)
        if let command = root.menuCommands(for: target).joined().first(where: isIt) { root.perform(command, on: target) }
    }
}

/// Lo que se ve en la fila y no hace falta oír en cada una: VoiceOver lo guarda en «Más contenido».
private struct TrackDetails: ViewModifier {
    let track: TrackRow
    let route: Route
    let detail: String?

    func body(content: Content) -> some View {
        let details = TrackSpeech.details(track, in: route, detail: detail)
        content
            .accessibilityCustomContent(.album, details.album.map(Text.init(verbatim:)))
            .accessibilityCustomContent(.trackNumber, details.number.map(Text.init(verbatim:)))
    }
}

private extension AccessibilityCustomContentKey {
    static var album: AccessibilityCustomContentKey { AccessibilityCustomContentKey(Text(verbatim: L10n.columnAlbum.text), id: "album") }
    static var trackNumber: AccessibilityCustomContentKey { AccessibilityCustomContentKey(Text(verbatim: L10n.trackNumber.text), id: "number") }
}

private struct SelectedTrait: ViewModifier {
    @Environment(\.isRowSelected) private var isSelected

    func body(content: Content) -> some View { content.accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton) }
}

private struct ToggleSelectionAction: View {
    let action: () -> Void
    @Environment(\.isRowSelected) private var isSelected

    var body: some View { Button((isSelected ? L10n.selectionRemove : .selectionAdd).text, action: action) }
}
