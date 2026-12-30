import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
@Suite("Botón de añadir el lanzamiento", .serialized)
struct ReleaseAddButtonTests {
    /// Se añade por el menú contextual de la misma tarjeta, y luego Apple lo rechaza.
    @Test func seEnteraDeLoQueSeHaceFueraDeÉl() async {
        let source = RecordingSource()
        let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        let mounted = Mounted(ReleaseAddButton(card: MediaCard(id: "7", title: "Disco", route: .album(id: "7", library: false))).environment(root), isAccessible: true)
        defer { mounted.close() }
        await mounted.settle()
        #expect(mounted.element(L10n.addToLibrary.text) != nil && mounted.element(L10n.inLibrary.text) == nil)
        source.menu?.membership = .canRemove
        source.libraryRevision?.bump()
        await mounted.settle(40)
        #expect(mounted.element(L10n.addToLibrary.text) == nil && mounted.element(L10n.inLibrary.text) != nil)
        source.menu?.membership = .canAdd
        source.libraryRevision?.bump()
        await mounted.settle(40)
        #expect(mounted.element(L10n.addToLibrary.text) != nil && mounted.element(L10n.inLibrary.text) == nil)
    }
}
