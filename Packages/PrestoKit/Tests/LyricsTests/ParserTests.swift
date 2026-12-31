import Foundation
import Testing
import Lyrics

@Suite struct ParserTests {
    private func line(_ content: String, begin: String = "1.000", end: String = "9.000") throws -> Lyrics.Line {
        try #require(lyrics(body: "<div><p begin=\"\(begin)\" end=\"\(end)\">\(content)</p></div>").lines.first)
    }

    // MARK: Espacios

    @Test func spaceBetweenSpansSeparatesWords() throws {
        let line = try line("""
        <span begin="1" end="2">pala</span><span begin="2" end="3">bra</span> <span begin="3" end="4">otra</span>
        """)
        #expect(line.text == "palabra otra")
        #expect(line.main.syllables.map(\.text) == ["pala", "bra", "otra"])
        #expect(line.main.syllables.map(\.isJoinedToNext) == [true, false, false])
        #expect(line.main.syllables.map(\.utf8Range) == [0..<4, 4..<7, 8..<12])
    }

    @Test func spaceInsideSpansIsNotPartOfTheSyllable() throws {
        let line = try line("""
        <span begin="1" end="2">uno </span><span begin="2" end="3">dos</span><span begin="3" end="4"> tres</span>
        """)
        #expect(line.text == "uno dos tres")
        #expect(line.main.syllables.map(\.text) == ["uno", "dos", "tres"])
        #expect(line.main.syllables.allSatisfy { !$0.isJoinedToNext })
    }

    @Test func indentationCountsAsOneSpace() throws {
        let line = try line("\n   <span begin=\"1\" end=\"2\">uno</span>\n\t <span begin=\"2\" end=\"3\">dos</span>\n  ")
        #expect(line.text == "uno dos")
        #expect(line.main.syllables.map(\.text) == ["uno", "dos"])
    }

    @Test func entitiesAndOtherScripts() throws {
        let line = try line("""
        <span begin="1" end="2">&#xE1;&amp;b</span> <span begin="2" end="3">한국</span><span begin="3" end="4">어</span> \
        <span begin="4" end="5">שלום</span> <span begin="5" end="6"><![CDATA[<👩‍👩‍👧>]]></span>
        """)
        #expect(line.text == "á&b 한국어 שלום <👩‍👩‍👧>")
        let text = line.text
        #expect(line.main.syllables.map { String(text[$0.range(in: text)]) } == ["á&b", "한국", "어", "שלום", "<👩‍👩‍👧>"])
        #expect(line.main.syllables.map(\.isJoinedToNext) == [false, true, false, false, false])
    }

    // MARK: Voces

    @Test func backgroundInTheMiddle() throws {
        let line = try line("""
        <span begin="1" end="2">uno</span> <span ttm:role="x-bg"><span begin="2" end="3">(eh)</span></span> \
        <span begin="3" end="4">dos</span> <span ttm:role="x-bg" begin="4" end="5">(oh)</span>
        """)
        #expect(line.text == "uno dos")
        #expect(line.main.syllables.map(\.start) == [1_000, 3_000])
        #expect(line.background?.text == "(eh) (oh)")
        #expect(line.background?.syllables.map(\.start) == [2_000, 4_000])
        #expect(line.background?.syllables.map(\.isJoinedToNext) == [false, false])
    }

    @Test func onlyBackground() throws {
        let line = try line("<span ttm:role=\"x-bg\"><span begin=\"1\" end=\"2\">(eh)</span></span>")
        #expect(line.text == "")
        #expect(line.main.syllables.isEmpty)
        #expect(line.background?.text == "(eh)")
    }

    @Test func agentsAreInheritedAndUnknownOnesIgnored() throws {
        let head = """
        <ttm:agent type="group" xml:id="v1000"/><ttm:agent type="person" xml:id="v1"/><ttm:agent type="person" xml:id="v2"/>\
        <ttm:agent type="person" xml:id="v3"/><ttm:agent type="other" xml:id="v2000"/><ttm:agent type="person"/>
        """
        let body = """
        <body ttm:agent="v1000"><div ttm:agent="v2"><p begin="1" end="2">a</p><p begin="2" end="3" ttm:agent="v1">b</p></div>\
        <div><p begin="3" end="4">c</p><p begin="4" end="5" ttm:agent="v3">d</p><p begin="5" end="6" ttm:agent="v2000">e</p>\
        <p begin="6" end="7" ttm:agent="v9">f</p></div></body>
        """
        let lyrics = try LyricsParser.parse(ttml: Data(document(head: head, body: body).utf8))
        #expect(lyrics.lines.map(\.voice) == [.second, .lead, .group, .second, .other, .lead])
        #expect(lyrics.lines.map(\.agent?.id) == ["v2", "v1", "v1000", "v3", "v2000", nil])
    }

    /// Apple manda a veces una traducción o una pronunciación que es la misma letra, línea por línea (visto en 2 de 17
    /// canciones reales): ofrecerla sería un botón que no hace nada.
    @Test func aLocalizationThatOnlyRepeatsTheLyricsIsNotOne() throws {
        let lyrics = try LyricsParser.parse(ttml: Data("""
            <tt xmlns:itunes="http://music.apple.com/lyric-ttml-internal" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" itunes:timing="Line" xml:lang="en"><head><metadata><iTunesMetadata>
            <translations>
              <translation type="subtitle" xml:lang="es-MX"><text for="L1">uno  dos <span ttm:role="x-bg">(tres)</span></text><text for="L2">cuatro</text></translation>
              <translation type="subtitle" xml:lang="fr"><text for="L1">uno dos <span ttm:role="x-bg">(trois)</span></text><text for="L2">cuatro</text></translation>
            </translations>
            <transliterations><transliteration xml:lang="ko-Latn"><text for="L2">cuatro</text></transliteration></transliterations>
            </iTunesMetadata></metadata></head><body><div>
            <p begin="1" end="2" itunes:key="L1">uno dos <span ttm:role="x-bg">(tres)</span></p><p begin="2" end="3" itunes:key="L2">cuatro</p>
            </div></body></tt>
            """.utf8))
        #expect(lyrics.lines.count == 2)
        // Basta con que cambie una voz de fondo.
        #expect(lyrics.translations.map(\.language) == ["fr"])
        #expect(lyrics.pronunciations.isEmpty)
    }

    @Test func severalLocalizations() throws {
        let head = """
        <iTunesMetadata><translations><translation xml:lang="en" automaticallyCreated="true"><text for="L2">two</text>\
        <text for="L9">x</text><text>y</text></translation><translation xml:lang="fr"><text for="L1">un</text></translation>\
        <translation xml:lang="de"/></translations></iTunesMetadata>
        """
        let lyrics = try lyrics(head: head, body: """
        <div><p begin="5" end="6" itunes:key="L2">dos</p><p begin="1" end="2" itunes:key="L1">uno</p></div>
        """)
        #expect(lyrics.lines.map(\.text) == ["uno", "dos"])
        #expect(lyrics.translations.map(\.language) == ["en", "fr"])
        try #require(lyrics.translations.map(\.isAutomatic) == [true, false])
        #expect(lyrics.translations[0][line: 0] == nil)
        #expect(lyrics.translations[0][line: 1]?.text == "two")
        #expect(lyrics.translations[1][line: 0]?.text == "un")
        #expect(lyrics.pronunciations.isEmpty)
    }

    // MARK: Tolerancia

    @Test func mixedTimeFormats() throws {
        let lyrics = try lyrics(timing: "Line", body: """
        <div><p begin="9.147" end="10s">a</p><p begin="00:00:11.5" end="1:25.193">b</p></div>
        """)
        #expect(lyrics.lines.map(\.start) == [9_147, 11_500])
        #expect(lyrics.lines.map(\.end) == [10_000, 85_193])
    }

    @Test func brokenLinesAreDropped() throws {
        let lyrics = try lyrics(timing: "Line", body: """
        <div><p begin="1" end="2">buena</p><p begin="x" end="3">inicio</p><p begin="3" end="">fin</p><p>sin tiempos</p>\
        <p begin="5" end="4">al revés</p><p begin="6" end="7"> </p><p begin="8" end="9">otra</p></div>
        """)
        #expect(lyrics.timing == .line)
        #expect(lyrics.lines.map(\.text) == ["buena", "otra"])
        #expect(lyrics.droppedLineCount == 4)
    }

    @Test(arguments: [
        "<span begin=\"1\" end=\"2\">uno</span> <span begin=\"x\" end=\"3\">dos</span>",
        "<span begin=\"1\" end=\"2\">uno</span> <span begin=\"2\">dos</span>",
        "<span begin=\"1\" end=\"2\">uno</span> <span begin=\"3\" end=\"2\">dos</span>",
        "<span begin=\"2\" end=\"3\">uno</span> <span begin=\"1\" end=\"2\">dos</span>",
    ])
    func brokenSyllablesLeaveTheLineWhole(content: String) throws {
        let line = try line(content)
        #expect(line.text == "uno dos")
        #expect(line.main.syllables.isEmpty)
    }

    @Test func documentsWithoutTimesAreUnsynced() throws {
        let undated = try lyrics(body: "<div><p>uno</p></div><div><p begin=\"?\" end=\"2\">dos</p></div>")
        #expect(undated.timing == .unsynced)
        #expect(undated.lines.map(\.text) == ["uno", "dos"])
        #expect(undated.droppedLineCount == 0)

        // Declarada estática: los tiempos que traiga no cuentan.
        let declared = try lyrics(timing: "None", body: "<p begin=\"1\" end=\"2\"><span begin=\"1\" end=\"2\">uno</span></p>")
        #expect(declared.timing == .unsynced)
        let line = try #require(declared.lines.first)
        #expect(line.end == 0)
        #expect(line.main.syllables.isEmpty)
    }

    @Test(arguments: ["", " \n ", "<tt/>", "<tt><head/></tt>", "<tt><body/></tt>", "<otro><cosa/></otro>", "<tt><body><div><p/></div></body></tt>"])
    func emptyDocuments(text: String) throws {
        let lyrics = try LyricsParser.parse(ttml: Data(text.utf8))
        #expect(lyrics.timing == .unsynced)
        #expect(lyrics.lines.isEmpty)
        #expect(lyrics.moment(at: 1_000).nextChange == nil)
    }

    @Test func unknownContentIsIgnored() throws {
        let lyrics = try LyricsParser.parse(ttml: Data("""
        <?xml version="1.0" encoding="UTF-8"?><!-- nota --><tt raro="1"><head><metadata><nuevo a="b">texto</nuevo><text for="L1">suelto</text>\
        </metadata></head><body><p begin="1" end="2" ttm:otro="x" itunes:key="L1">uno <!-- nota --><nuevo>dos</nuevo><br/>tres</p>\
        <span begin="1" end="2">fuera</span></body></tt>
        """.utf8))
        #expect(lyrics.timing == .line)
        #expect(lyrics.lines.map(\.text) == ["uno dos tres"])
    }

    @Test func truncatedAtAnyPoint() throws {
        let whole = try fixture("lyrics-syllable-localizations.ttml")
        for length in 1..<whole.count {
            #expect {
                try LyricsParser.parse(ttml: whole.prefix(length))
            } throws: { error in
                if case .unreadableXML = error as? LyricsError { true } else { false }
            }
        }
    }

    @Test(arguments: ["no es xml", "<tt><body></tt>", "<tt>&desconocida;</tt>", "{}"])
    func unreadable(text: String) {
        #expect {
            try LyricsParser.parse(ttml: Data(text.utf8))
        } throws: { error in
            if case .unreadableXML = error as? LyricsError { true } else { false }
        }
    }

    @Test func responsesWithoutLyrics() {
        func parse(_ json: String) throws { _ = try LyricsParser.parse(response: Data(json.utf8)) }
        #expect(throws: LyricsError.invalidResponse) { try parse("") }
        #expect(throws: LyricsError.invalidResponse) { try parse(#"{"errors":[]}"#) }
        #expect(throws: LyricsError.missingLyrics) { try parse(#"{"data":[]}"#) }
        #expect(throws: LyricsError.missingLyrics) { try parse(#"{"data":[{"id":"1"}]}"#) }
        #expect(throws: LyricsError.missingLyrics) { try parse(#"{"data":[{"attributes":{"playParams":{}}}]}"#) }
    }

    // MARK: Seguridad

    @Test func documentTypeIsRejected() throws {
        let secret = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).txt")
        try Data("secreto".utf8).write(to: secret)
        defer { try? FileManager.default.removeItem(at: secret) }
        let external = "<!DOCTYPE tt [<!ENTITY e SYSTEM \"\(secret.absoluteString)\">]><tt><body><p>&e;</p></body></tt>"
        let expansion = """
        <!DOCTYPE tt [<!ENTITY a "aaaaaaaaaa"><!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;"><!ENTITY c "&b;&b;&b;&b;&b;&b;">]>\
        <tt><body><p>&c;</p></body></tt>
        """
        for text in [external, expansion, "<!DOCTYPE tt SYSTEM \"https://example.invalid/tt.dtd\"><tt/>"] {
            #expect(throws: LyricsError.forbiddenDTD) { try LyricsParser.parse(ttml: Data(text.utf8)) }
        }
        // En otra codificación la declaración no se vería: solo se admite UTF-8.
        let utf16 = try #require(external.data(using: .utf16))
        #expect(throws: LyricsError.unreadableXML(line: 1, column: 1)) { try LyricsParser.parse(ttml: utf16) }
    }
}
