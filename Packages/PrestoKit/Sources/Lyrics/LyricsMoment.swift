extension Lyrics {
    /// Qué suena en una posición, en milisegundos. No guarda estado, así que los saltos hacia
    /// atrás cuestan lo mismo que avanzar, y no reserva memoria.
    ///
    /// Los intervalos incluyen el inicio y excluyen el fin.
    public func moment(at position: Int) -> Moment {
        Moment(storage: storage, position: position)
    }

    public struct Moment: Sendable {
        public let position: Int
        /// Líneas que suenan ahora, por orden de inicio. Varias si se solapan dos voces.
        public let activeLines: ActiveLines
        /// Primera línea que aún no ha empezado.
        public let upcomingLine: Int?
        /// Hueco sin ninguna línea, completo: desde el fin de la última que sonó (0 si es la
        /// introducción) hasta el inicio de la siguiente. `nil` si suena algo o si ya no quedan líneas.
        public let gap: Range<Int>?
        /// Primer instante posterior a `position` en el que empieza o termina una línea, o una
        /// sílaba de una línea activa. Hasta entonces solo cambia el progreso. `nil` si no queda
        /// nada por cambiar. Los tiempos de la pronunciación no cuentan.
        public let nextChange: Int?

        /// Ya han terminado todas las líneas de una letra sincronizada.
        public var isFinished: Bool { nextChange == nil && activeLines.storage.timing != .unsynced }

        init(storage: Storage, position: Int) {
            self.position = position
            let time = UInt32(clamping: position)
            // En una letra estática no hay tiempos que consultar.
            let count = storage.timing == .unsynced ? 0 : storage.lines.count
            let started = storage.lines.withUnsafeBufferPointer { lines in
                partitionPoint(0, count) { lines[$0].start > time }
            }
            var first = started
            while first > 0, storage.lines[first - 1].latestEnd > time { first -= 1 }
            activeLines = ActiveLines(storage: storage, time: time, candidates: first..<started)
            upcomingLine = started < count ? started : nil

            var next = started < count ? storage.lines[started].start : UInt32.max
            for index in first..<started {
                let line = storage.lines[index]
                guard line.end > time else { continue }
                next = min(next, line.end)
                next = min(next, storage.nextChange(in: line.main, after: time))
                next = min(next, storage.nextChange(in: line.background, after: time))
            }
            nextChange = next == .max ? nil : Int(next)

            if first == started, started < count {
                let start = started > 0 ? Int(storage.lines[started - 1].latestEnd) : 0
                gap = start..<Int(storage.lines[started].start)
            } else {
                gap = nil
            }
        }
    }

    public struct ActiveLines: Sequence, Sendable {
        let storage: Storage
        let time: UInt32
        /// Entre la primera línea activa y la última puede haber alguna ya terminada.
        let candidates: Range<Int>

        public var isEmpty: Bool { candidates.isEmpty }

        public func makeIterator() -> Iterator { Iterator(lines: self, index: candidates.lowerBound) }

        public struct Iterator: IteratorProtocol, Sendable {
            let lines: ActiveLines
            var index: Int

            public mutating func next() -> ActiveLine? {
                while index < lines.candidates.upperBound {
                    defer { index += 1 }
                    let record = lines.storage.lines[index]
                    guard record.end > lines.time else { continue }
                    return ActiveLine(
                        index: index,
                        main: lines.storage.cursor(in: record.main, at: lines.time),
                        background: lines.storage.cursor(in: record.background, at: lines.time)
                    )
                }
                return nil
            }
        }
    }

    public struct ActiveLine: Sendable, Hashable {
        /// Posición en `Lyrics.lines`.
        public let index: Int
        /// `nil` si la línea no tiene sílabas o no ha empezado ninguna.
        public let main: Cursor?
        public let background: Cursor?
    }

    /// Última sílaba que ha empezado. Las anteriores ya se han cantado y las siguientes no.
    public struct Cursor: Sendable, Hashable {
        /// Posición en `Part.syllables`.
        public let syllable: Int
        public let start: Int
        public let end: Int
        /// De 0 a 1. Vale 1 en la pausa hasta la sílaba siguiente.
        public let progress: Double
        /// La sílaba suena ahora; si no, ya ha terminado y la siguiente no ha empezado.
        public var isActive: Bool { progress < 1 }
    }
}

extension Lyrics.Part {
    /// Sílaba en curso de esta parte. Sirve para animar la pronunciación, que tiene sus tiempos.
    public func cursor(at position: Int) -> Lyrics.Cursor? {
        storage.cursor(in: record, at: UInt32(clamping: position))
    }
}

extension Storage {
    /// Posición de la primera sílaba que empieza después de `time`.
    private func firstSyllable(in part: PartRecord, after time: UInt32) -> Int {
        syllables.withUnsafeBufferPointer { syllables in
            partitionPoint(Int(part.syllableStart), Int(part.syllableEnd)) { syllables[$0].start > time }
        }
    }

    func cursor(in part: PartRecord, at time: UInt32) -> Lyrics.Cursor? {
        let next = firstSyllable(in: part, after: time)
        guard next > Int(part.syllableStart) else { return nil }
        let syllable = syllables[next - 1]
        let progress = time < syllable.end ? Double(time - syllable.start) / Double(syllable.end - syllable.start) : 1
        return Lyrics.Cursor(
            syllable: next - 1 - Int(part.syllableStart), start: Int(syllable.start), end: Int(syllable.end), progress: progress
        )
    }

    /// Siguiente inicio o fin de sílaba, o `.max` si no queda ninguno.
    func nextChange(in part: PartRecord, after time: UInt32) -> UInt32 {
        let next = firstSyllable(in: part, after: time)
        var change = next < Int(part.syllableEnd) ? syllables[next].start : .max
        if next > Int(part.syllableStart), syllables[next - 1].end > time { change = min(change, syllables[next - 1].end) }
        return change
    }
}

/// Primer valor del rango que cumple la condición, por búsqueda binaria; `upper` si ninguno.
@inline(__always)
private func partitionPoint(_ lower: Int, _ upper: Int, where matches: (Int) -> Bool) -> Int {
    var lower = lower
    var upper = upper
    while lower < upper {
        let middle = (lower + upper) / 2
        if matches(middle) { upper = middle } else { lower = middle + 1 }
    }
    return lower
}
