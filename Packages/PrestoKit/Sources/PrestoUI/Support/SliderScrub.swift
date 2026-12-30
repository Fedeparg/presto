/// Un deslizador que mueve la canción. Con el ratón, el salto espera a que suelte; con el teclado o
/// VoiceOver no hay nada que soltar y se salta en el acto.
struct SliderScrub: Equatable {
    /// Por dónde va el arrastre, de 0 a 1. `nil` si no lo hay.
    private(set) var dragged: Double?
    private var isEditing = false

    /// El deslizador se ha movido. Devuelve adónde hay que saltar ya, si es que hay que hacerlo.
    mutating func move(to fraction: Double) -> Double? {
        guard isEditing else { return fraction }
        dragged = fraction
        return nil
    }

    /// Ha empezado o ha acabado el arrastre. Al acabar, devuelve adónde saltar.
    mutating func editingChanged(_ editing: Bool) -> Double? {
        isEditing = editing
        guard !editing else { return nil }
        defer { dragged = nil }
        return dragged
    }
}
