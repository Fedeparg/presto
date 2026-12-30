import CoreGraphics
import Foundation
import Testing
@testable import PrestoUI

struct ArtworkURLTests {
    private let template = "https://is1-ssl.mzstatic.com/image/thumb/Music/a.jpg/{w}x{h}bb.jpg"

    private func spec(_ template: String, _ width: Int? = nil, _ height: Int? = nil) -> ArtworkSpec {
        ArtworkSpec(urlTemplate: template, width: width, height: height)
    }

    @Test func usesPointsTimesScale() {
        let artwork = spec(template, 3000, 3000)
        let retina = ArtworkRequest(artwork, size: CGSize(width: 188, height: 188), scale: 2)
        let standard = ArtworkRequest(artwork, size: CGSize(width: 188, height: 188), scale: 1)
        #expect(retina?.url.absoluteString.hasSuffix("/376x376bb.jpg") == true)
        #expect(standard?.url.absoluteString.hasSuffix("/188x188bb.jpg") == true)
        #expect(retina?.decodeSize == nil)
    }

    @Test func fillsFormatAndCrop() {
        let url = ArtworkURL.url(template: "https://example.com/a/{w}x{h}{c}.{f}", size: .init(width: 10, height: 20))
        #expect(url?.absoluteString == "https://example.com/a/10x20bb.jpg")
        let webp = ArtworkURL.url(template: "https://example.com/a/{w}x{h}{c}.{f}", size: .init(width: 10, height: 20), format: "webp")
        #expect(webp?.absoluteString == "https://example.com/a/10x20bb.webp")
    }

    @Test func neverAsksForMoreThanTheOriginal() {
        let size = ArtworkURL.pixelSize(covering: .init(width: 540, height: 540), original: .init(width: 300, height: 300))
        #expect(size == .init(width: 300, height: 300))
    }

    @Test func coversATargetWithAnotherAspectRatio() {
        // Imagen apaisada en un hueco cuadrado: sobra por los lados, no falta por arriba.
        #expect(ArtworkURL.pixelSize(covering: .init(width: 400, height: 400), original: .init(width: 4000, height: 2000)) == .init(width: 800, height: 400))
        #expect(ArtworkURL.pixelSize(covering: .init(width: 480, height: 640), original: .init(width: 3000, height: 3000)) == .init(width: 640, height: 640))
        #expect(ArtworkURL.pixelSize(covering: .init(width: 480, height: 640), original: .init(width: 3000, height: 4000)) == .init(width: 480, height: 640))
    }

    @Test func assumesSquareWithoutOriginalSize() {
        #expect(ArtworkURL.pixelSize(covering: .init(width: 480, height: 640), original: nil) == .init(width: 640, height: 640))
        #expect(ArtworkURL.pixelSize(covering: .init(width: 100, height: 100), original: .init(width: 0, height: 0)) == .init(width: 100, height: 100))
    }

    @Test func fixedURLsAreReducedWhenDecoding() {
        let request = ArtworkRequest(spec("https://example.com/user/cover.jpg?sig=abc"), size: CGSize(width: 50, height: 50), scale: 2)
        #expect(request?.url.absoluteString == "https://example.com/user/cover.jpg?sig=abc")
        #expect(request?.decodeSize == .init(width: 100, height: 100))
    }

    @Test(arguments: ["", "   ", "no es una url", "file:///etc/hosts", "javascript:alert(1)", "https://"])
    func rejectsInvalidTemplates(template: String) {
        #expect(ArtworkRequest(spec(template), size: CGSize(width: 50, height: 50), scale: 2) == nil)
    }

    @Test func missingArtworkHasNoRequest() {
        #expect(ArtworkRequest(nil, size: CGSize(width: 50, height: 50), scale: 2) == nil)
    }
}

@MainActor
struct ArtworkPipelineTests {
    @Test func honoursTheMemoryLimit() {
        ArtworkPipeline.configure(.init(memoryLimitMB: 7, diskLimitMB: 50, directory: FileManager.default.temporaryDirectory.appending(path: "PrestoUITests-\(UUID())")))
        #expect(ArtworkPipeline.pipeline.configuration.imageCache != nil)
        #expect(ArtworkPipeline.memoryLimitBytes == 7 * 1_048_576)
    }
}
