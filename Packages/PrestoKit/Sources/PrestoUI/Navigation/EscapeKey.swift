import SwiftUI

/// Quién se lleva Escape.
enum EscapeTarget: Equatable {
    /// Otro: un aviso abierto, o el campo de Buscar o el de la página mientras se escribe en ellos.
    case other
    /// La letra a pantalla completa, que tapa todo lo demás.
    case fullScreenLyrics
    /// Con el cursor fuera del campo, la selección o lo escrito en Buscar.
    case search
    case volume, queue, lyrics
    /// Las canciones elegidas en la lista que se ve, cuando ya no queda nada abierto que cerrar.
    case selection
    /// Lo que se busca en la página: detrás de lo elegido, como en Buscar.
    case filter
    case nothing
}

/// El estado de una ventana que sabe qué se cierra con Escape.
@MainActor
protocol EscapeHandling: AnyObject {
    var takesEscape: Bool { get }
    func escape()
}

extension RootModel: EscapeHandling {
    /// Sale del estado de la ventana, no de cómo se presente cada panel ni de dónde esté el foco.
    var escapeTarget: EscapeTarget {
        if editing.prompt != nil { return .other }
        if isLyricsFullScreen { return .fullScreenLyrics }
        if navigation.current.route == .search {
            if search.isFieldFocused { return .other }
            if search.hasSomethingToEscape { return .search }
        }
        let page = page(for: navigation.current)
        if page.isFilterFocused { return .other }
        let panel: EscapeTarget? = isQueueVisible ? .queue : isLyricsVisible ? .lyrics : nil
        // Abierto pero sin poder controlar el volumen, el deslizador no se ve.
        let isVolumeShown = isVolumeExpanded && player?.volume != nil && player?.canChangeVolume == true
        if isVolumeShown, isVolumeNewest || panel == nil { return .volume }
        if let panel { return panel }
        // Lo último: los paneles se siguen cerrando como siempre, haya o no una fila elegida.
        return !(shownArtist ?? page).selection.isEmpty ? .selection : page.request.filter.isEmpty ? .nothing : .filter
    }

    /// Si la tecla es para Presto. Con nada que cerrar también se la queda, para que el sistema no
    /// pite, salvo en la pantalla completa de macOS: allí Escape saca a la ventana de ella.
    var takesEscape: Bool {
        switch escapeTarget {
        case .other: false
        case .nothing: !isWindowFullScreen
        case .fullScreenLyrics, .search, .volume, .queue, .lyrics, .selection, .filter: true
        }
    }

    func escape() {
        switch escapeTarget {
        case .other, .nothing: break
        case .fullScreenLyrics: toggleLyricsFullScreen()
        case .search: _ = search.escape()
        case .volume: isVolumeExpanded = false
        case .queue: toggleQueue()
        case .lyrics: toggleLyrics()
        case .selection: (shownArtist ?? page(for: navigation.current)).clearSelection()
        case .filter: page(for: navigation.current).filter("")
        }
    }
}

extension MiniPlayerModel: EscapeHandling {
    /// Siempre: sin nada que cerrar también se la queda, para que el sistema no pite. Esta ventana no tiene
    /// pantalla completa de la que salir.
    var takesEscape: Bool { true }

    /// De uno en uno: primero el volumen desplegado, luego el panel. Sin volumen que cambiar no se ve, aunque
    /// se quedara desplegado.
    func escape() {
        if isVolumeExpanded, player.volume != nil { isVolumeExpanded = false } else { panel.map(toggle) }
    }
}

extension InfoModel: EscapeHandling {
    var takesEscape: Bool { true }
    func escape() { close() }
}

/// Escape en toda la ventana, esté donde esté el foco: la acción de cancelar del sistema.
///
/// Desactivada, la tecla sigue su camino hasta quien le toque. Los menús, avisos y ventanas
/// emergentes no pasan por aquí: reciben el teclado antes que la ventana.
struct EscapeKey<Model: EscapeHandling>: View {
    let model: Model

    var body: some View {
        Button(L10n.cancel.text) { model.escape() }
            .keyboardShortcut(.cancelAction)
            .disabled(!model.takesEscape)
            // Solo existe para el teclado: ni se ve, ni se llega con el tabulador, ni la lee VoiceOver.
            .buttonStyle(.plain)
            .focusable(false)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
