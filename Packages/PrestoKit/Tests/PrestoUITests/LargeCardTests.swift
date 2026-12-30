import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
@Suite("Tarjetas grandes")
struct LargeCardTests {
    /// La tarjeta pintada, sin enseñarla, en grises y a un píxel por punto.
    private func pixels(_ card: MediaCard, _ size: CGSize, textScale: CGFloat) throws -> [UInt8] {
        let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        let renderer = ImageRenderer(content: LargeCardView(card: card, size: size).environment(root).environment(\.textScale, textScale))
        let image = try #require(renderer.cgImage), (wide, high) = (Int(size.width), Int(size.height))
        #expect(image.width == wide && image.height == high)
        var gray = [UInt8](repeating: 0, count: wide * high)
        gray.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: wide, height: high))
        }
        return gray
    }

    /// En qué filas de la tarjeta se ve el texto: las que cambian al quitarlo.
    private func textRows(title: String, subtitle: String?, width: CGFloat, textScale: CGFloat) throws -> (rows: [Int], size: CGSize) {
        let layout = PageLayout(width: width, textScale: textScale), size = CGSize(width: layout.largeCardWidth, height: layout.largeCardHeight)
        let artwork = ArtworkSpec(urlTemplate: "https://example.com/{w}x{h}.jpg", width: 1000, height: 1000, backgroundHex: "202020")
        func card(_ title: String, _ subtitle: String?) -> MediaCard { MediaCard(id: "1", title: title, subtitle: subtitle, artwork: artwork, route: .album(id: "1", library: false)) }
        let with = try pixels(card(title, subtitle), size, textScale: textScale), without = try pixels(card("", nil), size, textScale: textScale)
        let wide = Int(size.width)
        return ((0..<Int(size.height)).filter { y in (y * wide..<(y + 1) * wide).contains { abs(Int(with[$0]) - Int(without[$0])) > 40 } }, size)
    }

    /// En la ventana mínima con la cola abierta, en la mínima sin ella y en la de referencia.
    @Test(arguments: [252, 522, 1088] as [CGFloat], [1, 1.5, 2] as [CGFloat])
    func elTextoVaDebajoDeLaCarátula(width: CGFloat, textScale: CGFloat) throws {
        let (rows, size) = try textRows(title: "Marta Quiroga y artistas similares de siempre", subtitle: "Los Faros, Hotel Norte, DJ Persiana, Óscar Lindes, Violeta & The Fuses y más", width: width, textScale: textScale)
        let (first, last) = (try #require(rows.first), try #require(rows.last))
        #expect(CGFloat(first) >= size.width, "empieza en \(first), y la carátula acaba en \(size.width)")
        #expect(CGFloat(last) <= size.height - 12)
        // Dos líneas de título y al menos una de subtítulo.
        #expect(CGFloat(last - first) > 40 * textScale)
    }
}
