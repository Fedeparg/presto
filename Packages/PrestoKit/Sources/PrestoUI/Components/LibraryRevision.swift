import Observation

/// Cuántas veces ha cambiado la biblioteca, por una orden de aquí o porque lo ha traído la
/// sincronización. No dice qué ha cambiado: es para vistas sueltas que enseñan lo que ya está, no para listas.
@MainActor
@Observable
public final class LibraryRevision {
    public private(set) var value = 0

    public init() {}

    public func bump() { value += 1 }
}
