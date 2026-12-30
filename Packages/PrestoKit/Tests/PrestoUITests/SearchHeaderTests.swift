import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

extension MountedTests {
    /// El campo de Buscar y el selector de dónde se busca, según el ancho de la página y el tamaño del texto.
    @MainActor struct SearchHeaderTests {
        private func mount(width: CGFloat, textScale: CGFloat) async -> Mounted {
            let source = RecordingSource()
            let root = RootModel(source: source, initialRoute: .search, search: source, isDebugPanelVisible: false, defaults: .temporary())
            let page = SearchPage(landing: root.page(for: root.navigation.current), search: root.search).environment(root)
                .environment(\.textScale, textScale)
                .environment(\.pageLayout, PageLayout(width: width, textScale: textScale))
            let mounted = Mounted(page, size: CGSize(width: width, height: 480), isAccessible: true)
            await mounted.settle()
            return mounted
        }

        /// 522 puntos es la página de la ventana mínima.
        @Test(arguments: [1, 1.5, 2] as [CGFloat]) func theScopeGrowsWithTheText(_ textScale: CGFloat) async throws {
            let mounted = await mount(width: 522, textScale: textScale)
            defer { mounted.close() }
            let control = try #require(mounted.views(NSSegmentedControl.self).first)
            #expect(control.font?.pointSize == 13 * textScale)
            let label = NSAttributedString(string: SearchScope.library.title.text, attributes: [.font: NSFont.systemFont(ofSize: 13 * textScale)]).size()
            #expect(control.frame.height >= label.height && control.frame.width > 2 * label.width)
            #expect(control.convert(control.bounds, to: nil).maxX <= 522 - PageLayout.margin)
        }

        /// Con un panel abierto en la ventana mínima no caben los dos nombres: sale un menú con el elegido, y la
        /// página no se ensancha por debajo del panel.
        @Test(arguments: [1, 2] as [CGFloat]) func withoutRoomItIsAMenu(_ textScale: CGFloat) async throws {
            let mounted = await mount(width: 252, textScale: textScale)
            defer { mounted.close() }
            #expect(mounted.views(NSSegmentedControl.self).allSatisfy { $0.isHiddenOrHasHiddenAncestor })
            let menu = try #require(mounted.element(L10n.searchScope.text))
            #expect(menu.value == SearchScope.appleMusic.title.text)
            let field = try #require(mounted.views(NSTextField.self).first { $0.isEditable })
            #expect(field.convert(field.bounds, to: nil).maxX <= 252 - PageLayout.margin)
        }

        /// El texto de ayuda del sistema no se acorta con el cursor en el campo: lo pinta la página, y el campo
        /// sigue llamándose igual para VoiceOver.
        @Test func theHintIsNotTheSystemsButTheFieldKeepsItsName() async throws {
            let mounted = await mount(width: 522, textScale: 2)
            defer { mounted.close() }
            let field = try #require(mounted.views(NSTextField.self).first { $0.isEditable })
            #expect((field.placeholderString ?? "").isEmpty && (field.placeholderAttributedString?.string ?? "").isEmpty)
            #expect(mounted.elements.contains { $0.role == "AXTextField" && $0.label == L10n.searchPrompt.text })
            #expect(mounted.elements.contains { $0.role == "AXRadioGroup" && $0.label == L10n.searchScope.text })
        }
    }
}
