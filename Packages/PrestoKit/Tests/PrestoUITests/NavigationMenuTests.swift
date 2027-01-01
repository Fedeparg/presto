import SwiftUI
import Testing
@testable import PrestoUI

private typealias Source = EmptySource

/// El menú «Ir» con la letra a pantalla completa, mirado en las órdenes montadas: ir a otra página la cierra,
/// así que solo se apaga recargar la que tapa.
@MainActor
@Suite("El menú «Ir» montado", .alone)
struct NavigationMenuEnabledTests {
    @Test func conLaLetraAPantallaCompletaSoloSeApagaRecargar() async {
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
        let titles = ([L10n.forward, .reload, .search] + (SectionCommand.appleMusic + SectionCommand.library).map(\.title)).map(\.text)
        func enabled() -> [String] { titles.filter { mounted.element($0)?.isEnabled == true } }
        #expect(await mounted.until { enabled() == titles }, "\(enabled())")
        root.toggleLyricsFullScreen()
        #expect(await mounted.until { enabled() == titles.filter { $0 != L10n.reload.text } }, "\(enabled())")
    }
}
