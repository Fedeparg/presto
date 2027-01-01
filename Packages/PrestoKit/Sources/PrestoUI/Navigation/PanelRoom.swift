import CoreGraphics

/// Sitio para la página con un panel abierto. En una ventana estrecha no caben la barra lateral y el panel: quedaría
/// una página de 250 puntos. Al abrir el panel se pliega la barra, y vuelve al cerrarlo o cuando ya caben.
///
/// Una columna después de la otra, nunca las dos a la vez: si la barra vuelve antes de que el panel se haya ido, el
/// sistema ensancha la ventana. Y como con el panel (`PanelPresentation`), el sistema contesta al acabar cada
/// animación: si entretanto se ha pedido otra cosa, su respuesta es de la anterior.
struct PanelRoom {
    enum Report: Equatable {
        /// La ha enseñado u ocultado quien usa la app.
        case chosen
        /// Igual, pero la barra estaba plegada para hacerle sitio al panel: manda lo último que se ha pedido.
        case takesPanelPlace
        /// Respuesta atrasada: hay que volver a pedir lo que toca.
        case outdated
    }

    /// Con menos, en la página no cabe la cápsula con sus botones. Es, más o menos, lo que deja un panel en la
    /// ventana mínima sin barra lateral.
    static let minimumPage: CGFloat = 480
    /// Lo que se espera a la respuesta del sistema. Pasado ese tiempo, o en cuanto contesta, el cambio es de quien usa
    /// la app.
    static let patience = Duration.seconds(1)

    /// Lo que medía la barra al plegarla: plegada ya no mide nada.
    private var foldedWidth: CGFloat?
    /// Lo último que se ha pedido, mientras se espera respuesta.
    private var changed: ContinuousClock.Instant?
    /// Se ha pedido sin que hubiera contestado a lo anterior: su próxima respuesta puede ser de cualquiera de las dos.
    private var isOverlapped = false

    /// Si hay que enseñar u ocultar la barra lateral, o `nil` si se queda como está.
    /// - Parameters:
    ///   - panel: ancho del panel, o `nil` si no hay ninguno abierto.
    ///   - isPanelGone: su columna ya no está en pantalla.
    mutating func showsSidebar(isShown: Bool, window: CGFloat, sidebar: CGFloat, panel: CGFloat?, isPanelGone: Bool, now: ContinuousClock.Instant = .now) -> Bool? {
        let fits = panel.map { window - (foldedWidth ?? sidebar) - $0 >= Self.minimumPage }
        if foldedWidth != nil, fits ?? isPanelGone {
            foldedWidth = nil
            asked(at: now)
            return true
        }
        guard isShown, fits == false else { return nil }
        foldedWidth = sidebar
        asked(at: now)
        return false
    }

    private mutating func asked(at now: ContinuousClock.Instant) {
        isOverlapped = isWaiting(at: now)
        changed = now
    }

    /// El sistema aún no ha contestado a lo último que se le ha pedido.
    var isUnanswered: Bool { changed != nil }

    private func isWaiting(at now: ContinuousClock.Instant) -> Bool { changed.map { $0.duration(to: now) < Self.patience } ?? false }

    /// El sistema dice que la barra está como se ha pedido.
    mutating func confirm() {
        if !isOverlapped { changed = nil }
    }

    /// El sistema dice que la barra está de otra forma que la pedida.
    mutating func report(isShown: Bool, now: ContinuousClock.Instant = .now) -> Report {
        if isWaiting(at: now) { return .outdated }
        guard isShown, foldedWidth != nil else { return .chosen }
        foldedWidth = nil
        return .takesPanelPlace
    }
}
