import Observation

/// Lo que se puede ordenar de una canción y no llega con ella. Cada una, con el identificador de su fila.
public struct SongFacts: Equatable, Sendable {
    public enum Kind: Sendable { case favorites, plays }

    public var favorites: Set<String>
    public var plays: [String: Int]

    public init(favorites: Set<String> = [], plays: [String: Int] = [:]) {
        self.favorites = favorites
        self.plays = plays
    }
}

/// Cuántas veces ha sonado cada canción de la biblioteca, con el identificador de su fila.
///
/// Llegan de una vez y después que las canciones. Van aparte para que entonces solo se repinte esa columna.
@MainActor
@Observable
public final class PlayCounts {
    public private(set) var counts: [String: Int] = [:]
    /// Hay algo que enseñar. Aparte, para que la tabla sepa si lleva la columna sin repintarse con cada cuenta.
    public private(set) var isKnown = false

    public init() {}

    public func set(_ new: [String: Int]) {
        guard new != counts else { return }
        counts = new
        if isKnown == new.isEmpty { isKnown.toggle() }
    }
}
