/// Mueve la ventana principal desde código, para guiones de medición y pruebas.
///
/// Sigue el mismo camino que los clics del usuario, así que las medidas `page.paint`
/// son equivalentes. Si no hay ninguna ventana abierta, no hace nada.
@MainActor
public enum UIAutomation {
    /// La última ventana que ha aparecido.
    static weak var root: RootModel?

    /// Como pulsar una sección en la barra lateral.
    public static func select(section: Route) { root?.select(section: section) }
    /// Como pulsar una tarjeta.
    public static func open(_ route: Route) { root?.open(route) }
    /// Como ⌘[ o el botón de volver.
    public static func goBack() { root?.goBack() }
    /// Como ⌘].
    public static func goForward() { root?.goForward() }
}
