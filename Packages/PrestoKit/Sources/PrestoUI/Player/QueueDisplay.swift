import Foundation

/// Una entrada de la cola de reproducción.
public struct QueueEntry: Identifiable, Hashable, Sendable {
    /// Identificador de la entrada, único en toda la cola. No es el de la canción: la misma
    /// canción puede estar dos veces. Una entrada lo conserva mientras exista, también al
    /// moverla o cuando pasa de «a continuación» a sonar y de ahí al historial.
    public var id: String
    public var title: String
    public var artist: String
    public var album: String?
    public var artwork: ArtworkSpec?
    public var durationMs: Int?
    public var isExplicit: Bool
    /// La ha puesto la reproducción automática, y no el usuario.
    public var isAutoplay: Bool

    public init(id: String, title: String, artist: String, album: String? = nil, artwork: ArtworkSpec? = nil, durationMs: Int? = nil, isExplicit: Bool = false, isAutoplay: Bool = false) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.artwork = artwork
        self.durationMs = durationMs
        self.isExplicit = isExplicit
        self.isAutoplay = isAutoplay
    }

    /// Entrada para una canción de una página. En un álbum las canciones no traen carátula
    /// propia: se puede dar la de la cabecera en `artwork`.
    public init(id: String, track: TrackRow, artwork: ArtworkSpec? = nil) {
        self.init(
            id: id, title: track.title, artist: track.artist, album: track.album, artwork: track.artwork ?? artwork,
            durationMs: track.durationMs, isExplicit: track.isExplicit
        )
    }
}

/// Dónde entra en «a continuación» lo que se añade.
public enum QueuePlace: Hashable, Sendable {
    /// Justo después de lo que suena.
    case next
    /// Al final de lo que ha puesto el usuario, delante de lo que haya añadido la reproducción automática.
    case last
    /// Debajo de la última que se ve, donde se ha soltado. Con la lista acabada no es lo mismo que `last`: lo que se
    /// enseña vuelve a estar pendiente, y esto va detrás.
    case bottom
    /// Delante de esta entrada: donde se ha soltado lo que se arrastraba.
    case before(QueueEntry.ID)

    public init(next: Bool) { self = next ? .next : .last }
}

/// La cola tal como la pinta su panel. La de verdad es `PlaybackQueue`, del motor.
public struct QueueDisplay: Hashable, Sendable {
    /// Lo que ya ha sonado, de lo más antiguo a lo más reciente.
    public private(set) var history: [QueueEntry]
    /// Lo que suena. No sale en el panel, que solo lista lo anterior y lo siguiente.
    public private(set) var current: QueueEntry?
    /// Lo que sonará después, en orden de reproducción (ya barajado si está en aleatorio).
    public private(set) var upcoming: [QueueEntry]
    /// De dónde sale la cola, p. ej. el título del álbum. Se pinta como «De …» bajo el título del panel.
    public var sourceTitle: String?

    public init(history: [QueueEntry] = [], current: QueueEntry? = nil, upcoming: [QueueEntry] = [], sourceTitle: String? = nil) {
        self.history = history
        self.current = current
        self.upcoming = upcoming
        self.sourceTitle = sourceTitle
    }

    /// Cuántas de las últimas ha puesto la reproducción automática. Las que el usuario haya dejado delante de una suya no cuentan.
    var autoplayCount: Int { upcoming.reversed().prefix(while: \.isAutoplay).count }

    // Todas las operaciones devuelven si han cambiado algo. Una entrada que ya no está (la
    // canción ha avanzado mientras el usuario hacía clic) no es un error: no pasa nada.

    /// Quita una entrada de «a continuación».
    @discardableResult
    public mutating func remove(_ id: QueueEntry.ID) -> Bool {
        guard let index = upcoming.firstIndex(where: { $0.id == id }) else { return false }
        upcoming.remove(at: index)
        return true
    }

    /// Mueve una entrada de «a continuación» justo delante de otra, o al final si `target` es `nil`.
    @discardableResult
    public mutating func move(_ id: QueueEntry.ID, before target: QueueEntry.ID?) -> Bool {
        guard id != target, let from = upcoming.firstIndex(where: { $0.id == id }) else { return false }
        var destination = upcoming.count
        if let target {
            guard let index = upcoming.firstIndex(where: { $0.id == target }) else { return false }
            destination = index
        }
        // Al sacarla, lo que va detrás se adelanta un puesto.
        if destination > from { destination -= 1 }
        guard destination != from else { return false }
        upcoming.insert(upcoming.remove(at: from), at: destination)
        return true
    }

    /// Hay algo pendiente que ha puesto el usuario.
    var hasOwnUpcoming: Bool { upcoming.count > autoplayCount }

    /// Quita lo que ha puesto el usuario. Lo de la reproducción automática se va apagándola.
    @discardableResult
    public mutating func clearUpcoming() -> Bool {
        guard hasOwnUpcoming else { return false }
        upcoming.removeFirst(upcoming.count - autoplayCount)
        return true
    }

    /// Pone una entrada como actual. Si está más adelante, lo que se salta pasa al historial;
    /// si está en el historial, lo que había después vuelve a «a continuación».
    @discardableResult
    public mutating func jump(to id: QueueEntry.ID) -> Bool {
        if let index = upcoming.firstIndex(where: { $0.id == id }) {
            if let current { history.append(current) }
            history.append(contentsOf: upcoming[..<index])
            current = upcoming[index]
            upcoming.removeFirst(index + 1)
            return true
        }
        if let index = history.firstIndex(where: { $0.id == id }) {
            let replayed = history[(index + 1)...] + (current.map { [$0] } ?? [])
            upcoming.insert(contentsOf: replayed, at: 0)
            current = history[index]
            history.removeSubrange(index...)
            return true
        }
        return false
    }

    /// Es otra cola, o la misma barajada: nada que ver con avanzar, añadir, quitar o mover algo.
    func isRearrangement(of old: QueueDisplay) -> Bool {
        guard !upcoming.isEmpty, !old.upcoming.isEmpty else { return false }
        let places = Dictionary(old.upcoming.enumerated().map { ($1.id, $0) }) { first, _ in first }
        let kept = upcoming.compactMap { places[$0.id] }
        // Mover una entrada, o varias seguidas, rompe el orden en un solo sitio.
        return kept.isEmpty || zip(kept, kept.dropFirst()).lazy.filter { $0 > $1 }.count > 1
    }

    /// How many rows its list takes in one go: more than 200, and the system's table calls itself. It warns that this will
    /// close the app one day. Adding them to a list that already has rows is fine.
    static let listLimit = 190

    var isLong: Bool { history.count + upcoming.count > Self.listLimit }

    /// What is around what comes next, with `listLimit` rows at most.
    /// - Parameter isComplete: with everything that comes next.
    func nearby(isComplete: Bool) -> QueueDisplay {
        guard isLong else { return self }
        let side = Self.listLimit / 2
        return QueueDisplay(history: history.suffix(side), current: current, upcoming: isComplete ? upcoming : Array(upcoming.prefix(side)), sourceTitle: sourceTitle)
    }

    /// How much of a long queue its list has. What comes next goes in first, and then what has been played: both at once make the table
    /// call itself too.
    enum Reach { case nearby, upcoming, all }

    /// Where its list goes from there. Each step evaluates it whole, so one that would add nothing is skipped.
    func reach(after reach: Reach) -> Reach {
        reach == .nearby && min(history.count, upcoming.count) > Self.listLimit / 2 ? .upcoming : .all
    }

    /// It is long, and its list would keep none of the rows it has for the old one. For one that is not a rearrangement.
    func sharesNoRows(with old: QueueDisplay) -> Bool {
        guard isLong, upcoming.isEmpty || old.upcoming.isEmpty else { return false }
        // Usually the song has just changed, and the last one played is one place further up.
        func has(_ last: QueueEntry?, in history: [QueueEntry]) -> Bool { last.map { last in history.last { $0.id == last.id } != nil } ?? false }
        return !has(old.history.last, in: history) && !has(history.last, in: old.history)
    }

    /// Añade entradas a «a continuación».
    public mutating func insert(_ entries: [QueueEntry], at place: QueuePlace) {
        upcoming.insert(contentsOf: entries, at: index(of: place))
    }

    /// Si la entrada delante de la que iba ya ha sonado, su sitio es el primero; si se ha quitado, el final.
    private func index(of place: QueuePlace) -> Int {
        switch place {
        case .next: 0
        case .last: upcoming.count - autoplayCount
        case .bottom: upcoming.count
        case .before(let id): upcoming.firstIndex { $0.id == id } ?? (current?.id == id || history.contains { $0.id == id } ? 0 : upcoming.count)
        }
    }
}
