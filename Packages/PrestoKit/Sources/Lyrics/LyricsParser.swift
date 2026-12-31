import Foundation

/// Convierte la respuesta de letras de Apple Music en `Lyrics`.
///
/// Petición que espera, siempre con el identificador de catálogo de la canción (la biblioteca no
/// tiene esta ruta; hay que usar `playParams.catalogId`):
///
///     GET /v1/catalog/{tienda}/songs/{id}/syllable-lyrics
///
/// Basta con esa ruta: si la canción no tiene tiempos por palabra, devuelve la letra por línea o
/// la estática. El TTML llega en `data[0].attributes.ttml`. Para recibir también la traducción y
/// la pronunciación, se añaden estos parámetros, y entonces llega en `ttmlLocalizations`:
///
///     ?l[lyrics]=en-GB&l[script]=en-Latn&extend=ttmlLocalizations
///
/// Una canción sin letra responde 404, que debe tratar quien hace la petición.
///
/// Analizar una letra por palabra cuesta unos 2 ms, y unos 5 con traducción y pronunciación. No
/// depende de ningún actor: conviene hacerlo fuera del hilo principal.
public enum LyricsParser {
    /// Analiza el cuerpo JSON de la respuesta.
    public static func parse(response: Data) throws(LyricsError) -> Lyrics {
        let body: Response
        do {
            body = try JSONDecoder().decode(Response.self, from: response)
        } catch {
            throw .invalidResponse
        }
        guard let attributes = body.data.first?.attributes, let ttml = attributes.ttmlLocalizations ?? attributes.ttml else {
            throw .missingLyrics
        }
        return try parse(ttml: Data(ttml.utf8))
    }

    /// Analiza el TTML en bruto, en UTF-8. Un documento vacío da una letra sin líneas.
    ///
    /// Solo falla si el XML es ilegible. Lo que no se reconoce se ignora, y una línea con tiempos
    /// inválidos se descarta sin afectar a las demás.
    public static func parse(ttml: Data) throws(LyricsError) -> Lyrics {
        let builder = LyricsBuilder()
        let isBlank = ttml.allSatisfy { $0 == 0x20 || (0x09...0x0D).contains($0) }
        if !isBlank {
            // Un byte nulo delata UTF-16 o UTF-32, donde la búsqueda siguiente no encontraría nada.
            guard !ttml.contains(0) else { throw .unreadableXML(line: 1, column: 1) }
            // El TTML de Apple no lleva DTD. Rechazarla evita entidades externas y expansiones.
            guard ttml.range(of: Data("<!DOCTYPE".utf8)) == nil else { throw .forbiddenDTD }
            let parser = XMLParser(data: ttml)
            parser.shouldResolveExternalEntities = false
            parser.externalEntityResolvingPolicy = .never
            parser.delegate = builder
            guard parser.parse() else {
                throw .unreadableXML(line: parser.lineNumber, column: parser.columnNumber)
            }
        }
        return builder.finish()
    }

    private struct Response: Decodable {
        struct Item: Decodable { let attributes: Attributes? }
        struct Attributes: Decodable {
            let ttml: String?
            let ttmlLocalizations: String?
        }
        let data: [Item]
    }
}

/// Ningún caso incluye texto de la letra.
public enum LyricsError: Error, Sendable, Hashable {
    /// El cuerpo no es el JSON esperado.
    case invalidResponse
    /// La respuesta es correcta, pero no trae ninguna letra.
    case missingLyrics
    /// XML mal formado o cortado, con la posición en la que falla.
    case unreadableXML(line: Int, column: Int)
    case forbiddenDTD
}

// MARK: - Construcción

/// Acumula el texto y las sílabas de una voz mientras se lee.
private struct PartBuilder {
    private(set) var text: [UInt8] = []
    private(set) var syllables: [SyllableRecord] = []
    /// Alguna sílaba tiene tiempos inválidos o desordenados.
    private var isBroken = false
    private var hasPendingSpace = false

    /// Cualquier serie de espacios y saltos de línea cuenta como un espacio, y los de los extremos
    /// se quitan. El espacio se escribe al llegar la palabra siguiente, así que nunca queda dentro
    /// de una sílaba aunque el fichero lo traiga ahí.
    mutating func append(_ string: String) {
        for byte in string.utf8 {
            if byte == 0x20 || (0x09...0x0D).contains(byte) {
                hasPendingSpace = true
            } else {
                if hasPendingSpace, !text.isEmpty { text.append(0x20) }
                hasPendingSpace = false
                text.append(byte)
            }
        }
    }

    mutating func separate() { hasPendingSpace = true }

    mutating func addSyllable(from offset: Int, start: UInt32?, end: UInt32?) {
        guard text.count > offset else { return }
        guard let start, let end, start <= end, start >= syllables.last?.start ?? 0 else {
            isBroken = true
            return
        }
        let textStart = text[offset] == 0x20 ? offset + 1 : offset
        syllables.append(SyllableRecord(start: start, end: end, textStart: UInt32(textStart), textEnd: UInt32(text.count)))
    }

    /// Pasa lo acumulado a las listas comunes y se queda vacío, listo para otra línea. Con una
    /// sílaba rota se pierden todas: así la línea se resalta entera, sin palabras saltadas.
    mutating func flush(text allText: inout [UInt8], syllables allSyllables: inout [SyllableRecord]) -> PartRecord {
        let textStart = UInt32(allText.count)
        let syllableStart = UInt32(allSyllables.count)
        allText += text
        if !isBroken {
            for var syllable in syllables {
                syllable.textStart += textStart
                syllable.textEnd += textStart
                allSyllables.append(syllable)
            }
        }
        reset()
        return PartRecord(
            textStart: textStart, textEnd: UInt32(allText.count),
            syllableStart: syllableStart, syllableEnd: UInt32(allSyllables.count)
        )
    }

    mutating func reset() {
        text.removeAll(keepingCapacity: true)
        syllables.removeAll(keepingCapacity: true)
        isBroken = false
        hasPendingSpace = false
    }
}

private final class LyricsBuilder: NSObject, XMLParserDelegate {
    private struct Span {
        let isBackground: Bool
        let hasTimes: Bool
        let start: UInt32?
        let end: UInt32?
        let textOffset: Int
        let syllableCount: Int
    }

    private struct PendingLine {
        var record: LineRecord
        let isTimed: Bool
        let key: String?
    }

    /// Texto que se está leyendo ahora mismo.
    private enum Target { case none, line, localizedLine, songwriter, agentName }

    private var declaredTiming: String?
    private var language: String?
    private var duration: UInt32?
    private var songwriters: [String] = []
    private var agents: [Lyrics.Agent] = []
    private var sections: [Lyrics.SongPart?] = []
    private var text: [UInt8] = []
    private var syllables: [SyllableRecord] = []
    private var lines: [PendingLine] = []
    private var localizations: [(record: LocalizationRecord, lines: [String: LocalizationRecord.Line])] = []

    private var target = Target.none
    private var main = PartBuilder()
    private var background = PartBuilder()
    private var spans: [Span] = []
    private var backgroundDepth = 0
    private var plainText = ""
    private var bodyAgent: String?
    private var sectionAgent: String?
    private var agent: (id: String, type: String?, name: String?)?
    private var lineAttributes: [String: String] = [:]
    private var localizedKey: String?

    // MARK: Eventos del XML

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String]
    ) {
        switch name {
        case "span":
            guard target == .line || target == .localizedLine else { return }
            openSpan(attributes)
        case "p":
            beginText(.line)
            lineAttributes = attributes
        case "br":
            if target == .line { withCurrentPart { $0.separate() } }
        case "div":
            sectionAgent = attributes["ttm:agent"]
            sections.append(attributes["itunes:songPart"].flatMap { $0.isEmpty ? nil : Lyrics.SongPart(rawValue: $0) })
        case "body":
            bodyAgent = attributes["ttm:agent"]
            duration = attributes["dur"].flatMap(LyricsTime.milliseconds)
        case "tt":
            declaredTiming = attributes["itunes:timing"]
            language = attributes["xml:lang"].flatMap { $0.isEmpty ? nil : $0 }
        case "ttm:agent":
            agent = attributes["xml:id"].map { ($0, attributes["type"], nil) }
        case "ttm:name":
            if agent != nil { beginPlainText(.agentName) }
        case "songwriter":
            beginPlainText(.songwriter)
        case "translation", "transliteration":
            localizations.append((
                LocalizationRecord(
                    kind: name == "translation" ? .translation : .pronunciation,
                    language: attributes["xml:lang"], type: attributes["type"],
                    isAutomatic: attributes["automaticallyCreated"] == "true"
                ), [:]
            ))
        case "text":
            guard !localizations.isEmpty, let key = attributes["for"] else { return }
            beginText(.localizedLine)
            localizedKey = key
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "span":
            closeSpan()
        case "p":
            guard target == .line else { return }
            target = .none
            finishLine()
        case "div":
            sectionAgent = nil
        case "text":
            guard target == .localizedLine, let localizedKey else { return }
            target = .none
            localizations[localizations.count - 1].lines[localizedKey] = flushParts()
        case "songwriter":
            guard target == .songwriter else { return }
            target = .none
            let name = plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { songwriters.append(name) }
        case "ttm:name":
            guard target == .agentName else { return }
            target = .none
            let name = plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { agent?.name = name }
        case "ttm:agent":
            finishAgent()
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        switch target {
        case .none: break
        case .line, .localizedLine: withCurrentPart { $0.append(string) }
        case .songwriter, .agentName: plainText += string
        }
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        self.parser(parser, foundCharacters: String(decoding: block, as: UTF8.self))
    }

    // MARK: Texto

    private func beginText(_ target: Target) {
        self.target = target
        main.reset()
        background.reset()
        spans.removeAll(keepingCapacity: true)
        backgroundDepth = 0
    }

    private func beginPlainText(_ target: Target) {
        self.target = target
        plainText = ""
    }

    @inline(__always)
    private func withCurrentPart(_ change: (inout PartBuilder) -> Void) {
        if backgroundDepth > 0 { change(&background) } else { change(&main) }
    }

    private func openSpan(_ attributes: [String: String]) {
        let isBackground = attributes["ttm:role"] == "x-bg"
        if isBackground {
            // Lo que va antes y después del fondo son palabras distintas, en ambas voces.
            main.separate()
            background.separate()
            backgroundDepth += 1
        }
        let begin = attributes["begin"]
        let end = attributes["end"]
        let inBackground = backgroundDepth > 0
        spans.append(Span(
            isBackground: isBackground, hasTimes: begin != nil || end != nil,
            start: begin.flatMap(LyricsTime.milliseconds), end: end.flatMap(LyricsTime.milliseconds),
            textOffset: inBackground ? background.text.count : main.text.count,
            syllableCount: inBackground ? background.syllables.count : main.syllables.count
        ))
    }

    private func closeSpan() {
        guard target == .line || target == .localizedLine, let span = spans.popLast() else { return }
        withCurrentPart { part in
            // Si dentro hay sílabas con sus propios tiempos, los de este elemento sobran.
            if span.hasTimes, part.syllables.count == span.syllableCount {
                part.addSyllable(from: span.textOffset, start: span.start, end: span.end)
            }
        }
        if span.isBackground { backgroundDepth -= 1 }
    }

    private func flushParts() -> LocalizationRecord.Line {
        (main.flush(text: &text, syllables: &syllables), background.flush(text: &text, syllables: &syllables))
    }

    // MARK: Líneas y cantantes

    private func finishLine() {
        let parts = flushParts()
        guard !parts.main.isEmpty || !parts.background.isEmpty else { return }
        if sections.isEmpty { sections.append(nil) }

        var times: (start: UInt32, end: UInt32)?
        if let start = lineAttributes["begin"].flatMap(LyricsTime.milliseconds),
           let end = lineAttributes["end"].flatMap(LyricsTime.milliseconds), start <= end {
            times = (start, end)
        }
        let agentID = lineAttributes["ttm:agent"] ?? sectionAgent ?? bodyAgent
        let agentIndex = agentID.flatMap { id in agents.firstIndex { $0.id == id } }
        lines.append(PendingLine(
            record: LineRecord(
                start: times?.start ?? 0, end: times?.end ?? 0,
                main: parts.main, background: parts.background,
                section: UInt16(clamping: sections.count - 1),
                agent: agentIndex.map { UInt8(clamping: $0) } ?? .max
            ),
            isTimed: times != nil, key: lineAttributes["itunes:key"]
        ))
    }

    private func finishAgent() {
        guard let agent else { return }
        self.agent = nil
        let voice: Lyrics.Voice = switch agent.type {
        case "person": agents.contains { $0.voice == .lead } ? .second : .lead
        case "group": .group
        default: .other
        }
        agents.append(Lyrics.Agent(id: agent.id, voice: voice, name: agent.name))
    }

    // MARK: Resultado

    /// Está vacía o dice lo mismo que el original.
    private func repeats(_ localized: PartRecord, _ original: PartRecord) -> Bool {
        localized.isEmpty || text[Int(localized.textStart)..<Int(localized.textEnd)] == text[Int(original.textStart)..<Int(original.textEnd)]
    }

    func finish() -> Lyrics {
        var droppedLineCount = 0
        let isSynced = declaredTiming != "None" && lines.contains { $0.isTimed }
        if isSynced {
            let total = lines.count
            lines.removeAll { !$0.isTimed }
            droppedLineCount = total - lines.count
            // La búsqueda de la línea activa necesita este orden. A igual inicio, el del fichero.
            lines.sort { ($0.record.start, $0.record.main.textStart) < ($1.record.start, $1.record.main.textStart) }
            var latestEnd: UInt32 = 0
            for index in lines.indices {
                latestEnd = max(latestEnd, lines[index].record.end)
                lines[index].record.latestEnd = latestEnd
            }
        } else {
            for index in lines.indices { lines[index].record.removeTimes() }
        }
        let hasSyllables = lines.contains { line in
            [line.record.main, line.record.background].contains { $0.syllableEnd > $0.syllableStart }
        }

        let localizations = localizations.compactMap { localization -> LocalizationRecord? in
            guard !localization.lines.isEmpty else { return nil }
            var record = localization.record
            let empty: LocalizationRecord.Line = (PartRecord(), PartRecord())
            record.lines = lines.map { line in line.key.flatMap { localization.lines[$0] } ?? empty }
            // Apple manda algunas que son la misma letra, línea por línea: no hay nada que ofrecer.
            let addsSomething = zip(lines, record.lines).contains { line, localized in
                !repeats(localized.main, line.record.main) || !repeats(localized.background, line.record.background)
            }
            return addsSomething ? record : nil
        }

        return Lyrics(storage: Storage(
            timing: !isSynced ? .unsynced : hasSyllables ? .word : .line,
            language: language, songwriters: songwriters, agents: agents, duration: duration,
            droppedLineCount: droppedLineCount, sections: sections,
            text: text.trimmed, lines: lines.map(\.record), syllables: syllables.trimmed, localizations: localizations
        ))
    }
}

extension LineRecord {
    fileprivate mutating func removeTimes() {
        start = 0
        end = 0
        main.syllableEnd = main.syllableStart
        background.syllableEnd = background.syllableStart
    }
}

extension Array {
    /// Copia con la capacidad justa: al crecer, un `Array` puede reservar el doble de lo que usa.
    fileprivate var trimmed: [Element] { withUnsafeBufferPointer { Array($0) } }
}
