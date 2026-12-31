import Foundation
import Lyrics
import PreferencesTestSupport
import SwiftUI
import Testing
@testable import PrestoUI

/// Dos líneas inventadas; la segunda ya está en el alfabeto y en el idioma de destino.
private func sample(translations: [String] = ["en", "es-ES"], hasPronunciation: Bool = true) throws -> Lyrics {
    let translation = translations.map { language in
        "<translation type=\"subtitle\" xml:lang=\"\(language)\"><text for=\"L1\">traducida al \(language)<span ttm:role=\"x-bg\">(fondo \(language))</span></text><text for=\"L2\">na na</text></translation>"
    }.joined()
    let pronunciation = """
    <transliterations><transliteration xml:lang="ja-Latn"><text for="L1"><span begin="1.0" end="2.0">ichi</span> <span begin="2.0" end="3.0">ni</span></text>\
    <text for="L2">na na</text></transliteration></transliterations>
    """
    let ttml = """
    <tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" itunes:timing="Word" xml:lang="ja">\
    <head><metadata><iTunesMetadata xmlns="http://music.apple.com/lyric-ttml-internal">\(translations.isEmpty ? "" : "<translations>\(translation)</translations>")\
    \(hasPronunciation ? pronunciation : "")</iTunesMetadata></metadata></head><body><div>\
    <p begin="1.0" end="3.0" itunes:key="L1"><span begin="1.0" end="2.0">いち</span><span begin="2.0" end="3.0">に</span><span ttm:role="x-bg"><span begin="2.0" end="3.0">(さん)</span></span></p>\
    <p begin="4.0" end="6.0" itunes:key="L2"><span begin="4.0" end="5.0">na</span> <span begin="5.0" end="6.0">na</span></p>\
    </div></body></tt>
    """
    return try LyricsParser.parse(ttml: Data(ttml.utf8))
}

@Suite("Traducción y pronunciación")
struct LyricsExtrasTests {
    @Test("De varias traducciones, la del idioma del usuario; si no está, la primera")
    func language() throws {
        let lyrics = try sample()
        #expect(LyricsExtras(lyrics, languages: ["es-MX", "en"]).translation?.language == "es-ES")
        #expect(LyricsExtras(lyrics, languages: ["fr", "en-GB"]).translation?.language == "en")
        #expect(LyricsExtras(lyrics, languages: ["fr"]).translation?.language == "en")
        #expect(LyricsExtras(try sample(translations: [], hasPronunciation: false)).isEmpty)
    }

    @Test("Cada voz lleva la suya, y lo que repite el original no se enseña")
    func parts() throws {
        let lyrics = try sample(), extras = LyricsExtras(lyrics, languages: ["es"])
        #expect(extras.part(extras.translation, line: lyrics.lines[0], isBackground: false)?.text == "traducida al es-ES")
        #expect(extras.part(extras.translation, line: lyrics.lines[0], isBackground: true)?.text == "(fondo es-ES)")
        #expect(extras.part(extras.pronunciation, line: lyrics.lines[0], isBackground: false)?.syllables.count == 2)
        #expect(extras.part(extras.pronunciation, line: lyrics.lines[0], isBackground: true) == nil)
        #expect(extras.part(extras.translation, line: lyrics.lines[1], isBackground: false) == nil)
    }

    @Test("VoiceOver lee la traducción si se enseña, y la pronunciación no")
    func spoken() throws {
        let lyrics = try sample(), extras = LyricsExtras(lyrics, languages: ["es"]), original = lyrics.lines[0].spokenText
        #expect(extras.shown(translation: false, pronunciation: true).spokenText(lyrics.lines[0]) == original)
        #expect(extras.shown(translation: true, pronunciation: true).spokenText(lyrics.lines[0]) == original + ", traducida al es-ES, (fondo es-ES)")
        #expect(extras.spokenText(lyrics.lines[1]) == lyrics.lines[1].spokenText)
    }
}

extension MountedTests {
    @MainActor struct LyricsExtrasViews {
        private func player(_ lyrics: Lyrics) -> PlayerBarModel {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, position: 1.5, duration: 200))
            player.actions.showLyrics = {}
            player.setLyricsPresented(true)
            player.lyrics.show(.ready(lyrics), for: "1")
            return player
        }

        @Test("El botón solo está si la letra trae traducción o pronunciación")
        func button() async throws {
            for (lyrics, isThere) in [(try sample(), true), (try sample(translations: []), true), (try sample(translations: [], hasPronunciation: false), false)] {
                let player = player(lyrics), root = RootModel(source: NoSource(), initialRoute: .home, player: player, isDebugPanelVisible: false)
                root.toggleLyrics()
                let panel = Mounted(LyricsPanel(player: player, root: root), size: CGSize(width: 270, height: 600), isAccessible: true)
                defer { panel.close() }
                #expect(await panel.until { panel.element(L10n.fullScreenLyrics.text) != nil })
                #expect((panel.element(L10n.lyricsExtras.text) != nil) == isThere)
                let full = Mounted(LyricsFullScreen(player: player, root: root), size: CGSize(width: 1000, height: 700), isAccessible: true)
                defer { full.close() }
                #expect(await full.until { full.element(L10n.queue.text) != nil })
                #expect((full.element(L10n.lyricsExtras.text) != nil) == isThere)
            }
        }

        @Test("Sin el ratón encima no tapa la letra, ni en el panel ni en el minirreproductor, y sigue existiendo")
        func hiddenAtRest() async throws {
            let player = player(try sample()), root = RootModel(source: NoSource(), initialRoute: .home, player: player, isDebugPanelVisible: false)
            let mini = MiniPlayerModel(player: player, isLyricsShownElsewhere: { false })
            mini.toggle(.lyrics)
            let places = [AnyView(LyricsPanel(player: player, root: root)), AnyView(MiniPlayerView(model: mini).defaultAppStorage(.temporary()))]
            for (index, view) in places.enumerated() {
                let mounted = Mounted(view, size: CGSize(width: 300, height: 700), isAccessible: true)
                defer { mounted.close() }
                let content = try #require(mounted.window.contentView)
                /// Lo que se ve de lo que hay pintado en el sitio del botón.
                func opacity() -> Float? {
                    guard let button = mounted.element(L10n.lyricsExtras.text), let root = content.layer else { return nil }
                    let frame = content.convert(mounted.window.convertFromScreen(button.frame), from: nil), center = CGPoint(x: frame.midX, y: frame.midY)
                    func drawn(_ layer: CALayer, _ opacity: Float) -> [Float] {
                        let opacity = opacity * layer.opacity, place = layer.convert(layer.bounds, to: root)
                        return (place.contains(center) && place.width < 40 ? [opacity] : []) + (layer.sublayers ?? []).flatMap { drawn($0, opacity) }
                    }
                    return drawn(root, 1).max()
                }
                #expect(await mounted.until { opacity().map { $0 < 0.01 } == true }, "sitio \(index): \(opacity() ?? -1)")
            }
        }

        @Test("Sale con el ratón, con el foco del teclado o con las ayudas que no usan ratón")
        func corner() {
            func isSeen(_ hover: Bool, _ focus: Bool, _ assistive: Bool) -> Bool { LyricsCorner.opacity(isHovering: hover, hasFocus: focus, usesAssistiveControl: assistive) == 1 }
            #expect(!isSeen(false, false, false) && isSeen(true, false, false) && isSeen(false, true, false) && isSeen(false, false, true))
        }

        @Test("Al encenderla sale debajo de su línea, que crece")
        func rows() async throws {
            let name = ScratchPreferences.name(), defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let player = player(try sample(translations: ["es"])), root = RootModel(source: NoSource(), initialRoute: .home, player: player, isDebugPanelVisible: false)
            let mounted = Mounted(LyricsContent(player: player, root: root, style: .panel).defaultAppStorage(defaults), size: CGSize(width: 400, height: 600), isAccessible: true)
            defer { mounted.close() }
            func line() -> Mounted.Element? { mounted.elements.first { ($0.label + $0.value).contains("いちに") } }
            #expect(await mounted.until { line() != nil })
            let plain = try #require(line()).frame.height
            defaults.set(true, forKey: LyricsExtras.pronunciationKey)
            #expect(await mounted.until { (line()?.frame.height ?? 0) > plain + 10 })
            let pronounced = try #require(line()).frame.height
            defaults.set(true, forKey: LyricsExtras.translationKey)
            #expect(await mounted.until { (line()?.frame.height ?? 0) > pronounced + 10 })
            #expect(await mounted.until { line().map { ($0.label + $0.value).contains("traducida al es") } == true })
            defaults.set(false, forKey: LyricsExtras.translationKey)
            defaults.set(false, forKey: LyricsExtras.pronunciationKey)
            #expect(await mounted.until { line()?.frame.height == plain })
        }
    }
}
