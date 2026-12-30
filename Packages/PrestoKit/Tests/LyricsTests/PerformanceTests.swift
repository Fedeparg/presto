import Foundation
import Darwin
import Synchronization
import Testing
import Lyrics

/// Mide y escribe cifras. Las comprobaciones son holgadas, solo para detectar un desastre.
/// Para cifras fiables, en Release y sin otros tests a la vez:
///
///     swift test -c release -Xswiftc -enable-testing --filter LyricsTests.PerformanceTests
@Suite(.serialized) struct PerformanceTests {
    /// La fixture más grande, y dos letras inventadas del tamaño de las mayores reales que recoge
    /// el informe: 32 KB por palabra y 79 KB con traducción y pronunciación.
    private static func samples() throws -> [(name: String, response: Data, ttml: Data)] {
        let name = "lyrics-syllable-localizations"
        var samples = [("fixture más grande", try fixture(name + ".json"), try fixture(name + ".ttml"))]
        for (name, lineCount, localized) in [("80 líneas", 80, false), ("80 líneas con traducción", 80, true)] {
            let ttml = syntheticTTML(lineCount: lineCount, localized: localized)
            let key = localized ? "ttmlLocalizations" : "ttml"
            let response = try JSONSerialization.data(withJSONObject: ["data": [["attributes": [key: ttml]]]])
            samples.append((name, response, Data(ttml.utf8)))
        }
        return samples
    }

    @Test func parsing() throws {
        for sample in try Self.samples() {
            let fromResponse = try median(101) { _ = try LyricsParser.parse(response: sample.response) }
            let fromTTML = try median(101) { _ = try LyricsParser.parse(ttml: sample.ttml) }
            report("analizar \(sample.name), \(sample.ttml.count) B", "respuesta \(format(fromResponse)) · solo TTML \(format(fromTTML))")
            #expect(fromResponse < .milliseconds(100))
        }
    }

    @Test func position() throws {
        for sample in try Self.samples() {
            let lyrics = try LyricsParser.parse(ttml: sample.ttml)
            let end = try #require(lyrics.lines.last).end
            var active = 0
            let queries = 20_000
            let time = median(21) {
                for query in 0..<queries {
                    // Saltos por toda la canción, sin ayudar a la caché ni a la predicción.
                    for line in lyrics.moment(at: query &* 7_919 % end).activeLines { active += line.main?.syllable ?? 0 }
                }
            }
            #expect(active > 0)
            report("posición en \(sample.name)", "\(format(time / queries)) por consulta")
        }
    }

    @Test func memory() throws {
        for sample in try Self.samples() {
            let lyrics = try LyricsParser.parse(ttml: sample.ttml)
            let syllableCount = lyrics.lines.reduce(0) { $0 + $1.main.syllables.count + ($1.background?.syllables.count ?? 0) }
            let compact = try allocated(100) { try LyricsParser.parse(ttml: sample.ttml) }
            let plain = allocated(100) { PlainLyrics(lyrics) }
            report(
                "memoria de \(sample.name)",
                "\(lyrics.lines.count) líneas, \(syllableCount) sílabas · modelo \(compact) B · con una String por sílaba \(plain) B · TTML \(sample.ttml.count) B"
            )
            #expect(compact < sample.ttml.count)
        }
    }

    #if !DEBUG
    /// Solo en Release: en depuración, el propio compilador reserva memoria para valores temporales.
    @Test func positionDoesNotAllocate() throws {
        let sample = try Self.samples()[2]
        let lyrics = try LyricsParser.parse(ttml: sample.ttml)
        let end = try #require(lyrics.lines.last).end
        var active = 0
        let count = countAllocations {
            for time in 0..<end { for line in lyrics.moment(at: time).activeLines { active += line.main?.syllable ?? 0 } }
        }
        let control = countAllocations { for _ in 0..<100 { active += PlainLyrics(lyrics).lines.count } }
        #expect(active > 0)
        #expect(control > 100)
        #expect(count == 0)
        report("reservas de memoria", "\(count) en \(end) consultas")
    }
    #endif
}

/// La alternativa evidente, para comparar: una cadena por línea y otra por sílaba.
private struct PlainLyrics {
    struct Syllable { let text: String; let start: Double; let end: Double; let isJoined: Bool }
    struct Part { let text: String; let syllables: [Syllable] }
    struct Line { let start: Double; let end: Double; let main: Part; let background: Part?; let agent: String?; let songPart: String? }
    let lines: [Line]
    let localizations: [[Part?]]

    init(_ lyrics: Lyrics) {
        func part(_ part: Lyrics.Part) -> Part {
            Part(text: part.text, syllables: part.syllables.map {
                Syllable(text: $0.text, start: Double($0.start) / 1000, end: Double($0.end) / 1000, isJoined: $0.isJoinedToNext)
            })
        }
        lines = lyrics.lines.map {
            Line(
                start: Double($0.start) / 1000, end: Double($0.end) / 1000, main: part($0.main), background: $0.background.map(part),
                agent: $0.agent?.id, songPart: $0.songPart?.rawValue
            )
        }
        localizations = (lyrics.translations + lyrics.pronunciations).map { localization in
            lyrics.lines.map { line in localization[line: line.index].map { part($0.main) } }
        }
    }
}

private func median(_ count: Int, _ operation: () throws -> Void) rethrows -> Duration {
    let clock = ContinuousClock()
    var times: [Duration] = []
    for _ in 0..<count { times.append(try clock.measure(operation)) }
    return times.sorted()[count / 2]
}

/// Bytes que ocupa en memoria cada valor creado, contando el redondeo de `malloc`.
private func allocated<T>(_ count: Int, _ make: () throws -> T) rethrows -> Int {
    func inUse() -> Int {
        var statistics = malloc_statistics_t()
        malloc_zone_statistics(nil, &statistics)
        return statistics.size_in_use
    }
    _ = try make()
    var kept: [T] = []
    kept.reserveCapacity(count)
    let before = inUse()
    for _ in 0..<count { kept.append(try make()) }
    let after = inUse()
    return withExtendedLifetime(kept) { max(0, after - before) / count }
}

private typealias MallocLogger = @convention(c) (UInt32, UInt, UInt, UInt, UInt, UInt32) -> Void
private let allocationCount = Atomic<Int>(0)
private let watchedThread = Atomic<UInt64>(0)

/// Cuenta las reservas del hilo actual con el gancho `malloc_logger` del sistema.
private func countAllocations(_ operation: () -> Void) -> Int {
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "malloc_logger") else { return -1 }
    let logger = symbol.assumingMemoryBound(to: MallocLogger?.self)
    var thread: UInt64 = 0
    pthread_threadid_np(nil, &thread)
    watchedThread.store(thread, ordering: .relaxed)
    allocationCount.store(0, ordering: .relaxed)
    let previous = logger.pointee
    logger.pointee = { type, _, _, _, _, _ in
        var thread: UInt64 = 0
        pthread_threadid_np(nil, &thread)
        // El bit 2 marca las reservas; las liberaciones llevan el 4.
        if type & 2 != 0, thread == watchedThread.load(ordering: .relaxed) { allocationCount.add(1, ordering: .relaxed) }
    }
    operation()
    logger.pointee = previous
    return allocationCount.load(ordering: .relaxed)
}

private func format(_ duration: Duration) -> String {
    let nanoseconds = Double(duration.components.attoseconds) / 1e9 + Double(duration.components.seconds) * 1e9
    return nanoseconds < 10_000 ? "\(Int(nanoseconds)) ns" : String(format: "%.3f ms", nanoseconds / 1e6)
}

private func report(_ name: String, _ value: String) { print("▸ \(name): \(value)") }
