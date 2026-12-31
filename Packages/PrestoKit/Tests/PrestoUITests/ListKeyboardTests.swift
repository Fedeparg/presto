import SwiftUI
import Testing
@testable import PrestoUI

/// Lo que se oye al llegar a una página o al no poder.
@MainActor
@Suite("Llegar a una página, con VoiceOver")
struct PageArrivalTests {
    private func page(_ state: PageState, _ route: Route = .librarySongs) -> (page: PageModel, said: () -> [String]) {
        final class Heard { var texts: [String] = [] }
        let page = PageModel(route: route, source: RecordingSource(), defaults: .temporary()), heard = Heard()
        page.say = { heard.texts.append($0) }
        page.apply(state)
        return (page, { heard.texts })
    }

    @Test func seDiceCuálEs() {
        let (songs, said) = page(PageState(content: .tracks(title: "Canciones", [])))
        songs.contentAppeared()
        #expect(said() == ["Canciones"])
        let (search, silence) = page(PageState(content: .grid(title: "Buscar", [])), .search)
        search.contentAppeared()
        #expect(silence().isEmpty, "Buscar lleva el teclado a su campo, y se oye él")
    }

    @Test func seDiceQueHaFallado() {
        let (page, said) = page(PageState(errorMessage: "Sin conexión."))
        page.errorAppeared()
        #expect(said() == ["\(L10n.loadFailed.text). Sin conexión."])
    }

    /// Con el teclado se oye la fila; con el ratón ya se sabe cuál se ha pulsado.
    @Test func lasFlechasDicenAdóndeSeLlega() {
        let songs = ["Uno", "Dos"].map { TrackRow(id: $0, title: $0, artist: "Ana") }
        let (page, said) = page(PageState(content: .tracks(title: "Canciones", songs)))
        page.moveSelection(to: 1, extending: false)
        page.click(0)
        page.moveSelection(to: 1, extending: true)
        #expect(said() == ["Dos, Ana", "Dos, Ana. \(L10n.selectionMany.text("2"))"])
        page.moveSelection(to: 0, extending: false, in: [TrackRow(id: "x", title: "Otra", artist: "Eva")])
        #expect(said().last == "Otra, Eva. \(L10n.selectionOne.text)")
    }

    @Test func pulsarLaYaElegidaDevuelveElTeclado() {
        let (page, _) = page(PageState(content: .tracks(title: "Canciones", [TrackRow(id: "1", title: "Una", artist: "Ana")])))
        page.click(0)
        let touches = page.touches
        page.click(0)
        #expect(page.touches == touches + 1 && page.selection.rows == [0])
    }
}

@Suite("Escribir para saltar a una canción")
struct TypeSelectTests {
    private let tracks = [("Ámbar", "Zoe"), ("The Beatles", "Ana"), ("Cassette", "Eva"), ("Casa", "The Kinks")].enumerated().map { TrackRow(id: "\($0)", title: $1.0, artist: $1.1, album: "Álbum \($0)") }

    @Test func lasLetrasSeguidasSeSuman() {
        var typed = TypeSelect()
        let start = ContinuousClock.now
        #expect(typed.type("c", at: start) == "c")
        #expect(typed.type("a", at: start + .milliseconds(900)) == "ca")
        #expect(typed.type("b", at: start + .milliseconds(1_950)) == "b", "tras la pausa, otra vez desde el principio")
    }

    @Test func vaALaPrimeraQueEmpiezaAsí() {
        func row(_ text: String, _ field: ListSort.Field? = nil) -> Int? { TypeSelect.row(startingWith: text, in: tracks, sortedBy: field) }
        #expect(row("a") == 0 && row("CAS") == 2 && row("casa") == 3)
        #expect(row("b") == 1 && row("the b") == 1, "con el artículo y sin él")
        #expect(row("k", .artist) == 3 && row("k") == nil && row("") == nil)
    }

    @Test func losAtajosNoSonEscribir() {
        #expect(TypeSelect.isTyping([]) && TypeSelect.isTyping([.shift, .capsLock]))
        for modifier in [EventModifiers.command, .control, .option] { #expect(!TypeSelect.isTyping(modifier)) }
    }

    @Test func inicioYFin() {
        func step(_ key: KeyEquivalent, _ modifiers: EventModifiers = [], count: Int = 5) -> [Int]? {
            TrackKeys.step(key, modifiers, from: TrackSelection(2), count: count, rows: nil).map { [$0.row, $0.extends ? 1 : 0] }
        }
        #expect(step(.home) == [0, 0] && step(.end) == [4, 0] && step(.end, .shift) == [4, 1])
        #expect(step(.home, .command) == nil && step(.end, count: 0) == nil)
    }
}
