/// Trozo de la cola que se le da al reproductor del sistema: la anterior, la actual y las
/// dos siguientes, que luego se completan hasta ocho. La cola completa vive en `PlaybackQueue`.
///
/// Una ventana corta arranca igual de rápido con un álbum que con una lista de mil canciones,
/// y permite que el aleatorio, mover o quitar no obliguen a rehacer la cola del sistema.
struct QueueWindow: Equatable {
    struct Slot: Equatable {
        /// `nil` en la canción preparada por si se pulsa: no forma parte de la cola del usuario.
        var item: QueueItem.ID?
        var track: PlayableTrack
    }

    struct Edit: Equatable {
        var range: Range<Int>
        var slots: [Slot]
    }

    static let lookahead = 2
    /// Las que se dejan detrás al retocarla con una canción ya sonando. Pasando canciones seguidas, para la que no esté aquí
    /// hay que esperar a que el servicio la acepte (de 30 a 320 ms). Con cuatro se acababan a la quinta «siguiente».
    static let refill = 8
    /// Entradas ya pasadas que se dejan acumular antes de podarlas.
    static let maxBehind = 6

    /// Copia de lo que tiene el reproductor, en el mismo orden. Se casan por posición: el sistema
    /// cambia los identificadores de las entradas y convierte los de biblioteca en los del catálogo.
    var slots: [Slot] = []
    /// Posición de la actual en `slots`.
    var index = 0

    var isEmpty: Bool { slots.isEmpty }
    var preparedIndex: Int? { slots.firstIndex { $0.item == nil } }

    func position(of id: QueueItem.ID, near origin: Int) -> Int? {
        slots.indices.filter { slots[$0].item == id }.min { abs($0 - origin) < abs($1 - origin) }
    }

    /// Cambios mínimos para que lo que rodea a la actual coincida con la cola. No toca la
    /// actual ni lo que ya está bien puesto: la siguiente puede estar precargada.
    /// Los cambios se aplican en orden; van de atrás hacia delante para no mover índices.
    func edits(for queue: PlaybackQueue, prepared: PlayableTrack?, lookahead: Int = Self.lookahead) -> [Edit] {
        guard slots.indices.contains(index) else { return [] }
        var edits: [Edit] = []

        // La preparada va pegada a la actual: el sistema solo precarga la inmediatamente siguiente.
        var wanted = queue.next(lookahead).map { Slot(item: $0.id, track: $0.track) }
        if let prepared { wanted.insert(Slot(item: nil, track: prepared), at: 0) }
        let tail = Array(slots[(index + 1)...])
        if tail != wanted {
            let head = zip(tail, wanted).prefix { $0 == $1 }.count
            let shared = min(tail.count, wanted.count) - head
            let end = zip(tail.reversed(), wanted.reversed()).prefix { $0 == $1 }.prefix(shared).count
            edits.append(Edit(range: (index + 1 + head)..<(slots.count - end), slots: Array(wanted[head..<(wanted.count - end)])))
        }

        // Nunca se inserta en la posición 0: el servicio de audio del sistema se cierra con una
        // excepción («Invalid parameter not satisfying: contentItemID.length > 0»). Si la actual
        // es la primera, se queda sin anterior hasta la siguiente cola nueva.
        if index > 0, let before = queue.previous.last, slots[index - 1].item != before.id {
            edits.append(Edit(range: index..<index, slots: [Slot(item: before.id, track: before.track)]))
        } else if index > 0, queue.previous.isEmpty {
            edits.append(Edit(range: 0..<index, slots: []))
        } else if index > Self.maxBehind {
            edits.append(Edit(range: 0..<(index - 1), slots: []))
        }
        return edits
    }

    /// Si la actual se acaba ahora, entra la que toca: lo que falte por cambiar puede esperar.
    /// - Parameter ignoringPrepared: la preparada no da tiempo a que entre sola.
    func hasRightNext(for queue: PlaybackQueue, ignoringPrepared: Bool) -> Bool {
        let next = slots.dropFirst(index + 1).first { !ignoringPrepared || $0.item != nil }
        return next == queue.next(1).first.map { Slot(item: $0.id, track: $0.track) }
    }

    /// El sistema quita por su cuenta las entradas que no reconoce. Busca cuáles faltan y las
    /// quita también de aquí. Devuelve `nil` si lo que hay no se corresponde con la ventana.
    mutating func dropMissing(comparedTo entries: [(id: String?, title: String)]) -> [Slot]? {
        var kept: [Slot] = [], missing: [Slot] = [], keptIndex: Int?
        var rest = entries[...]
        for (i, slot) in slots.enumerated() {
            if let entry = rest.first, slot.track.matches(id: entry.id, title: entry.title) {
                rest.removeFirst()
                if i == index { keptIndex = kept.count }
                kept.append(slot)
            } else {
                missing.append(slot)
            }
        }
        guard rest.isEmpty, let keptIndex else { return nil }
        slots = kept
        index = keptIndex
        return missing
    }

    mutating func apply(_ edit: Edit) {
        slots.replaceSubrange(edit.range, with: edit.slots)
        if edit.range.upperBound <= index { index += edit.slots.count - edit.range.count }
    }
}
