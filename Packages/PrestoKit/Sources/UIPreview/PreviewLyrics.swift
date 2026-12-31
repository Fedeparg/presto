import Foundation
import Lyrics
import PrestoUI

/// Letras de relleno, inventadas, para la interfaz de mentira: el texto no es de ninguna canción.
///
/// Cuál le toca a cada canción sale de su número (`track-N`): por sílabas, por línea, estática o
/// sin letra. `PRESTO_LYRICS` (`word`, `line`, `static`, `none`, `fail`, `cases`) la fija para todas;
/// `cases` reúne los casos difíciles del relleno por sílabas, y `foreign` trae traducción y pronunciación.
/// La primera vez tarda un poco, como la red; después sale en el acto, como la caché.
@MainActor
final class PreviewLyrics {
    enum Kind: String, CaseIterable { case word, line, `static`, none, fail, cases, foreign }

    private let model: PlayerBarModel
    private var cache: [String: LyricsState] = [:]
    private var pending: Task<Void, Never>?
    var forced = ProcessInfo.processInfo.environment["PRESTO_LYRICS"].flatMap(Kind.init(rawValue:))
    var loadTime: Duration = .milliseconds(150)
    /// Canciones que se han «pedido a la red», para la prueba automática.
    private(set) var requests: [String] = []

    init(model: PlayerBarModel) {
        self.model = model
    }

    func show() {
        pending?.cancel()
        guard let now = model.nowPlaying, !now.isLive, let track = now.trackIDs.first else {
            return model.lyrics.show(.unavailable, for: model.nowPlaying?.id)
        }
        let kind = forced ?? Self.kind(of: track)
        let key = "\(track) \(kind)"
        if let cached = cache[key] { return model.lyrics.show(cached, for: now.id) }
        model.lyrics.show(.loading, for: now.id)
        requests.append(track)
        pending = Task {
            try? await Task.sleep(for: loadTime)
            guard !Task.isCancelled else { return }
            let state = Self.state(kind, duration: now.duration ?? 200)
            if kind != .fail { cache[key] = state }
            model.lyrics.show(state, for: now.id)
        }
    }

    /// Olvida lo que ya se había pedido: cada parte de la prueba automática empieza de cero.
    func forget() {
        pending?.cancel()
        (cache, requests) = ([:], [])
    }

    func hide() {
        pending?.cancel()
    }

    /// Lo que diría el catálogo de esa canción.
    func hasLyrics(_ track: String) -> Bool { (forced ?? Self.kind(of: track)) != .none }

    static func kind(of track: String) -> Kind {
        let number = Int(track.split(separator: "-").last ?? "") ?? 0
        return [.none, .word, .word, .line, .static][number % 5]
    }

    private static func state(_ kind: Kind, duration: TimeInterval) -> LyricsState {
        switch kind {
        case .none: return .unavailable
        case .fail: return .failed
        case .word, .line, .static, .cases, .foreign:
            let length = Int(duration * 1000)
            let text = Showcase.lyrics(duration: length) ?? (kind == .cases ? casesTTML : kind == .foreign ? foreignTTML(duration: length) : ttml(kind, duration: length))
            return (try? LyricsParser.parse(ttml: Data(text.utf8))).map(LyricsState.ready) ?? .failed
        }
    }

    /// Una línea de cada caso difícil, con palabras de relleno. Cada trozo lleva lo que dura, en
    /// milisegundos; sin espacio detrás, sigue la misma palabra.
    enum Case: Int, CaseIterable { case long, uneven, rightToLeft, background, second, noSpaces, noSyllables, last }

    static let cases: [Case: [(text: String, length: Int)]] = [
        .long: "una línea de relleno bastante más larga que las otras para que ocupe por lo menos tres renglones del panel ".split(separator: " ").map { ("\($0) ", 300) },
        .uneven: [("so", 80), ("ste", 120), ("ni", 3200), ("do ", 80), ("y ", 60), ("cor", 700), ("to ", 60)],
        .rightToLeft: [("מילה ", 900), ("ועוד ", 700), ("מי", 500), ("לה ", 900), ("אחת ", 600)],
        .background: [("voz ", 600), ("de ", 300), ("delante ", 1500)],
        .second: [("res", 400), ("pon", 400), ("de ", 400), ("la ", 300), ("segunda ", 900)],
        .noSpaces: "一二三四五六七八九十一二三四五六".map { (String($0), 250) },
        .noSyllables: [("línea suelta sin sílabas", 2000)],
        .last: [("última ", 800), ("línea ", 800)],
    ]

    /// Cuándo empieza cada caso. Entre dos hay un respiro.
    static let caseStarts: [Case: Int] = {
        var start = 2000
        var starts: [Case: Int] = [:]
        for item in Case.allCases {
            starts[item] = start
            start += cases[item]!.reduce(0) { $0 + $1.length } + 600
        }
        return starts
    }()

    static var casesTTML: String {
        func time(_ ms: Int) -> String { String(format: "%d.%03d", ms / 1000, ms % 1000) }
        var lines = ""
        for item in Case.allCases {
            let pieces = cases[item]!, start = caseStarts[item]!
            let end = start + pieces.reduce(0) { $0 + $1.length }
            var position = start
            var spans = ""
            for piece in pieces {
                let word = piece.text.trimmingCharacters(in: .whitespaces)
                spans += "<span begin=\"\(time(position))\" end=\"\(time(position + piece.length))\">\(word)</span>\(piece.text.hasSuffix(" ") ? " " : "")"
                position += piece.length
            }
            if item == .background {
                spans += "<span ttm:role=\"x-bg\"><span begin=\"\(time(start + 900))\" end=\"\(time(start + 1500))\">(voz</span> <span begin=\"\(time(start + 1500))\" end=\"\(time(start + 2300))\">detrás)</span></span>"
            }
            let content = item == .noSyllables ? pieces[0].text : spans
            lines += "<p begin=\"\(time(start))\" end=\"\(time(end))\" ttm:agent=\"\(item == .second ? "v2" : "v1")\">\(content)</p>"
        }
        return """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal" \
        xmlns:ttm="http://www.w3.org/ns/ttml#metadata" itunes:timing="Word" xml:lang="es">\
        <head><metadata><ttm:agent type="person" xml:id="v1"/><ttm:agent type="person" xml:id="v2"/></metadata></head>\
        <body><div>\(lines)</div></body></tt>
        """
    }

    /// Números en japonés, con su traducción y su pronunciación en la misma forma en que las manda Apple:
    /// `<translations>` y `<transliterations>` en la cabecera, enlazadas por `itunes:key`.
    static func foreignTTML(duration: Int) -> String {
        let words = [("いち", "ichi", "uno"), ("に", "ni", "dos"), ("さん", "san", "tres"), ("よん", "yon", "cuatro"), ("ご", "go", "cinco"), ("ろく", "roku", "seis"), ("なな", "nana", "siete")]
        func time(_ ms: Int) -> String { "\(ms / 60_000):\(String(format: "%02d.%03d", ms / 1000 % 60, ms % 1000))" }
        var lines = "", translations = "", pronunciations = ""
        for (number, start) in stride(from: 2000, to: max(duration - 4000, 5000), by: 3000).enumerated() {
            let picked = (0..<5 + number % 3).map { words[(number * 3 + $0) % words.count] }, step = 2800 / picked.count, key = "L\(number + 1)"
            func spans(_ text: (Int) -> String, separator: String) -> String {
                picked.indices.map { "<span begin=\"\(time(start + $0 * step))\" end=\"\(time(start + ($0 + 1) * step))\">\(text($0))</span>" }.joined(separator: separator)
            }
            lines += "<p begin=\"\(time(start))\" end=\"\(time(start + 2800))\" itunes:key=\"\(key)\" ttm:agent=\"\(number % 8 >= 6 ? "v2" : "v1")\">\(spans({ picked[$0].0 }, separator: ""))</p>"
            translations += "<text for=\"\(key)\">\(picked.map(\.2).joined(separator: ", "))</text>"
            pronunciations += "<text for=\"\(key)\">\(spans({ picked[$0].1 }, separator: " "))</text>"
        }
        return """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal" \
        xmlns:ttm="http://www.w3.org/ns/ttml#metadata" itunes:timing="Word" xml:lang="ja">\
        <head><metadata><ttm:agent type="person" xml:id="v1"/><ttm:agent type="person" xml:id="v2"/>\
        <iTunesMetadata xmlns="http://music.apple.com/lyric-ttml-internal"><translations><translation type="subtitle" xml:lang="es">\(translations)</translation></translations>\
        <transliterations><transliteration xml:lang="ja-Latn">\(pronunciations)</transliteration></transliterations></iTunesMetadata></metadata></head>\
        <body><div>\(lines)</div></body></tt>
        """
    }

    /// Una introducción larga, estrofas de cuatro líneas, una segunda voz, coros y una pausa
    /// instrumental en medio. Con la duración de una canción normal salen unas 60 líneas.
    static func ttml(_ kind: Kind, duration: Int, introduction: Int = 9000, lineLength: Int = 2800) -> String {
        let words = ["uno", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez"]
        func time(_ ms: Int) -> String {
            "\(ms / 60_000):\(String(format: "%02d.%03d", ms / 1000 % 60, ms % 1000))"
        }
        var sections = ""
        var lines = ""
        var start = introduction
        var number = 0
        var hasBreak = false
        while start + lineLength <= max(duration - 4000, introduction + lineLength) {
            if !hasBreak, start > duration / 2 {
                start += 12_000
                hasBreak = true
                continue
            }
            let count = 4 + number * 3 % 5
            let step = (lineLength - 300) / count
            let text = (0..<count).map { words[(number * 7 + $0 * 3) % words.count] }
            let agent = number % 8 >= 6 ? "v2" : "v1"
            switch kind {
            case .static:
                lines += "<p>\(text.joined(separator: " "))</p>"
            case .line:
                lines += "<p begin=\"\(time(start))\" end=\"\(time(start + lineLength - 200))\" ttm:agent=\"\(agent)\">\(text.joined(separator: " "))</p>"
            default:
                let spans = text.enumerated().map { index, word in
                    "<span begin=\"\(time(start + index * step))\" end=\"\(time(start + (index + 1) * step - 40))\">\(word)</span>"
                }.joined(separator: " ")
                let background = number % 6 == 5
                    ? " <span ttm:role=\"x-bg\"><span begin=\"\(time(start + lineLength - 700))\" end=\"\(time(start + lineLength - 300))\">(\(words[number % 10]))</span></span>" : ""
                lines += "<p begin=\"\(time(start))\" end=\"\(time(start + lineLength - 200))\" ttm:agent=\"\(agent)\">\(spans)\(background)</p>"
            }
            number += 1
            start += lineLength
            if number % 4 == 0 {
                sections += "<div>\(lines)</div>"
                lines = ""
            }
        }
        if !lines.isEmpty { sections += "<div>\(lines)</div>" }
        let timing = kind == .static ? "None" : kind == .line ? "Line" : "Word"
        return """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal" \
        xmlns:ttm="http://www.w3.org/ns/ttml#metadata" itunes:timing="\(timing)" xml:lang="es">\
        <head><metadata><ttm:agent type="person" xml:id="v1"/><ttm:agent type="person" xml:id="v2"/>\
        <iTunesMetadata><songwriters><songwriter>Autora Inventada</songwriter></songwriters></iTunesMetadata></metadata></head>\
        <body>\(sections)</body></tt>
        """
    }
}
