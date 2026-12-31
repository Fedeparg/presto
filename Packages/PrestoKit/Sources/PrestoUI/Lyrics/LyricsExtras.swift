import Lyrics
import SwiftUI

/// La traducción y la pronunciación que Apple manda con algunas letras.
struct LyricsExtras {
    var translation: Lyrics.Localization?
    var pronunciation: Lyrics.Localization?

    /// Si se enseñan, elegido por el usuario para todas las canciones.
    static let translationKey = "lyrics.translation"
    static let pronunciationKey = "lyrics.pronunciation"

    var isEmpty: Bool { translation == nil && pronunciation == nil }

    init(translation: Lyrics.Localization? = nil, pronunciation: Lyrics.Localization? = nil) {
        (self.translation, self.pronunciation) = (translation, pronunciation)
    }

    /// Lo que trae una letra. Se piden en un idioma, pero puede llegar otra variante, o varias: gana la del
    /// idioma del usuario y, si no está, la primera.
    init(_ lyrics: Lyrics, languages: [String] = Locale.preferredLanguages) {
        func best(_ all: [Lyrics.Localization]) -> Lyrics.Localization? {
            let codes = all.map { $0.language.flatMap { Locale.Language(identifier: $0).languageCode } }
            for language in languages {
                if let code = Locale.Language(identifier: language).languageCode, let index = codes.firstIndex(of: code) { return all[index] }
            }
            return all.first
        }
        self.init(translation: best(lyrics.translations), pronunciation: lyrics.pronunciations.first)
    }

    init(_ state: LyricsState) {
        if case .ready(let lyrics) = state { self.init(lyrics) } else { self.init() }
    }

    func shown(translation showsTranslation: Bool, pronunciation showsPronunciation: Bool) -> LyricsExtras {
        LyricsExtras(translation: showsTranslation ? translation : nil, pronunciation: showsPronunciation ? pronunciation : nil)
    }

    /// Lo que va debajo de una voz de la línea. Lo que solo repite el original (una línea en inglés dentro de una
    /// letra en coreano) sobra.
    func part(_ localization: Lyrics.Localization?, line: Lyrics.Line, isBackground: Bool) -> Lyrics.Part? {
        guard let localized = localization?[line: line.index] else { return nil }
        let part = isBackground ? localized.background : localized.main
        guard let part, !part.isEmpty, part.text != (isBackground ? line.background : line.main)?.text else { return nil }
        return part
    }

    /// Lo que lee VoiceOver: la línea y, si se enseña, su traducción. La pronunciación no: el original ya se lee
    /// bien, y con ella se oiría dos veces.
    func spokenText(_ line: Lyrics.Line) -> String {
        guard translation != nil else { return line.spokenText }
        return ([line.spokenText] + [false, true].compactMap { part(translation, line: line, isBackground: $0)?.text })
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Los dos interruptores: los comparten el botón de la letra y el menú Visualización.
struct LyricsExtrasToggles: View {
    let available: LyricsExtras
    /// En la barra de menús las órdenes no aparecen y desaparecen: se quedan apagadas.
    var hidesUnavailable = false

    @AppStorage(LyricsExtras.translationKey) private var showsTranslation = false
    @AppStorage(LyricsExtras.pronunciationKey) private var showsPronunciation = false

    var body: some View {
        if !hidesUnavailable || available.translation != nil {
            Toggle(L10n.showTranslation.text, isOn: $showsTranslation).disabled(available.translation == nil)
        }
        if !hidesUnavailable || available.pronunciation != nil {
            Toggle(L10n.showPronunciation.text, isOn: $showsPronunciation).disabled(available.pronunciation == nil)
        }
    }
}

/// Las mismas órdenes para la barra de menús.
struct LyricsExtrasCommands: View {
    let player: PlayerBarModel?

    var body: some View {
        LyricsExtrasToggles(available: player.map { LyricsExtras($0.lyrics.state) } ?? LyricsExtras())
    }
}

/// El botón que ofrece la traducción y la pronunciación. Solo existe si la letra trae alguna; en el panel y en el
/// minirreproductor, cuándo se ve lo decide `LyricsCorner`.
struct LyricsExtrasButton: View {
    let player: PlayerBarModel
    /// A pantalla completa va en una cápsula como la del selector que tiene al lado; en el panel y en el
    /// minirreproductor, en un círculo de cristal sobre la letra.
    var isFullScreen = false

    var body: some View {
        let available = LyricsExtras(player.lyrics.state)
        if !available.isEmpty {
            if isFullScreen {
                FullScreenGroup(margin: 3) { menu(available).buttonStyle(.plain) }
            } else {
                menu(available).buttonStyle(.glass).buttonBorderShape(.circle)
            }
        }
    }

    private func menu(_ available: LyricsExtras) -> some View {
        Menu { LyricsExtrasToggles(available: available, hidesUnavailable: true) } label: {
            Image(systemName: "translate")
                .font(.system(size: isFullScreen ? 14 : 10, weight: .medium))
                .frame(width: isFullScreen ? 34 : 13, height: isFullScreen ? 30 : 13)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.lyricsExtras.text)
        .accessibilityLabel(L10n.lyricsExtras.text)
    }
}
