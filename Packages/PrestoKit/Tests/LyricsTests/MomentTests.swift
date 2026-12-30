import Foundation
import Testing
@testable import Lyrics

@Suite struct MomentTests {
    private func byLine(_ times: [(Int, Int)]) throws -> Lyrics {
        try lyrics(timing: "Line", body: times.map { "<p begin=\"\(Double($0.0) / 1000)\" end=\"\(Double($0.1) / 1000)\">x</p>" }.joined())
    }

    @Test func beforeBetweenAndAfter() throws {
        let lyrics = try lyrics(response: "lyrics-line")

        for position in [-500, 0, 3_431] {
            let intro = lyrics.moment(at: position)
            #expect(intro.activeLines.isEmpty)
            #expect(intro.upcomingLine == 0)
            #expect(intro.gap == 0..<3_432)
            #expect(intro.nextChange == 3_432)
            #expect(!intro.isFinished)
        }

        let first = lyrics.moment(at: 3_432)
        #expect(first.activeLines.map(\.index) == [0])
        #expect(first.activeLines.map(\.main) == [nil])
        #expect(first.gap == nil)
        #expect(first.upcomingLine == 1)
        #expect(first.nextChange == 6_045)

        // Pausa instrumental: el fin de la línea ya no es parte de ella.
        for position in [24_257, 50_000, 85_192] {
            let pause = lyrics.moment(at: position)
            #expect(pause.activeLines.isEmpty)
            #expect(pause.gap == 24_257..<85_193)
            #expect(pause.upcomingLine == 4)
            #expect(pause.nextChange == 85_193)
        }

        #expect(lyrics.moment(at: 101_239).nextChange == 101_240)
        for position in [101_240, 200_000, .max] {
            let end = lyrics.moment(at: position)
            #expect(end.activeLines.isEmpty)
            #expect(end.gap == nil)
            #expect(end.upcomingLine == nil)
            #expect(end.nextChange == nil)
            #expect(end.isFinished)
        }
    }

    @Test func syllables() throws {
        let lyrics = try lyrics(response: "lyrics-syllable")
        func cursor(_ position: Int) -> Lyrics.Cursor? { Array(lyrics.moment(at: position).activeLines).first?.main }

        #expect(cursor(9_147) == .init(syllable: 0, start: 9_147, end: 10_363, progress: 0))
        #expect(cursor(9_755)?.progress == 0.5)
        #expect(lyrics.moment(at: 9_755).nextChange == 10_363)
        // Entre dos sílabas separadas: la anterior queda completa.
        #expect(cursor(11_000) == .init(syllable: 0, start: 9_147, end: 10_363, progress: 1))
        #expect(cursor(11_000)?.isActive == false)
        #expect(lyrics.moment(at: 11_000).nextChange == 11_520)
        #expect(cursor(11_899)?.syllable == 2)
        // Salto hacia atrás.
        #expect(cursor(3_432)?.syllable == 0)
    }

    @Test func backgroundOverlapsMainVoice() throws {
        let lyrics = try lyrics(response: "lyrics-syllable-background")
        let before = try #require(Array(lyrics.moment(at: 141_719).activeLines).first)
        #expect(before.main?.syllable == 7)
        #expect(before.background == nil)
        #expect(lyrics.moment(at: 141_719).nextChange == 141_720)

        let both = try #require(Array(lyrics.moment(at: 142_200).activeLines).first)
        #expect(both.main?.syllable == 7)
        #expect(both.main?.isActive == true)
        #expect(both.background?.syllable == 1)
        #expect(lyrics.moment(at: 142_200).nextChange == 142_261)
    }

    @Test func overlappingLines() throws {
        // La primera cubre a las demás; la segunda termina antes de que empiece la tercera.
        let lyrics = try byLine([(1_000, 9_000), (2_000, 3_000), (4_000, 6_000), (5_000, 7_000), (12_000, 13_000)])
        func active(_ position: Int) -> [Int] { lyrics.moment(at: position).activeLines.map(\.index) }
        #expect(active(2_500) == [0, 1])
        #expect(active(3_500) == [0])
        #expect(active(4_500) == [0, 2])
        #expect(active(5_500) == [0, 2, 3])
        #expect(active(8_000) == [0])
        #expect(lyrics.moment(at: 8_000).nextChange == 9_000)
        // El hueco empieza al acabar la última que sonaba, no la última de la lista.
        #expect(lyrics.moment(at: 10_000).gap == 9_000..<12_000)
    }

    @Test func unorderedAndInstantaneousLines() throws {
        let lyrics = try byLine([(5_000, 6_000), (1_000, 2_000), (3_000, 3_000)])
        #expect(lyrics.lines.map(\.start) == [1_000, 3_000, 5_000])
        #expect(lyrics.moment(at: 3_000).activeLines.isEmpty)
        #expect(lyrics.moment(at: 2_500).nextChange == 3_000)
        #expect(lyrics.moment(at: 3_000).gap == 3_000..<5_000)
    }

    @Test func unsyncedLyricsNeverChange() throws {
        let moment = try lyrics(response: "lyrics-static").moment(at: 5_000)
        #expect(moment.activeLines.isEmpty)
        #expect(moment.nextChange == nil)
        #expect(moment.gap == nil)
        #expect(moment.upcomingLine == nil)
        #expect(!moment.isFinished)
    }

    // MARK: Recorrido completo

    /// Estado calculado a lo bruto a partir del modelo, sin búsqueda binaria ni índices.
    private struct Snapshot: Equatable {
        struct Voice: Equatable { let syllable: Int; let isActive: Bool }
        struct Line: Equatable { let index: Int; let main: Voice?; let background: Voice? }
        var lines: [Line] = []
        var upcoming: Int?
    }

    private struct Reference {
        struct Voice { let times: [(start: Int, end: Int)] }
        let lines: [(start: Int, end: Int, main: Voice, background: Voice)]

        init(_ lyrics: Lyrics) {
            func voice(_ part: Lyrics.Part?) -> Voice { Voice(times: part?.syllables.map { ($0.start, $0.end) } ?? []) }
            lines = lyrics.lines.map { ($0.start, $0.end, voice($0.main), voice($0.background)) }
        }

        func snapshot(at time: Int) -> Snapshot {
            func state(_ voice: Voice) -> Snapshot.Voice? {
                voice.times.lastIndex { $0.start <= time }.map { .init(syllable: $0, isActive: time < voice.times[$0].end) }
            }
            var result = Snapshot()
            for (index, line) in lines.enumerated() {
                if line.start > time { result.upcoming = index; break }
                if time < line.end { result.lines.append(.init(index: index, main: state(line.main), background: state(line.background))) }
            }
            return result
        }
    }

    private func snapshot(_ moment: Lyrics.Moment) -> Snapshot {
        func voice(_ cursor: Lyrics.Cursor?) -> Snapshot.Voice? { cursor.map { .init(syllable: $0.syllable, isActive: $0.isActive) } }
        return Snapshot(
            lines: moment.activeLines.map { .init(index: $0.index, main: voice($0.main), background: voice($0.background)) },
            upcoming: moment.upcomingLine
        )
    }

    /// Recorre la letra milisegundo a milisegundo. El próximo cambio anunciado tiene que ser
    /// exactamente el siguiente instante en el que cambia el estado: ni después ni antes.
    private func walk(_ lyrics: Lyrics) throws {
        let reference = Reference(lyrics)
        let end = try #require(lyrics.lines.map(\.end).max()) + 100
        var previous = reference.snapshot(at: 0)
        var announced = lyrics.moment(at: 0).nextChange
        var changes = 0
        for time in 0...end {
            let expected = reference.snapshot(at: time)
            let moment = lyrics.moment(at: time)
            var problem: String?
            if snapshot(moment) != expected { problem = "estado incorrecto" }
            if time > 0 {
                if expected != previous {
                    changes += 1
                    if announced != time { problem = "cambio no anunciado (\(announced.map(String.init) ?? "ninguno"))" }
                } else if announced == time {
                    problem = "cambio anunciado que no existe"
                } else if moment.nextChange != announced {
                    problem = "el anuncio varía sin que cambie nada"
                }
            }
            if let next = moment.nextChange, next <= time { problem = "el próximo cambio no es futuro" }
            if moment.gap.map({ $0.contains(time) && expected.lines.isEmpty }) == false { problem = "hueco incorrecto" }
            if moment.activeLines.contains(where: { [$0.main, $0.background].contains { $0.map { !(0...1).contains($0.progress) } ?? false } }) {
                problem = "progreso fuera de 0...1"
            }
            if let problem {
                Issue.record("\(time) ms: \(problem)")
                return
            }
            previous = expected
            announced = moment.nextChange
        }
        #expect(announced == nil)
        #expect(changes >= lyrics.lines.count)
    }

    @Test(arguments: [
        "lyrics-line", "lyrics-line-seconds-suffix", "lyrics-line-clock-format", "lyrics-syllable",
        "lyrics-syllable-background", "lyrics-syllable-localizations",
    ])
    func everyMillisecondOfAFixture(name: String) throws { try walk(lyrics(response: name)) }

    @Test func everyMillisecondOfAWholeSong() throws {
        let lyrics = try LyricsParser.parse(ttml: Data(syntheticTTML(lineCount: 80, localized: false).utf8))
        #expect(lyrics.lines.count == 80)
        try walk(lyrics)
    }

    /// Casos que el TTML real no debería traer: sílabas solapadas, instantáneas y fuera de su línea.
    @Test func everyMillisecondOfAStrangeSong() throws {
        try walk(lyrics(body: """
        <p begin="0" end="2"><span begin="0" end="1.5">a</span><span begin="0.5" end="0.8">b</span> <span begin="1.9" end="3">c</span></p>\
        <p begin="1" end="4"><span begin="0.5" end="1.2">d</span> <span begin="2" end="2">e</span> <span begin="2" end="2.5">f</span>\
        <span ttm:role="x-bg"><span begin="3.5" end="5">g</span></span></p>\
        <p begin="1" end="1.1">h</p><p begin="4" end="4">i</p><p begin="4.2" end="4.4">j</p>
        """))
    }
}
