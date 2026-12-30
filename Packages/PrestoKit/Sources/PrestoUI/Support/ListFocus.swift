/// Cuándo una lista de canciones pide el foco del teclado al cambiar su selección.
enum ListFocus {
    /// Solo si no lo tiene ya: volver a pedirlo lo suelta y lo recupera, y un clic que llegue entre
    /// medias (el segundo de un doble clic) se puede perder.
    ///
    /// - Parameter request: pone a `true` el `@FocusState` de la lista. Aparte, para poder contarlo.
    static func follow<Selection>(selection: Selection?, isFocused: Bool, request: () -> Void) {
        if selection != nil, !isFocused { request() }
    }
}
