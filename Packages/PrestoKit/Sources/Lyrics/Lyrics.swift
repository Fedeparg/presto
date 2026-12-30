/// Letra de una canción, inmutable. Copiarla cuesta lo mismo que copiar una referencia.
///
/// Todo el texto va en un único bloque de bytes UTF-8, y las líneas y sílabas son registros de
/// tamaño fijo con desplazamientos a ese bloque y tiempos de 32 bits. `Line`, `Part` y
/// `Syllable` son vistas que se crean al leer; solo se construye una `String` al pedir `text`.
/// Todos los tiempos públicos están en milisegundos desde el principio de la canción.
public struct Lyrics: Sendable {
    public enum Timing: Sendable, Hashable {
        /// Letra estática, sin tiempos.
        case unsynced
        case line
        /// Por palabra o sílaba. Alguna línea suelta puede venir sin sílabas.
        case word
    }

    let storage: Storage

    /// Lo que de verdad trae la letra, que puede ser menos de lo que declara.
    public var timing: Timing { storage.timing }
    /// Idioma de la letra (`en`, `ko`…).
    public var language: String? { storage.language }
    public var songwriters: [String] { storage.songwriters }
    /// Cantantes declarados en la cabecera, en su orden.
    public var agents: [Agent] { storage.agents }
    /// Duración que declara la letra, si viene.
    public var duration: Int? { storage.duration.map(Int.init) }
    /// Líneas descartadas por no tener tiempos válidos en una letra sincronizada.
    public var droppedLineCount: Int { storage.droppedLineCount }

    /// Líneas ordenadas por inicio; en una letra estática, en el orden del fichero.
    public var lines: Lines { Lines(storage: storage) }

    public var translations: [Localization] { localizations(.translation) }
    /// Pronunciación en otro alfabeto. Sus partes pueden traer sílabas con tiempos.
    public var pronunciations: [Localization] { localizations(.pronunciation) }

    private func localizations(_ kind: LocalizationRecord.Kind) -> [Localization] {
        storage.localizations.compactMap { $0.kind == kind ? Localization(storage: storage, record: $0) : nil }
    }
}

// MARK: - Cantantes y secciones

extension Lyrics {
    /// Papel de quien canta una línea, para decidir a qué lado se alinea.
    public enum Voice: Sendable, Hashable {
        /// Primera persona declarada, y también las líneas que no dicen quién canta.
        case lead
        /// Cualquier otra persona. Para distinguir entre tres o más, `Line.agent`.
        case second
        case group
        case other
    }

    public struct Agent: Sendable, Hashable {
        /// Identificador dentro de la letra (`v1`, `v2`, `v1000`…).
        public let id: String
        public let voice: Voice
        public let name: String?
    }

    /// Parte de la canción. No es una enumeración cerrada: Apple puede añadir otras.
    public struct SongPart: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }

        public static let intro = Self(rawValue: "Intro")
        public static let verse = Self(rawValue: "Verse")
        public static let preChorus = Self(rawValue: "PreChorus")
        public static let chorus = Self(rawValue: "Chorus")
        public static let postChorus = Self(rawValue: "PostChorus")
        public static let bridge = Self(rawValue: "Bridge")
        public static let outro = Self(rawValue: "Outro")
    }
}

// MARK: - Líneas

extension Lyrics {
    public struct Lines: RandomAccessCollection, Sendable {
        let storage: Storage
        public var startIndex: Int { 0 }
        public var endIndex: Int { storage.lines.count }
        public subscript(index: Int) -> Line { Line(storage: storage, index: index, record: storage.lines[index]) }
    }

    public struct Line: Sendable, Identifiable {
        let storage: Storage
        public let index: Int
        let record: LineRecord

        public var id: Int { index }
        /// En una letra estática, inicio y fin valen 0.
        public var start: Int { Int(record.start) }
        public var end: Int { Int(record.end) }
        /// Texto de la voz principal, sin las voces de fondo. Vacío si solo hay fondo.
        public var text: String { main.text }
        public var main: Part { Part(storage: storage, record: record.main) }
        /// Voces de fondo. Conservan los paréntesis con los que llegan.
        public var background: Part? { storage.part(record.background) }
        public var agent: Agent? { record.agent == .max ? nil : storage.agents[Int(record.agent)] }
        public var voice: Voice { agent?.voice ?? .lead }
        /// Número de estrofa. Cambia entre dos líneas cuando hay que separarlas.
        public var section: Int { Int(record.section) }
        public var songPart: SongPart? { storage.sections[section] }
    }

    /// Texto continuo de una voz: la principal, la de fondo, o su traducción o pronunciación.
    public struct Part: Sendable {
        let storage: Storage
        let record: PartRecord

        /// Construye la cadena en cada lectura.
        public var text: String { storage.string(record.textStart, record.textEnd) }
        public var isEmpty: Bool { record.isEmpty }
        /// Vacía si no hay tiempos por palabra. Entonces la línea se resalta entera.
        public var syllables: Syllables { Syllables(storage: storage, record: record) }
    }

    public struct Syllables: RandomAccessCollection, Sendable {
        let storage: Storage
        let record: PartRecord
        public var startIndex: Int { 0 }
        public var endIndex: Int { Int(record.syllableEnd - record.syllableStart) }
        public subscript(index: Int) -> Syllable {
            precondition(indices.contains(index), "Sílaba fuera de rango")
            let position = Int(record.syllableStart) + index
            let syllable = storage.syllables[position]
            // Dos sílabas de la misma palabra se tocan en el texto; entre palabras hay un espacio.
            let isJoined = index + 1 < endIndex && storage.syllables[position + 1].textStart == syllable.textEnd
            return Syllable(storage: storage, record: syllable, partStart: record.textStart, isJoinedToNext: isJoined)
        }
    }

    /// Palabra, o trozo de palabra si va pegada a la siguiente.
    public struct Syllable: Sendable {
        let storage: Storage
        let record: SyllableRecord
        let partStart: UInt32
        /// La palabra continúa en la sílaba siguiente, sin espacio.
        public let isJoinedToNext: Bool

        public var start: Int { Int(record.start) }
        public var end: Int { Int(record.end) }
        public var text: String { storage.string(record.textStart, record.textEnd) }
        /// Posición dentro de `Part.text`, en bytes UTF-8.
        public var utf8Range: Range<Int> { Int(record.textStart - partStart)..<Int(record.textEnd - partStart) }

        /// Posición dentro del texto de su parte. `text` tiene que ser el `Part.text` del que sale.
        public func range(in text: String) -> Range<String.Index> {
            let start = text.utf8.index(text.startIndex, offsetBy: utf8Range.lowerBound)
            return start..<text.utf8.index(start, offsetBy: utf8Range.count)
        }
    }
}

// MARK: - Traducción y pronunciación

extension Lyrics {
    public struct Localization: Sendable {
        let storage: Storage
        let record: LocalizationRecord

        /// Puede ser otra variante de la pedida: se pide `en-GB` y llega `en-US`.
        public var language: String? { record.language }
        /// Valor de `type` tal como llega (`subtitle`…).
        public var type: String? { record.type }
        public var isAutomatic: Bool { record.isAutomatic }

        /// Texto que corresponde a la línea con ese índice, o `nil` si no lo tiene.
        public subscript(line index: Int) -> LocalizedLine? {
            let line = record.lines[index]
            guard !line.main.isEmpty || !line.background.isEmpty else { return nil }
            return LocalizedLine(main: Part(storage: storage, record: line.main), background: storage.part(line.background))
        }
    }

    public struct LocalizedLine: Sendable {
        public let main: Part
        public let background: Part?
        public var text: String { main.text }
    }
}

// MARK: - Almacenamiento

/// Trozo del bloque de texto (en bytes) y sus sílabas (en posiciones de la lista común).
struct PartRecord: Sendable {
    var textStart: UInt32 = 0
    var textEnd: UInt32 = 0
    var syllableStart: UInt32 = 0
    var syllableEnd: UInt32 = 0
    var isEmpty: Bool { textStart == textEnd }
}

struct SyllableRecord: Sendable {
    var start: UInt32
    var end: UInt32
    var textStart: UInt32
    var textEnd: UInt32
}

struct LineRecord: Sendable {
    var start: UInt32
    var end: UInt32
    /// Fin más tardío de esta línea y todas las anteriores. Permite dejar de buscar líneas
    /// solapadas en cuanto ninguna anterior puede seguir sonando.
    var latestEnd: UInt32 = 0
    var main: PartRecord
    var background: PartRecord
    var section: UInt16
    /// Posición en la lista de cantantes, o `.max` si no hay.
    var agent: UInt8
}

struct LocalizationRecord: Sendable {
    enum Kind { case translation, pronunciation }
    typealias Line = (main: PartRecord, background: PartRecord)

    let kind: Kind
    let language: String?
    let type: String?
    let isAutomatic: Bool
    /// Una entrada por línea de la letra, vacía si no tiene texto.
    var lines: [Line] = []
}

final class Storage: Sendable {
    let timing: Lyrics.Timing
    let language: String?
    let songwriters: [String]
    let agents: [Lyrics.Agent]
    let duration: UInt32?
    let droppedLineCount: Int
    let sections: [Lyrics.SongPart?]
    let text: [UInt8]
    let lines: [LineRecord]
    let syllables: [SyllableRecord]
    let localizations: [LocalizationRecord]

    init(
        timing: Lyrics.Timing, language: String?, songwriters: [String], agents: [Lyrics.Agent], duration: UInt32?,
        droppedLineCount: Int, sections: [Lyrics.SongPart?], text: [UInt8], lines: [LineRecord],
        syllables: [SyllableRecord], localizations: [LocalizationRecord]
    ) {
        self.timing = timing
        self.language = language
        self.songwriters = songwriters
        self.agents = agents
        self.duration = duration
        self.droppedLineCount = droppedLineCount
        self.sections = sections
        self.text = text
        self.lines = lines
        self.syllables = syllables
        self.localizations = localizations
    }

    func string(_ start: UInt32, _ end: UInt32) -> String {
        String(decoding: text[Int(start)..<Int(end)], as: UTF8.self)
    }

    func part(_ record: PartRecord) -> Lyrics.Part? {
        record.isEmpty ? nil : Lyrics.Part(storage: self, record: record)
    }
}
