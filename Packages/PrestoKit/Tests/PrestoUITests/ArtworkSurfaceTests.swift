import AppKit
import Nuke
import Testing
@testable import PrestoUI

@MainActor
@Suite("Carátulas en una sola copia")
struct ArtworkSurfaceTests {
    private func picture(_ space: String, alpha: CGFloat = 1, side: Int = 300) throws -> CGImage {
        let space = try #require(CGColorSpace(name: space as CFString))
        let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let color = try #require(CGColor(colorSpace: space, components: [0.9, 0.3, 0.1, alpha]))
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side / 2))
        return try #require(context.makeImage())
    }

    private func pixel(_ image: CGImage, y: Int) throws -> [Int] {
        let space = try #require(image.colorSpace)
        let context = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return (0..<4).map { Int(data[y * image.width * 4 + 40 + $0]) }
    }

    @Test("Se ve igual: mismo tamaño, mismos colores y lo transparente sigue siéndolo", arguments: [(CGColorSpace.sRGB as String, 1.0), (CGColorSpace.displayP3 as String, 1.0), (CGColorSpace.sRGB as String, 0.5)])
    func looksTheSame(space: String, alpha: CGFloat) throws {
        let source = try picture(space, alpha: alpha)
        let surface = try #require(ArtworkSurfaceDecoder.surface(of: NSImage(cgImage: source, size: CGSize(width: 150, height: 150))))
        let copy = try #require(surface.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(surface.size == CGSize(width: 150, height: 150) && copy.width == 300 && copy.height == 300)
        #expect(copy.colorSpace?.name as String? == space)
        for y in [20, 280] { #expect(zip(try pixel(source, y: y), try pixel(copy, y: y)).allSatisfy { abs($0 - $1) <= 1 }) }
    }

    @Test("Solo las que se piden reducidas, que son las que se pintan")
    func onlyReduced() throws {
        let png = try #require(NSBitmapImageRep(cgImage: try picture(CGColorSpace.sRGB as String)).representation(using: .png, properties: [:]))
        func decoder(_ userInfo: [ImageRequest.UserInfoKey: Any]) -> (any ImageDecoding)? {
            ArtworkSurfaceDecoder.decoder(for: ImageDecodingContext(request: ImageRequest(url: URL(string: "https://presto.invalid/a.png"), userInfo: userInfo), data: png))
        }
        #expect(!(decoder([:]) is ArtworkSurfaceDecoder))
        let reduced = try #require(decoder([.thumbnailKey: ImageRequest.ThumbnailOptions(size: CGSize(width: 100, height: 100), unit: .pixels)]))
        #expect(reduced is ArtworkSurfaceDecoder)
        #expect(try reduced.decode(png).image.cgImage(forProposedRect: nil, context: nil, hints: nil)?.width == 100)
    }
}
