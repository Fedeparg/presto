import SwiftUI
import Testing
@testable import PrestoUI

/// La biblioteca de quien aún no ha añadido nada: cada página lo dice en vez de quedarse en blanco.
@MainActor
@Suite("Páginas sin nada dentro")
struct EmptyPageTests {
    nonisolated static let empty: [(Route, PageContent)] = [
        (.home, .shelves(title: "Inicio", [])), (.libraryAlbums, .grid(title: "Álbumes", [])), (.librarySongs, .tracks(title: "Canciones", [])),
    ]

    private func mounted(_ content: PageContent, at route: Route) -> Mounted {
        let source = RecordingSource()
        source.page = content
        return Mounted(RootView(source: source, initialRoute: route), isAccessible: true)
    }

    private func says(_ text: String, in window: Mounted) -> Bool { window.elements.contains { $0.label.hasPrefix(text) || $0.value.hasPrefix(text) } }

    @Test(arguments: empty)
    func sinNadaLoDice(route: Route, content: PageContent) async {
        let window = mounted(content, at: route)
        defer { window.close() }
        #expect(await window.until { says(L10n.emptyPage.text, in: window) })
    }

    @Test func conAlgoNoLoDice() async {
        let window = mounted(.tracks(title: "Canciones", [TrackRow(id: "1", title: "Una de prueba", artist: "Ana")]), at: .librarySongs)
        defer { window.close() }
        #expect(await window.until { says("Una de prueba", in: window) })
        #expect(!says(L10n.emptyPage.text, in: window))
    }
}
