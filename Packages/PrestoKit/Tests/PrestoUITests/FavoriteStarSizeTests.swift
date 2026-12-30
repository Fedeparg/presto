import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
struct FavoriteStarSizeTests {
    /// Ancho, en puntos, de lo que se pinta de la estrella de una fila.
    private func width(textScale: CGFloat) throws -> Double {
        let source = RecordingSource()
        source.canEditLibrary = false
        source.favorites?.set(track: "1", true)
        let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        let star = TrackFavoriteStar(track: TrackRow(id: "1", title: "Una", artist: "Ana"), index: 0, route: .librarySongs, isSelected: false, isHovering: false)
        let renderer = ImageRenderer(content: star.padding(20).environment(root).environment(\.textScale, textScale))
        renderer.scale = 4
        let image = try #require(renderer.cgImage)
        var alpha = [UInt8](repeating: 0, count: image.width * image.height)
        alpha.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let columns = Set(alpha.indices.filter { alpha[$0] > 40 }.map { $0 % image.width })
        return Double(try #require(columns.max()) - (try #require(columns.min())) + 1) / 4
    }

    @Test func creceConElTextoSinSalirseDeSuHueco() throws {
        let normal = try width(textScale: 1), large = try width(textScale: 1.5), largest = try width(textScale: 2)
        #expect(large > normal * 1.35, "\(normal) → \(large)")
        // El margen de la fila no crece: más grande, pisaría el número o la carátula.
        #expect(largest <= TrackColumns.inset - 3, "\(largest)")
        #expect(largest >= large)
    }
}
