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
            let card = MediaCard(id: "1", title: "Azotea", subtitle: "Ana", route: .album(id: "1", library: false)), size = CGSize(width: 240, height: 320)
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
    }
}
