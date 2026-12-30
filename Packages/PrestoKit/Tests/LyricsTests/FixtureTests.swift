import Foundation
import Testing
import Lyrics

/// Respuestas reales con el texto sustituido por palabras de relleno.
@Suite struct FixtureTests {
    @Test func unsynced() throws {
        let lyrics = try lyrics(response: "lyrics-static")
        #expect(lyrics.timing == .unsynced)
        #expect(lyrics.language == "en")
        #expect(lyrics.songwriters == ["Autor"])
        #expect(lyrics.duration == nil)
        #expect(lyrics.lines.count == 5)
        #expect(lyrics.lines.map(\.section) == [0, 0, 0, 0, 1])
        #expect(lyrics.lines.first?.text == "uno dos tres cuatro cinco seis siete ocho nueve")
        #expect(lyrics.lines.last?.text == "cuatro cinco seis siete ocho nueve diez uno dos")
        #expect(lyrics.lines.allSatisfy { $0.start == 0 && $0.end == 0 && $0.agent == nil && $0.voice == .lead && $0.songPart == nil })
    }

    @Test func byLine() throws {
        let lyrics = try lyrics(response: "lyrics-line")
        #expect(lyrics.timing == .line)
        #expect(lyrics.lines.map(\.start) == [3_432, 9_147, 15_872, 20_489, 85_193, 97_994])
        #expect(lyrics.lines.map(\.end) == [6_045, 15_034, 19_844, 24_257, 92_431, 101_240])
        #expect(lyrics.lines.map(\.voice) == [.second, .second, .second, .second, .lead, .group])
        #expect(lyrics.lines.map(\.songPart) == [.intro, .verse, .verse, .verse, .verse, .verse])
        try #require(lyrics.lines.map(\.section) == [0, 1, 1, 1, 2, 2])
        #expect(lyrics.lines[0].text == "uno, dos")
        #expect(lyrics.lines.allSatisfy { $0.main.syllables.isEmpty && $0.background == nil })
        #expect(lyrics.agents.map(\.id) == ["v1", "v2", "v1000"])
        #expect(lyrics.songwriters.count == 5)
        #expect(lyrics.duration == 251_668)
    }

    @Test func byLineWithSecondsSuffix() throws {
        let lyrics = try lyrics(response: "lyrics-line-seconds-suffix")
        #expect(lyrics.timing == .line)
        #expect(lyrics.language == "es")
        #expect(lyrics.lines.map(\.start) == [5_293, 11_429, 17_433, 22_481])
        #expect(lyrics.lines.map(\.end) == [10_382, 16_396, 21_618, 28_363])
        #expect(lyrics.duration == 179_987)
        #expect(lyrics.agents.isEmpty)
    }

    @Test func byLineWithClockFormat() throws {
        let lyrics = try lyrics(response: "lyrics-line-clock-format")
        #expect(lyrics.timing == .line)
        #expect(lyrics.lines.map(\.start) == [3_412, 4_691, 11_413, 16_834])
        try #require(lyrics.lines.map(\.end) == [4_635, 6_011, 14_187, 19_536])
        // En la versión por línea, el fondo llega como texto normal entre paréntesis.
        #expect(lyrics.lines[0].text == "(uno dos)")
        #expect(lyrics.duration == 197_773)
    }

    @Test func byWord() throws {
        let lyrics = try lyrics(response: "lyrics-syllable")
        #expect(lyrics.timing == .word)
        #expect(lyrics.lines.count == 6)
        #expect(lyrics.lines.map(\.main.syllables.count) == [2, 8, 9, 8, 9, 9])
        try #require(lyrics.lines.map(\.voice) == [.second, .second, .second, .second, .lead, .group])

        let first = lyrics.lines[0]
        #expect((first.start, first.end) == (3_432, 6_045))
        #expect(first.main.syllables.map(\.text) == ["uno,", "dos"])
        #expect(first.main.syllables.map(\.start) == [3_432, 4_769])
        #expect(first.main.syllables.map(\.end) == [4_763, 6_045])

        let split = lyrics.lines[2]
        #expect(split.text == "uno dos tres cuatro cinco seis siete ochonueve")
        #expect(split.main.syllables.map(\.isJoinedToNext) == [false, false, false, false, false, false, false, true, false])

        let last = lyrics.lines[5]
        #expect((last.start, last.end) == (97_994, 101_240))
        #expect(last.main.syllables.last?.text == "cinco")
        #expect(last.main.syllables.last?.start == 100_437)
    }

    /// Sin sílabas, la letra por palabra es la misma que la de `/lyrics`.
    @Test func wordAndLineVersionsAgree() throws {
        let word = try lyrics(response: "lyrics-syllable").lines
        let line = try lyrics(response: "lyrics-line").lines
        #expect(word.map(\.start) == line.map(\.start))
        #expect(word.map(\.end) == line.map(\.end))
        #expect(word.map(\.section) == line.map(\.section))
    }

    @Test func backgroundVocals() throws {
        let lyrics = try lyrics(response: "lyrics-syllable-background")
        #expect(lyrics.timing == .word)
        try #require(lyrics.lines.count == 3)
        #expect(lyrics.agents == [lyrics.lines[0].agent])
        #expect(lyrics.agents.first?.name == "Cantante")
        #expect(lyrics.lines[0].background == nil)
        #expect(lyrics.lines[1].text == "cinco seis siete ocho nueve diez uno dostres")

        let line = lyrics.lines[2]
        #expect((line.start, line.end) == (139_610, 143_809))
        #expect(line.songPart == .bridge)
        #expect(line.text == "cuatro cinco seis siete ocho nueve diez uno")
        #expect(line.main.syllables.last?.end == 142_261)
        let background = try #require(line.background)
        #expect(background.text == "(dos tres cuatro cinco seis)")
        #expect(background.syllables.map(\.text) == ["(dos", "tres", "cuatro", "cinco", "seis)"])
        #expect(background.syllables.first?.start == 141_720)
        #expect(background.syllables.last?.end == 143_809)
    }

    @Test func localizations() throws {
        let lyrics = try lyrics(response: "lyrics-syllable-localizations")
        #expect(lyrics.timing == .word)
        #expect(lyrics.lines.map(\.start) == [6_677, 8_240, 9_882, 22_929])
        try #require(lyrics.lines.map(\.end) == [8_240, 9_882, 11_485, 25_886])
        #expect(lyrics.lines[0].text == "sieteocho nuevediezuno")
        #expect(lyrics.lines[3].background?.text == "(nueve-diez, uno-dos)")
        #expect(lyrics.lines[3].background?.syllables.map(\.isJoinedToNext) == [true, false, true, false])
        #expect(lyrics.songwriters.count == 11)

        let translation = try #require(lyrics.translations.first)
        #expect(lyrics.translations.count == 1)
        #expect(translation.language == "en-US")
        #expect(translation.type == "subtitle")
        #expect(!translation.isAutomatic)
        #expect(translation[line: 0]?.text == "uno, dos")
        #expect(translation[line: 0]?.main.syllables.isEmpty == true)
        #expect(translation[line: 3]?.text == "siete ocho nueve diez uno dos tres")
        #expect(translation[line: 3]?.background?.text == "(cuatro-cinco, seis-siete)")

        let pronunciation = try #require(lyrics.pronunciations.first)
        #expect(lyrics.pronunciations.count == 1)
        #expect(pronunciation.language == "ko-Latn")
        let line = try #require(pronunciation[line: 0])
        #expect(line.text == "ocho nueve diez uno dos tres")
        #expect(line.main.syllables.map(\.text) == ["ocho", "nueve diez", "uno", "dos", "tres"])
        #expect(line.main.syllables.map(\.start) == [6_677, 7_066, 7_439, 7_646, 7_827])
        #expect(line.main.cursor(at: 7_100)?.syllable == 1)
        #expect(pronunciation[line: 3]?.background?.syllables.last?.end == 25_886)
    }

    @Test(arguments: [
        "lyrics-static", "lyrics-line", "lyrics-line-seconds-suffix", "lyrics-line-clock-format", "lyrics-syllable",
        "lyrics-syllable-background", "lyrics-syllable-localizations",
    ])
    func rawDocumentMatchesResponse(name: String) throws {
        let response = try lyrics(response: name)
        let raw = try LyricsParser.parse(ttml: fixture(name + ".ttml"))
        #expect(raw.timing == response.timing)
        #expect(raw.lines.map(\.text) == response.lines.map(\.text))
        #expect(raw.lines.map(\.start) == response.lines.map(\.start))
        #expect(response.droppedLineCount == 0)

        // Los rangos de las sílabas señalan su texto dentro del de la línea.
        for line in response.lines {
            for part in [line.main, line.background].compactMap(\.self) {
                let text = part.text
                #expect(part.syllables.allSatisfy { text[$0.range(in: text)] == $0.text })
            }
        }
    }
}
