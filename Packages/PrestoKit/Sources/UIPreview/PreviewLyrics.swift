import Foundation
import Lyrics
import PrestoUI

/// Letras de relleno, inventadas, para la interfaz de mentira: el texto no es de ninguna canción.
///
/// Cuál le toca a cada canción sale de su número (`track-N`): por sílabas, por línea, estática o
/// sin letra. `PRESTO_LYRICS` (`word`, `line`, `static`, `none`, `fail`) la fija para todas.
/// La primera vez tarda un poco, como la red; después sale en el acto, como la caché.
@MainActor
final class PreviewLyrics {
    enum Kind: String, CaseIterable { case word, line, `static`, none, fail }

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
        if let cached = cache[track] { return model.lyrics.show(cached, for: now.id) }
        model.lyrics.show(.loading, for: now.id)
        requests.append(track)
        pending = Task {
            try? await Task.sleep(for: loadTime)
            guard !Task.isCancelled else { return }
            let state = Self.state(kind, duration: now.duration ?? 200)
            if kind != .fail { cache[track] = state }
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

    static func kind(of track: String) -> Kind {
        let number = Int(track.split(separator: "-").last ?? "") ?? 0
        return [.none, .word, .word, .line, .static][number % 5]
    }

    private static func state(_ kind: Kind, duration: TimeInterval) -> LyricsState {
        switch kind {
        case .none: return .unavailable
        case .fail: return .failed
        case .word, .line, .static:
            let text = ttml(kind, duration: Int(duration * 1000))
            return (try? LyricsParser.parse(ttml: Data(text.utf8))).map(LyricsState.ready) ?? .failed
        }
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
