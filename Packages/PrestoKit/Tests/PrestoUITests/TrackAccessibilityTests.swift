import Foundation
import Testing
@testable import PrestoUI

@Suite("Lo que se dice de una canción")
struct TrackAccessibilityTests {
    private func row(isExplicit: Bool = false, isPlayable: Bool = true, durationMs: Int? = 247_000) -> TrackRow {
        TrackRow(id: "1", title: "Faro", artist: "Ana", durationMs: durationMs, isExplicit: isExplicit, isPlayable: isPlayable)
    }

    @Test func laIdentificanElTítuloYElArtista() {
        #expect(TrackSpeech.label(row()) == "Faro, Ana")
        #expect(TrackSpeech.label(TrackRow(id: "1", title: "Faro", artist: "")) == "Faro")
    }

    @Test func elEstadoVaEnOrden() {
        let duration = TrackSpeech.spoken(milliseconds: 247_000)
        #expect(TrackSpeech.value(.init(row(), isFavorite: false, mark: nil)) == duration)
        #expect(TrackSpeech.value(.init(row(isExplicit: true), isFavorite: true, mark: .playing))
            == [duration, L10n.explicit.text, L10n.isFavorite.text, L10n.playing.text].joined(separator: ", "))
        #expect(TrackSpeech.value(.init(row(), isFavorite: false, isSuggestedLess: true, mark: nil)) == "\(duration), \(L10n.isSuggestedLess.text)")
        #expect(TrackSpeech.value(.init(row(), isFavorite: false, mark: .paused)) == "\(duration), \(L10n.paused.text)")
        #expect(TrackSpeech.value(.init(row(isPlayable: false, durationMs: nil), isFavorite: false, mark: nil)) == L10n.unavailable.text)
    }

    /// «4:07» se lee como una hora: se dicen los minutos y los segundos.
    @Test func laDuraciónSeDiceConPalabras() {
        let text = TrackSpeech.spoken(milliseconds: 3_729_000)
        #expect(!text.contains(":"))
        for part in ["1", "2", "9"] { #expect(text.contains(part)) }
    }

    @Test func todosLosTextosNuevosEstánEnLosDosIdiomas() throws {
        for language in ["en", "es"] {
            let path = try #require(L10n.bundle.path(forResource: language, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            for key in [L10n.addToFavorites, .removeFromFavorites, .isFavorite, .addedToFavorites, .removedFromFavorites, .unavailable, .goToArtist, .playNamed] {
                #expect(bundle.localizedString(forKey: key.rawValue, value: "falta", table: nil) != "falta")
            }
        }
    }

    // MARK: Alto de las filas

    @Test func laFilaCreceConElTextoYNuncaEncoge() {
        var style = TrackRowStyle.songs([row()], isWide: true, textScale: 1)
        #expect(style.height == 46 && style.timeWidth == TrackColumns.time)
        style.textScale = 1.5
        #expect(style.height == 69 && style.timeWidth > TrackColumns.time)
        style.leading = .number
        #expect(style.leadingWidth > TrackColumns.number)
        style.textScale = 0.8
        #expect(style.height == 46)
    }
}
