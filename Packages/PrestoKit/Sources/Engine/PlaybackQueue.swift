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
    /// Las que ha puesto la reproducción automática, y no el usuario.
    private var autoplayIDs: Set<QueueItem.ID> = []
    private var currentWasHeard = false
    private var nextID: UInt64 = 0

    public init() {}

    public var isEmpty: Bool { current == nil && previous.isEmpty && upcoming.isEmpty }

    // MARK: Cargar

    /// Sustituye la lista. Con el aleatorio puesto suena primero la elegida y el resto se baraja.
    public mutating func load(_ tracks: [PlayableTrack], startingAt index: Int, using rng: inout some RandomNumberGenerator) {
        clear()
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
        autoplayIDs = []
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
            upcoming = previous.isEmpty || last.track.kind != .station ? previous + [last] : previous
            previous = []
            leaveCurrent()
        } else {
            previous += setCurrentAside()
        }
        current = upcoming.removeFirst()
        return true
    }

    /// Vuelve a la anterior de la lista. Con «repetir todo», de la primera se va a la última: es la
    /// que acaba de sonar al dar la vuelta. Devuelve `false` si no hay adónde volver.
    @discardableResult
    public mutating func goBack() -> Bool {
        if previous.isEmpty, repeatMode == .all, let leaving = current, let last = upcoming.popLast() {
            previous = [leaving] + upcoming
            upcoming = []
            leaveCurrent()
            current = last
            return true
        }
        guard let target = previous.popLast() else { return false }
        upcoming.insert(contentsOf: setCurrentAside(), at: 0)
        current = target
        return true
    }

    /// Va directamente a una pista de la cola, hacia delante o hacia atrás. Las que se saltan se conservan.
    @discardableResult
    public mutating func jump(to id: QueueItem.ID) -> Bool {
        if current?.id == id { return true }
        if let i = upcoming.firstIndex(where: { $0.id == id }) {
            previous += setCurrentAside()
            previous.append(contentsOf: upcoming[..<i])
            current = upcoming[i]
            upcoming.removeSubrange(...i)
            return true
        }
        if let i = previous.firstIndex(where: { $0.id == id }) {
            let between = previous[(i + 1)...] + setCurrentAside()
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

    /// Con la lista acabada, deja todo pendiente otra vez, listo para sonar desde la primera. Es lo que
    /// ya se enseña; hace falta antes de tocar ese orden. Si se ha añadido algo después de acabar,
    /// lo pendiente es eso y no cambia nada.
    public mutating func rewind() {
        guard current == nil, upcoming.isEmpty else { return }
        upcoming = previous
        previous = []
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

    /// Al final de lo que ha puesto el usuario, por delante de lo que haya añadido la reproducción automática.
    public mutating func append(_ tracks: [PlayableTrack]) {
        let items = tracks.map { makeItem($0) }, automatic = upcoming.suffix(autoplayCount)
        if isShuffled {
            let pending = Set(automatic.map(\.id))
            originalOrder.insert(contentsOf: items, at: originalOrder.firstIndex { pending.contains($0.id) } ?? originalOrder.count)
        }
        upcoming.insert(contentsOf: items, at: automatic.startIndex)
    }

    /// Lo que faltaba de la lista que suena, que no había llegado entera. Va al final; con el aleatorio puesto,
    /// repartido al azar entre lo pendiente, como si se hubiera barajado todo junto. Lo que el usuario haya puesto
    /// justo a continuación sigue delante.
    public mutating func appendRest(_ tracks: [PlayableTrack], using rng: inout some RandomNumberGenerator) {
        guard isShuffled else { return append(tracks) }
        let items = tracks.map { makeItem($0) }
        originalOrder.append(contentsOf: items)
        mix(items, using: &rng)
    }

    /// Una canción de una lista que ha acabado de llegar.
    public struct Arrival: Sendable {
        public let track: PlayableTrack
        /// Faltaba al poner la lista.
        public let isNew: Bool

        public init(track: PlayableTrack, isNew: Bool) { (self.track, self.isNew) = (track, isNew) }
    }

    /// Lo mismo con una lista que suena en otro orden que el de llegada: `list` es toda ella, en ese orden, y cada
    /// una de las que faltaban entra delante de la que le sigue. Las que irían antes de la que suena quedan por
    /// detrás, como al empezar por en medio. Con el aleatorio puesto se mezclan, y ese es su sitio al quitarlo.
    public mutating func appendRest(of list: [Arrival], using rng: inout some RandomNumberGenerator) {
        let loaded = (isShuffled ? originalOrder : previous + [current].compactMap(\.self) + upcoming).filter { loadedIDs.contains($0.id.rawValue) }
        // La misma canción puede salir varias veces: se van gastando por orden.
        var known = Dictionary(grouping: loaded.reversed(), by: \.track.id)
        var before: [QueueItem.ID: [QueueItem]] = [:], waiting: [QueueItem] = [], added: [QueueItem] = []
        for arrival in list {
            if arrival.isNew {
                let item = makeItem(arrival.track)
                waiting.append(item)
                added.append(item)
            } else if let next = known[arrival.track.id]?.popLast() {
                before[next.id] = waiting
                waiting = []
            }
        }
        func filled(_ items: [QueueItem]) -> [QueueItem] { items.flatMap { (before[$0.id] ?? []) + [$0] } }
        if isShuffled {
            originalOrder = filled(originalOrder) + waiting
            mix(added, using: &rng)
        } else {
            previous = filled(previous) + (current.flatMap { before[$0.id] } ?? [])
            upcoming = filled(upcoming) + waiting
        }
    }

    /// Reparte al azar entre lo pendiente de la lista.
    private mutating func mix(_ items: [QueueItem], using rng: inout some RandomNumberGenerator) {
        let items = items.shuffled(using: &rng)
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

    /// Mueve una pista pendiente. `index` es su posición final dentro de `upcoming`, sin contar, con
    /// la lista acabada, la primera: esa se enseña como la actual.
    @discardableResult
    public mutating func moveUpcoming(_ id: QueueItem.ID, to index: Int) -> Bool {
        rewind()
        let first = current == nil ? 1 : 0
        guard let from = upcoming.firstIndex(where: { $0.id == id }), from >= first else { return false }
        let item = upcoming.remove(at: from)
        let target = min(max(index, 0) + first, upcoming.count)
        upcoming.insert(item, at: target)
        return target != from
    }

    /// Quita lo que ha puesto el usuario; lo de la reproducción automática se va apagándola. Con la lista acabada se queda
    /// la primera, que se enseña como la actual.
    public mutating func clearUpcoming() {
        rewind()
        let gone = Set(upcoming.dropLast(autoplayCount).dropFirst(current == nil ? 1 : 0).map(\.id))
        upcoming.removeAll { gone.contains($0.id) }
        originalOrder.removeAll { gone.contains($0.id) }
    }

    public mutating func clearHistory() { history = [] }

    // MARK: Reproducción automática

    /// Cuántas de las últimas pendientes ha puesto la reproducción automática. Una que el usuario haya dejado delante de
    /// una suya ya no cuenta: está donde la ha querido.
    public var autoplayCount: Int { autoplayIDs.isEmpty ? 0 : upcoming.reversed().prefix { autoplayIDs.contains($0.id) }.count }

    /// La ha puesto la reproducción automática.
    public func isAutoplay(_ id: QueueItem.ID) -> Bool { autoplayIDs.contains(id) }

    /// Detrás de todo lo demás.
    public mutating func appendAutoplay(_ tracks: [PlayableTrack]) {
        let items = tracks.map { makeItem($0) }
        autoplayIDs.formUnion(items.map(\.id))
        upcoming.append(contentsOf: items)
        if isShuffled { originalOrder.append(contentsOf: items) }
    }

    /// Quita las que aún no han sonado, y las devuelve.
    @discardableResult
    public mutating func removeAutoplay() -> [PlayableTrack] {
        let items = upcoming.suffix(autoplayCount), gone = Set(items.map(\.id))
        upcoming.removeLast(gone.count)
        originalOrder.removeAll { gone.contains($0.id) }
        return items.map(\.track)
    }

    // MARK: Aleatorio

    /// Al ponerlo baraja solo lo pendiente, y lo de la reproducción automática sigue al final. Al quitarlo, sigue desde la actual en el orden original.
    public mutating func setShuffled(_ on: Bool, using rng: inout some RandomNumberGenerator) {
        guard on != isShuffled else { return }
        isShuffled = on
        // Con la lista acabada no quedaba nada que barajar, y volvía a sonar en el orden de siempre.
        rewind()
        if on {
            originalOrder = previous + [current].compactMap(\.self) + upcoming
            upcoming[..<(upcoming.count - autoplayCount)].shuffle(using: &rng)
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

    /// Deja la actual para poner otra. Devuelve lo que hay que guardar en la lista: una emisora no se guarda,
    /// que ni se acaba ni puede ir en el sistema entre canciones.
    private mutating func setCurrentAside() -> [QueueItem] {
        guard let leaving = current else { return [] }
        leaveCurrent()
        guard leaving.track.kind == .station else { return [leaving] }
        originalOrder.removeAll { $0.id == leaving.id }
        return []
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
