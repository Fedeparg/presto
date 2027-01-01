import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Los botones que salen encima de una tarjeta.
@MainActor
@Suite("Botones de las tarjetas")
struct CardButtonsTests {
    private static let album = MediaCard(id: "1", title: "Azotea", subtitle: "Ana", route: .album(id: "1", library: false))

    @Test("Un álbum tiene los dos; una lista de más tarjetas, ninguno")
    func which() {
        #expect(Self.album.isPlayable && Self.album.hasMenu)
        let list = MediaCard(id: "3", title: "Pop", route: .shelf(id: "1", title: "Pop"))
        #expect(!list.isPlayable && !list.hasMenu)
    }
}

extension MountedTests {
    @MainActor struct CardButtonsMountedTests {
        /// Los de una fila de cualquier ancho, pintados: a la izquierda y a la derecha, a la misma distancia del borde.
        @Test(arguments: [120, 185, 335] as [CGFloat])
        func corners(side: CGFloat) throws {
            let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            let view = CardCornerButtons(card: MediaCard(id: "1", title: "Azotea", route: .album(id: "1", library: false)), size: CGSize(width: side, height: side)).background(.white).environment(root)
            let image = try #require(ImageRenderer(content: view).cgImage), wide = image.width
            var gray = [UInt8](repeating: 0, count: wide * image.height)
            gray.withUnsafeMutableBytes {
                CGContext(data: $0.baseAddress, width: wide, height: image.height, bitsPerComponent: 8, bytesPerRow: wide, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                    .draw(image, in: CGRect(x: 0, y: 0, width: wide, height: image.height))
            }
            let row = Int(side - CardButtonMetrics.margin - CardButtonMetrics.side / 2 - 10), columns = (0..<wide).filter { gray[row * wide + $0] < 200 }
            let (first, last) = (try #require(columns.first), try #require(columns.last))
            #expect(abs(first - (wide - 1 - last)) <= 1 && first >= 10 && first < 20, "de \(first) a \(last) en \(wide)")
            #expect(columns.count < 60, "dos botones, y nada en medio")
            #expect((0..<Int(side - CardButtonMetrics.margin - CardButtonMetrics.side) - 1).allSatisfy { gray[$0 * wide + wide / 2] > 250 }, "por encima no hay nada")
        }

        private func buttons(of view: some View, size: CGSize) async -> Int {
            let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            BodyCount.reset()
            let mounted = Mounted(view.environment(root), size: size)
            defer { mounted.close() }
            await mounted.settle()
            return BodyCount.counts["CardMoreButton"] ?? 0
        }

        /// Con el ratón encima, las cuatro clases de tarjeta tienen «…»; sin él, no se construye ninguno.
        @Test func everyKindOfCardHasTheMenu() async {
            let card = Self.card, size = CGSize(width: 240, height: 320)
            let views: [AnyView] = [
                AnyView(MediaCardView(card: card, side: 185)), AnyView(LargeCardView(card: card, size: size)),
                AnyView(TileCardView(card: card, size: CGSize(width: 240, height: 135))), AnyView(CompactCardView(card: card, size: CGSize(width: 240, height: 64))),
            ]
            for view in views {
                #expect(await buttons(of: view, size: size) == 0)
                UIAutomation.simulatesHover = true
                let shown = await buttons(of: view, size: size)
                UIAutomation.simulatesHover = false
                #expect(shown > 0)
            }
        }

        private static let card = MediaCard(id: "1", title: "Azotea", subtitle: "Ana", route: .album(id: "1", library: false))

        private func mount(isKey: Bool = false) -> (Mounted, RecordingSource) {
            let source = RecordingSource(), root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            return (Mounted(MediaCardView(card: Self.card, side: 185).environment(root), size: CGSize(width: 185, height: 225), isAccessible: true, isKey: isKey), source)
        }

        /// Sin nada señalado no hay botones ni menú: con cada tarjeta que pasara por debajo del ratón se montarían.
        @Test("Salen al entrar el ratón en la tarjeta y se van al salir")
        func followTheMouse() async {
            let (mounted, _) = mount()
            defer { mounted.close() }
            await mounted.settle()
            BodyCount.reset()
            await mounted.settle()
            #expect(isShown(mounted) == false && BodyCount.counts["CardMoreButton"] == nil && BodyCount.counts["LibraryMenuItems"] == nil)
            mounted.mouse(.mouseEntered, x: 90, y: 90)
            #expect(await mounted.until { isShown(mounted) })
            #expect(BodyCount.counts["LibraryMenuItems"] == nil, "el menú no se hace hasta que se abre")
            mounted.mouse(.mouseExited, x: 90, y: 90)
            #expect(await mounted.until { !isShown(mounted) })
        }

        @Test("Con el menú abierto se quedan aunque el ratón se vaya, y al cerrarlo desaparecen")
        func stayWithTheMenu() async {
            let (mounted, _) = mount()
            defer { mounted.close() }
            await mounted.settle()
            mounted.mouse(.mouseEntered, x: 90, y: 90)
            #expect(await mounted.until { isShown(mounted) })
            NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: nil)
            mounted.mouse(.mouseExited, x: 90, y: 90)
            await mounted.settle(20)
            #expect(isShown(mounted))
            NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: nil)
            #expect(await mounted.until { !isShown(mounted) })
        }

        @Test("«…» ofrece lo mismo que el clic derecho")
        func theMoreButtonHasTheSameMenu() async {
            let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            let menu = NSHostingMenu(rootView: CardMoreButton.items(Self.card, root))
            menu.update()
            let (mounted, _) = mount()
            defer { mounted.close() }
            await mounted.settle()
            let titles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
            #expect(titles.count > 4 && titles == mounted.menu(x: 90, y: 90), "\(titles)")
        }

        /// Con el tabulador se llega de la tarjeta a reproducir y de ahí a «…». Una ventana que no se enseña no abre menús:
        /// se mira que llegue el espacio, que es lo que sí los abre.
        @Test("Intro reproduce en uno, y en el otro pulsa el espacio")
        func returnPressesThem() async {
            CardHands.shared.useKeyboard()
            let (mounted, source) = mount(isKey: true)
            defer { mounted.close() }
            await mounted.settle()
            mounted.window.recalculateKeyViewLoop()
            mounted.window.makeFirstResponder(mounted.window.contentView?.nextValidKeyView)
            for _ in 0..<5 where source.played.isEmpty {
                await mounted.settle(10)
                mounted.window.selectNextKeyView(nil)
                await mounted.settle(10)
                mounted.key("\r", code: 36)
            }
            #expect(await mounted.until { source.played.map(\.id) == ["1"] })
            mounted.window.selectNextKeyView(nil)
            await mounted.settle(10)
            var posted: [UInt16] = []
            let post = SpaceKey.post
            SpaceKey.post = { posted.append($0.keyCode) }
            defer { SpaceKey.post = post }
            mounted.key("\r", code: 36)
            #expect(posted == [49, 49], "pulsado y soltado")
            #expect(source.played.count == 1)
        }

        /// Los botones se ven en los anillos de foco que pone SwiftUI: uno por cada cosa que se puede pulsar.
        private func isShown(_ mounted: Mounted) -> Bool { mounted.window.contentView.map { $0.subviews.filter { $0.frame.width == CardButtonMetrics.side }.count == 2 } ?? false }
    }
}
