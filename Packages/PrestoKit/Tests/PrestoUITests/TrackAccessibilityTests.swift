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
        #expect(TrackSpeech.spoken(milliseconds: 3_728_600) == text, "redondeada, como se ve")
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

    /// Lo que se ve en la fila y no va en su nombre: el álbum en una lista y el número en un álbum.
    @Test func loDemásQueSeVeEnLaFila() {
        let track = TrackRow(id: "1", number: 3, title: "Faro", artist: "Ana", album: "Costa")
        #expect(TrackSpeech.details(track, in: .librarySongs) == ("Costa", nil))
        #expect(TrackSpeech.details(track, in: .album(id: "7", library: false)) == (nil, "3"))
        #expect(TrackSpeech.details(track, in: .artist(id: "1", library: false), detail: "Costa · 2025") == ("Costa · 2025", nil))
        #expect(TrackSpeech.details(row(), in: .librarySongs, detail: "") == (nil, nil))
    }

    // MARK: Alto de las filas

    @Test func laFilaCreceConElTextoYNuncaEncoge() {
        var style = TrackRowStyle.songs([row()], isWide: true, textScale: 1)
        #expect(style.height == 46 && style.timeWidth == TrackColumns.time)
        style.textScale = 1.5
        #expect(style.height == 69 && style.timeWidth > TrackColumns.time)
        // Con el artista debajo de un título de dos líneas, son tres: 16 puntos cada una del título y 15 la otra.
        style.artistBelow = true
        #expect(style.lines == 2 && style.height >= (16 + 16 + 15) * 1.5)
        style.textScale = 1.1
        #expect(style.lines == 1 && style.height == 51)
        style.artistBelow = false
        style.leading = .number
        #expect(style.leadingWidth > TrackColumns.number)
        style.textScale = 0.8
        #expect(style.height == 46)
    }
}
