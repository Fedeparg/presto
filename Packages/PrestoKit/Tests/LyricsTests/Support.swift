import Foundation
import Testing
import Lyrics

func fixture(_ name: String) throws -> Data {
    let folder = try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
    return try Data(contentsOf: folder.appendingPathComponent(name))
}

func lyrics(response name: String) throws -> Lyrics { try LyricsParser.parse(response: fixture(name + ".json")) }

/// Letra a partir del contenido de `<body>`, con los espacios de nombres de Apple.
func lyrics(timing: String = "Word", head: String = "", body: String) throws -> Lyrics {
    try LyricsParser.parse(ttml: Data(document(timing: timing, head: head, body: "<body>\(body)</body>").utf8))
}

func document(timing: String = "Word", head: String = "", body: String) -> String {
    """
    <tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal" \
    xmlns:ttm="http://www.w3.org/ns/ttml#metadata" itunes:timing="\(timing)" xml:lang="es">\
    <head><metadata>\(head)</metadata></head>\(body)</tt>
    """
}

/// Letra inventada del tamaño de una real. Cada línea tiene unas ocho sílabas, una de cada seis
/// lleva voces de fondo y una de cada nueve se solapa con la siguiente.
func syntheticTTML(lineCount: Int, localized: Bool) -> String {
    let words = ["uno", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez"]
    var seed: UInt64 = 42
    func random(_ range: ClosedRange<Int>) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return range.lowerBound + Int(seed >> 33) % range.count
    }
    func time(_ ms: Int) -> String {
        let seconds = String(format: "%02d.%03d", ms / 1000 % 60, ms % 1000)
        return ms < 60_000 ? "\(ms / 1000).\(String(format: "%03d", ms % 1000))" : "\(ms / 60_000):\(seconds)"
    }
    func spans(_ count: Int, from start: Int) -> (xml: String, end: Int) {
        var xml = ""
        var now = start
        for index in 0..<count {
            let end = now + random(120...520)
            xml += "<span begin=\"\(time(now))\" end=\"\(time(end))\">\(words[random(0...9)])</span>"
            if index < count - 1, random(0...3) > 0 { xml += " " }
            now = end + (random(0...6) == 0 ? random(10...300) : 0)
        }
        return (xml, now)
    }

    var body = ""
    var translation = ""
    var pronunciation = ""
    var now = 9_000
    for index in 0..<lineCount {
        if index % 8 == 0 {
            if index > 0 { body += "</div>"; now += 6_000 }
            body += "<div begin=\"\(time(now))\" end=\"\(time(now + 30_000))\" itunes:songPart=\"Verse\" ttm:agent=\"v1\">"
        }
        let start = now
        var (xml, end) = spans(random(6...10), from: start)
        if index % 6 == 5 {
            let echo = spans(3, from: end - 200)
            xml += " <span ttm:role=\"x-bg\">\(echo.xml)</span>"
            end = echo.end
        }
        body += "<p begin=\"\(time(start))\" end=\"\(time(end))\" itunes:key=\"L\(index + 1)\" ttm:agent=\"v\(index % 5 == 0 ? 2 : 1)\">\(xml)</p>"
        translation += "<text for=\"L\(index + 1)\">" + (0..<8).map { _ in words[random(0...9)] }.joined(separator: " ") + "</text>"
        pronunciation += "<text for=\"L\(index + 1)\">\(spans(8, from: start).xml.replacingOccurrences(of: "\">", with: "\" xmlns=\"http://www.w3.org/ns/ttml\">"))</text>"
        now = index % 9 == 8 ? end - 700 : end + random(0...1) * random(200...900)
    }
    body = "<body dur=\"\(time(now + 5_000))\" ttm:agent=\"v1\">\(body)</div></body>"
    var head = "<ttm:agent type=\"person\" xml:id=\"v1\"/><ttm:agent type=\"person\" xml:id=\"v2\"/><iTunesMetadata>"
    if localized {
        head += "<translations><translation type=\"subtitle\" xml:lang=\"en-US\">\(translation)</translation></translations>"
    }
    head += "<songwriters><songwriter>Autor</songwriter></songwriters>"
    if localized {
        head += "<transliterations><transliteration xml:lang=\"ko-Latn\">\(pronunciation)</transliteration></transliterations>"
    }
    return document(head: head + "</iTunesMetadata>", body: body)
}
