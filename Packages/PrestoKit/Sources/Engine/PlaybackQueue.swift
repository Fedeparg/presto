/// Una pista dentro de la cola. La misma canción puede estar varias veces: las distingue `id`.
public struct QueueItem: Sendable, Hashable, Identifiable {
    public struct ID: Sendable, Hashable {
        /// Número de orden dentro de la sesión. Sirve para nombrar la entrada fuera del motor.
        public let rawValue: UInt64
    }

    public let id: ID
    public let track: PlayableTrack
}

public enum RepeatMode: String, Sendable, Hashable, Codable, CaseIterable {
    case off, one, all
}

/// Cola de reproducción: qué ha sonado, qué suena y qué viene. Es lógica pura, sin MusicKit.
///
/// - `previous`: lo que hay antes de la actual en la lista, haya sonado o no. Es adonde va «anterior».
/// - `upcoming`: lo que viene, ya en el orden en que va a sonar (también en aleatorio).
/// - `history`: lo que ha sonado de verdad, aunque fuera de otra lista. La más reciente, al final.
public struct PlaybackQueue: Sendable, Equatable {
    public static let historyLimit = 200

    public private(set) var previous: [QueueItem] = []
    public private(set) var current: QueueItem?
    public private(set) var upcoming: [QueueItem] = []
    public private(set) var history: [QueueItem] = []
    public private(set) var isShuffled = false
    public var repeatMode: RepeatMode = .off

    /// Orden original de la lista mientras el aleatorio está puesto, para poder volver a él.
    private var originalOrder: [QueueItem] = []
    /// Las que entraron con la lista, y no después: sus números de orden.
    private var loadedIDs: Range<UInt64> = 0..<0
    private var currentWasHeard = false
    private var nextID: UInt64 = 0

    public init() {}

    public var isEmpty: Bool { current == nil && previous.isEmpty && upcoming.isEmpty }

    // MARK: Cargar

    /// Sustituye la lista. Con el aleatorio puesto suena primero la elegida y el resto se baraja.
    public mutating func load(_ tracks: [PlayableTrack], startingAt index: Int, using rng: inout some RandomNumberGenerator) {
        leaveCurrent()
        previous = []
        upcoming = []
        originalOrder = []
        guard !tracks.isEmpty else { return }
        let firstID = nextID + 1
        let items = tracks.map { makeItem($0) }
        loadedIDs = firstID..<(nextID + 1)
        let start = min(max(index, 0), items.count - 1)
        current = items[start]
        if isShuffled {
            originalOrder = items
            var rest = items
            rest.remove(at: start)
            rest.shuffle(using: &rng)
            upcoming = rest
        } else {
            previous = Array(items[..<start])
            upcoming = Array(items[(start + 1)...])
        }
    }

    /// Vacía todo menos el historial.
    public mutating func clear() {
        leaveCurrent()
        previous = []
        upcoming = []
        originalOrder = []
    }

    // MARK: Moverse

    /// La actual ha sonado: cuando se deje, irá al historial.
    public mutating func markCurrentHeard() { currentWasHeard = current != nil }

    /// Las `count` siguientes, en orden. Con «repetir todo» da la vuelta a la lista.
    public func next(_ count: Int) -> [QueueItem] {
        var result = Array(upcoming.prefix(count))
        guard repeatMode == .all, let current else { return result }
        let lap = previous + [current] + upcoming
        var i = 0
        while result.count < count {
            result.append(lap[i % lap.count])
            i += 1
        }
        return result
    }

    /// Pasa a la siguiente. Devuelve `false` si no queda ninguna (y no cambia nada).
    @discardableResult
    public mutating func advance() -> Bool {
        if upcoming.isEmpty {
            guard repeatMode == .all, let last = current else { return false }
            upcoming = previous + [last]
            previous = []
            leaveCurrent()
        } else if let leaving = current {
            previous.append(leaving)
            leaveCurrent()
        }
        current = upcoming.removeFirst()
        return true
    }

    /// Vuelve a la anterior de la lista. Devuelve `false` si la actual es la primera.
    @discardableResult
    public mutating func goBack() -> Bool {
        guard let target = previous.popLast() else { return false }
        if let leaving = current { upcoming.insert(leaving, at: 0) }
        leaveCurrent()
        current = target
        return true
    }

    /// Va directamente a una pista de la cola, hacia delante o hacia atrás. Las que se saltan se conservan.
    @discardableResult
    public mutating func jump(to id: QueueItem.ID) -> Bool {
        if current?.id == id { return true }
        if let i = upcoming.firstIndex(where: { $0.id == id }) {
            if let current { previous.append(current) }
            leaveCurrent()
            previous.append(contentsOf: upcoming[..<i])
            current = upcoming[i]
            upcoming.removeSubrange(...i)
            return true
        }
        if let i = previous.firstIndex(where: { $0.id == id }) {
            let between = previous[(i + 1)...] + [current].compactMap(\.self)
            leaveCurrent()
            current = previous[i]
            upcoming.insert(contentsOf: between, at: 0)
            previous.removeSubrange(i...)
            return true
        }
        return false
    }

    /// Se ha acabado la lista: no queda actual, pero se puede volver a empezar con `restart()`.
    public mutating func finish() {
        if let current { previous.append(current) }
        leaveCurrent()
        previous += upcoming
        upcoming = []
    }

    /// Vuelve al principio de la lista.
    @discardableResult
    public mutating func restart() -> Bool {
        let all = previous + [current].compactMap(\.self) + upcoming
        guard let first = all.first else { return false }
        leaveCurrent()
        previous = []
        current = first
        upcoming = Array(all.dropFirst())
        return true
    }

    // MARK: Editar

    /// Justo después de la actual, por delante de lo que ya hubiera.
    public mutating func playNext(_ tracks: [PlayableTrack]) {
        let items = tracks.map { makeItem($0) }
        upcoming.insert(contentsOf: items, at: 0)
        if isShuffled {
            let at = originalOrder.firstIndex { $0.id == current?.id }.map { $0 + 1 } ?? 0
            originalOrder.insert(contentsOf: items, at: at)
        }
    }

    public mutating func append(_ tracks: [PlayableTrack]) {
        let items = tracks.map { makeItem($0) }
        upcoming.append(contentsOf: items)
        if isShuffled { originalOrder.append(contentsOf: items) }
    }

    /// Lo que faltaba de la lista que suena, que no había llegado entera. Va al final; con el aleatorio puesto,
    /// repartido al azar entre lo pendiente, como si se hubiera barajado todo junto. Lo que el usuario haya puesto
    /// justo a continuación sigue delante.
    public mutating func appendRest(_ tracks: [PlayableTrack], using rng: inout some RandomNumberGenerator) {
        guard isShuffled else { return append(tracks) }
        var items = tracks.map { makeItem($0) }
        originalOrder.append(contentsOf: items)
        items.shuffle(using: &rng)
        let first = upcoming.firstIndex { loadedIDs.contains($0.id.rawValue) } ?? upcoming.count
        // Lo que ya estaba conserva su orden: solo se decide al azar en qué huecos entra lo nuevo.
        var isNew = Array(repeating: false, count: upcoming.count - first) + Array(repeating: true, count: items.count)
        isNew.shuffle(using: &rng)
        var old = upcoming[first...].makeIterator(), new = items.makeIterator()
        upcoming = upcoming[..<first] + isNew.compactMap { $0 ? new.next() : old.next() }
    }

    /// Quita una pista de lo pendiente o de lo anterior. La actual no se puede quitar.
    @discardableResult
    public mutating func remove(_ id: QueueItem.ID) -> Bool {
        guard current?.id != id else { return false }
        let before = previous.count + upcoming.count
        upcoming.removeAll { $0.id == id }
        previous.removeAll { $0.id == id }
        originalOrder.removeAll { $0.id == id }
        return previous.count + upcoming.count != before
    }

    /// Mueve una pista pendiente. `index` es su posición final dentro de `upcoming`.
    @discardableResult
    public mutating func moveUpcoming(_ id: QueueItem.ID, to index: Int) -> Bool {
        guard let from = upcoming.firstIndex(where: { $0.id == id }) else { return false }
        let item = upcoming.remove(at: from)
        let target = min(max(index, 0), upcoming.count)
        upcoming.insert(item, at: target)
        return target != from
    }

    public mutating func clearUpcoming() {
        let gone = Set(upcoming.map(\.id))
        upcoming = []
        originalOrder.removeAll { gone.contains($0.id) }
    }

    public mutating func clearHistory() { history = [] }

    // MARK: Aleatorio

    /// Al ponerlo baraja solo lo pendiente. Al quitarlo, sigue desde la actual en el orden original.
    public mutating func setShuffled(_ on: Bool, using rng: inout some RandomNumberGenerator) {
        guard on != isShuffled else { return }
        isShuffled = on
        if on {
            originalOrder = previous + [current].compactMap(\.self) + upcoming
            upcoming.shuffle(using: &rng)
            return
        }
        if let i = originalOrder.firstIndex(where: { $0.id == current?.id }) {
            previous = Array(originalOrder[..<i])
            upcoming = Array(originalOrder[(i + 1)...])
        } else {
            // Sin actual (lista acabada o vacía): se recupera el orden tal cual.
            let pending = Set(upcoming.map(\.id))
            previous = originalOrder.filter { !pending.contains($0.id) }
            upcoming = originalOrder.filter { pending.contains($0.id) }
        }
        originalOrder = []
    }

    // MARK: Interno

    private mutating func makeItem(_ track: PlayableTrack) -> QueueItem {
        nextID += 1
        return QueueItem(id: .init(rawValue: nextID), track: track)
    }

    private mutating func leaveCurrent() {
        if currentWasHeard, let current {
            history.append(current)
            if history.count > Self.historyLimit { history.removeFirst(history.count - Self.historyLimit) }
        }
        currentWasHeard = false
        current = nil
    }
}
