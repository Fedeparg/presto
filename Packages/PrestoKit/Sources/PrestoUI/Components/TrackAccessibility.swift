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
        if track.isPopular { parts.append(L10n.isPopular.text) }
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
        var isExplicit, isPopular, isPlayable, isFavorite, isSuggestedLess: Bool
        var mark: TrackMark?

        init(_ track: TrackRow, isFavorite: Bool, isPopular: Bool? = nil, isSuggestedLess: Bool = false, mark: TrackMark?) {
            (durationMs, isExplicit, self.isPopular, isPlayable) = (track.durationMs, track.isExplicit, isPopular ?? track.isPopular, track.isPlayable)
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
    var toggleSelection: (@MainActor () -> Void)?

    @Environment(RootModel.self) private var root
    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver
    @Environment(\.offersEveryMenuAction) private var offersAll

    func body(content: Content) -> some View {
        let source = root.source
        let isFavorite = source.favorites?.isFavorite(track: track.id) == true, isSuggestedLess = source.favorites?.isSuggestedLess(track: track.id) == true
        let details = TrackSpeech.details(track, in: route, detail: detail)
        // Everything after the first line stays in a single modifier: with another app reading the window, each one costs.
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: TrackSpeech.label(track)))
            .accessibilityValue(Text(TrackSpeechFormat.Input(track, isFavorite: isFavorite, isPopular: source.isPopular(track, in: route), isSuggestedLess: isSuggestedLess, mark: root.player?.marks.mark(for: track.id)), format: TrackSpeechFormat()))
            .accessibilityCustomContent(.album, details.album.map(Text.init(verbatim:)))
            .accessibilityCustomContent(.trackNumber, details.number.map(Text.init(verbatim:)))
            // Control por voz: basta con decir el título.
            .accessibilityInputLabels([Text(verbatim: track.title)])
            .accessibilityAction { if track.isPlayable { root.play(track, in: route) } }
            .modifier(RowActions(actions: usesVoiceOver || offersAll ? nil : actions(isFavorite: isFavorite), track: track, route: route, root: root, toggleSelection: toggleSelection))
    }

    private func actions(isFavorite: Bool) -> [NamedAction] {
        var actions: [NamedAction] = []
        if LibraryTarget.track(track, route: route).isQueueable {
            actions.append(NamedAction(L10n.playNext.text) { root.source.playNext(track, in: route) })
            actions.append(NamedAction(L10n.playLast.text) { root.source.playLast(track, in: route) })
        }
        if root.source.canEditLibrary, root.source.favorites != nil, !track.isVideo {
            actions.append(NamedAction((isFavorite ? L10n.removeFromFavorites : .addToFavorites).text) {
                root.source.editLibrary(.setFavorite(!isFavorite), on: .track(track, route: route))
            })
        }
        // Without asking here where they lead: that would be a query for every row that appears.
        if track.album != nil, !route.isAlbum { actions.append(NamedAction(L10n.goToAlbum.text) { go { if case .goToAlbum = $0 { true } else { false } } }) }
        if route.isArtist {
            // It is their own page.
        } else if track.artists.count > 1 {
            for artist in track.artists { actions.append(NamedAction(L10n.goToArtist.text(artist.name)) { root.open(artist.route) }) }
        } else if !track.artist.isEmpty {
            actions.append(NamedAction(L10n.goToArtist.text(track.artist)) { go { if case .goToArtist = $0 { true } else { false } } })
        }
        return actions
    }

    /// Da la orden del menú, si el menú la tiene.
    private func go(_ isIt: (MenuCommand) -> Bool) {
        let target = LibraryTarget.track(track, route: route)
        if let command = root.menuCommands(for: target).joined().first(where: isIt) { root.perform(command, on: target) }
    }
}

/// Apart because adding or removing it from the selection depends on whether the row is selected.
private struct RowActions: ViewModifier {
    /// `nil`: everything the menu has, which means asking for every row that appears. Only with VoiceOver on.
    let actions: [NamedAction]?
    let track: TrackRow
    let route: Route
    let root: RootModel
    let toggleSelection: (@MainActor () -> Void)?

    @Environment(\.isRowSelected) private var isSelected

    func body(content: Content) -> some View {
        let toggle = toggleSelection.map { toggle in [NamedAction((isSelected ? L10n.selectionRemove : .selectionAdd).text, run: toggle)] } ?? []
        let element = content.accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        if let actions { element.accessibilityActions(actions + toggle) } else {
            element.modifier(MenuActions(target: .track(track, route: route), root: root, skipsPlay: true, others: toggle))
        }
    }
}

/// Lo que se ve en la fila y no hace falta oír en cada una: VoiceOver lo guarda en «Más contenido».
private extension AccessibilityCustomContentKey {
    static var album: AccessibilityCustomContentKey { AccessibilityCustomContentKey(Text(verbatim: L10n.columnAlbum.text), id: "album") }
    static var trackNumber: AccessibilityCustomContentKey { AccessibilityCustomContentKey(Text(verbatim: L10n.trackNumber.text), id: "number") }
}
