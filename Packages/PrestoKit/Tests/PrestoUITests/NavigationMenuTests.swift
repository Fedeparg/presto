import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
private final class Source: PageSource {
    func cachedState(for route: Route) -> PageState? { nil }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
}

/// Lo que se apaga en el menú «Ir» con la letra a pantalla completa, mirado en las órdenes montadas.
@MainActor
@Suite("El menú «Ir» montado")
struct NavigationMenuEnabledTests {
    @Test func conLaLetraAPantallaCompletaSeApagaEntero() async {
        let root = RootModel(source: Source(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        root.open(.libraryAlbums)
        root.open(.librarySongs)
        root.goBack()
        let menu = VStack {
            HistoryMenu(root: root)
            SectionMenu(root: root)
        }
        let mounted = Mounted(menu, size: CGSize(width: 400, height: 800), isAccessible: true)
        defer { mounted.close() }
        let titles = ([L10n.back, .forward, .reload, .search] + (SectionCommand.appleMusic + SectionCommand.library).map(\.title)).map(\.text)
        func enabled() -> [String] { titles.filter { mounted.element($0)?.isEnabled == true } }
        #expect(await mounted.until { enabled() == titles }, "\(enabled())")
        root.toggleLyricsFullScreen()
        #expect(await mounted.until { titles.allSatisfy { mounted.element($0)?.isEnabled == false } }, "siguen: \(enabled())")
    }
}
