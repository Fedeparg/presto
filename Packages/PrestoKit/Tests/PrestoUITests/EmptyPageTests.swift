import SwiftUI
import Testing
@testable import PrestoUI

/// La biblioteca de quien aún no ha añadido nada: cada página lo dice en vez de quedarse en blanco.
@MainActor
@Suite("Páginas sin nada dentro", .alone)
struct EmptyPageTests {
    nonisolated static let empty: [(Route, PageContent)] = [
        (.home, .shelves(title: "Inicio", [])), (.libraryAlbums, .grid(title: "Álbumes", [])), (.librarySongs, .tracks(title: "Canciones", [])),
        (.playlist(id: "p.1", library: true), .detail(DetailHeader(title: "Para el viaje"), tracks: [], more: [])),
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
        #expect(await window.until { says(EmptyNotice(route).title, in: window) })
        #expect((window.element(L10n.retry.text) != nil) == (route == .home), "solo se reintenta lo que viene de Apple")
    }

    @Test func conAlgoNoLoDice() async {
        let window = mounted(.tracks(title: "Canciones", [TrackRow(id: "1", title: "Una de prueba", artist: "Ana")]), at: .librarySongs)
        defer { window.close() }
        #expect(await window.until { says("Una de prueba", in: window) })
        #expect(!says(EmptyNotice(.librarySongs).title, in: window))
    }

    /// Cada sección lo dice con lo suyo, y buscando se dice lo que no se ha encontrado.
    @Test func cadaUnaConSuTexto() {
        let routes: [Route] = [.librarySongs, .libraryAlbums, .libraryArtists, .playlist(id: "p.1", library: true), .home]
        #expect(Set(routes.map { EmptyNotice($0).title }).count == routes.count)
        #expect(EmptyNotice(.playlist(id: "p.1", library: true)).hint != nil && EmptyNotice(.playlist(id: "1", library: false)).hint == nil)
        #expect(EmptyNotice(.librarySongs, filter: " zzz ").title == L10n.searchNoResults.text("zzz"))
    }

    @Test func buscandoSinResultadosLoDiceYSeVuelve() async throws {
        let source = RecordingSource()
        source.page = .tracks(title: "Canciones", [TrackRow(id: "1", title: "Una de prueba", artist: "Ana")])
        let root = RootModel(source: source, initialRoute: .librarySongs, isDebugPanelVisible: false, defaults: .temporary())
        let page = root.page(for: root.navigation.current)
        let window = Mounted(PageView(page: page).environment(root), isAccessible: true)
        defer { window.close() }
        page.filter("zzz")
        #expect(await window.until { says(L10n.searchNoResults.text("zzz"), in: window) })
        page.filter("")
        #expect(await window.until { says("Una de prueba", in: window) })
    }
}
