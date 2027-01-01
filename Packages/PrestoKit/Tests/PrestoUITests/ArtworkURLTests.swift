import AppKit
import Foundation
import Nuke
import Testing
@testable import PrestoUI

struct ArtworkURLTests {
    private let template = "https://is1-ssl.mzstatic.com/image/thumb/Music/a.jpg/{w}x{h}bb.jpg"

    private func spec(_ template: String, _ width: Int? = nil, _ height: Int? = nil) -> ArtworkSpec {
        ArtworkSpec(urlTemplate: template, width: width, height: height)
    }

    /// Cada ancho de ventana y cada densidad piden la misma: si no, cambiar de tamaño es volver a bajarlo todo.
    @Test func asksForFewSizes() {
        func asked(_ artwork: ArtworkSpec, _ shape: MediaCard.Shape) -> Set<URL> {
            Set(stride(from: CGFloat(120), through: 320, by: 1).compactMap { ArtworkRequest(artwork, size: shape.size(width: $0), scale: 2)?.url })
        }
        #expect(asked(spec(template, 3000, 3000), .square).count == 1)
        #expect(asked(spec(template), .square).count == 1)
        #expect(asked(spec(template, 1920, 1080), .wide).count == 1)
        #expect(asked(spec("https://example.com/a/{w}x{h}sr.jpg", 4320, 1080), .wide).map(\.absoluteString) == ["https://example.com/a/640x360sr.jpg"])
        #expect([1, 160, 161, 640, 641, 1280, 1281, 1921].map(ArtworkURL.step) == [160, 160, 640, 640, 1280, 1280, 1920, 2560])
    }

    @Test func coversPointsTimesScale() {
        let artwork = spec(template, 3000, 3000)
        let retina = ArtworkRequest(artwork, size: CGSize(width: 188, height: 188), scale: 2)
        let standard = ArtworkRequest(artwork, size: CGSize(width: 188, height: 188), scale: 1)
        #expect(retina?.url.absoluteString.hasSuffix("/640x640bb.jpg") == true)
        #expect(standard?.url.absoluteString.hasSuffix("/640x640bb.jpg") == true)
        #expect(retina?.decodeSize == nil && retina != standard, "se decodifican a distinto tamaño")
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

    @Test func asksForTheExactSlotWhenTheServerCrops() {
        // Las tarjetas de «Recomendaciones»: dicen medir 4320×1080, pero `cc` devuelve un cuadrado del lado mayor.
        let hero = ArtworkRequest(spec("https://example.com/a.png/{w}x{h}cc.jpg", 4320, 1080), size: CGSize(width: 244, height: 244), scale: 2)
        #expect(hero?.url.absoluteString == "https://example.com/a.png/640x640cc.jpg")
        let radio = ArtworkRequest(spec("https://example.com/a.png/{w}x{h}sr.jpg", 4320, 1080), size: CGSize(width: 188, height: 188), scale: 2)
        #expect(radio?.url.absoluteString == "https://example.com/a.png/640x640sr.jpg")
        // La misma imagen con `bb` llega entera: hay que pedirla ancha para que cubra el hueco.
        let fitted = ArtworkRequest(spec("https://example.com/a.png/{w}x{h}bb.jpg", 4320, 1080), size: CGSize(width: 188, height: 188), scale: 2)
        #expect(fitted?.url.absoluteString == "https://example.com/a.png/2560x640bb.jpg")
    }

    @Test(arguments: [
        ("https://example.com/a/{w}x{h}cc.jpg", true),
        ("https://example.com/a/{w}x{h}sr.jpg", true),
        ("https://example.com/a/{w}x{h}SC.DN02.jpg?l=en-GB", true),
        ("https://example.com/a/{w}x{h}AM.RSMA04.jpg?imgLeft=x", true),
        ("https://example.com/a/{w}x{h}bb.jpg", false),
        ("https://example.com/a/{w}x{h}{c}.{f}", false),
        ("https://example.com/a/{w}x{h}.jpg", false),
        ("https://example.com/a/{w}x{h}ccx.jpg", false),
        ("https://example.com/cc/cover.jpg", false),
    ])
    func knowsWhichTemplatesCrop(template: String, crops: Bool) {
        #expect(ArtworkURL.serverCrops(template) == crops)
    }

    @Test func croppedRequestsNeverExceedTheOriginal() {
        let template = "https://example.com/a/{w}x{h}sr.jpg"
        #expect(ArtworkURL.pixelSize(for: .init(width: 540, height: 540), original: .init(width: 300, height: 300), template: template) == .init(width: 300, height: 300))
        #expect(ArtworkURL.pixelSize(for: .init(width: 600, height: 800), original: .init(width: 400, height: 400), template: template) == .init(width: 300, height: 400))
        #expect(ArtworkURL.pixelSize(for: .init(width: 480, height: 640), original: nil, template: template) == .init(width: 480, height: 640))
        #expect(ArtworkURL.pixelSize(for: .init(width: 0, height: 0), original: .init(width: 0, height: 0), template: template) == .init(width: 1, height: 1))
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
@Suite(.serialized) struct ArtworkPipelineTests {
    /// Antes usaba la de la app de verdad: las pruebas y `UIPreview` llenaban la caché de quien usa este Mac.
    @Test("Si no se dice carpeta, no se guarda nada en el disco")
    func withoutAFolderNothingGoesToDisk() {
        ArtworkPipeline.configure()
        #expect(ArtworkPipeline.pipeline.configuration.dataCache == nil)
    }

    /// Con carpeta: sin ella no se guarda nada en el disco.
    @Test func forgettingEverythingAlsoEmptiesTheDisk() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "PrestoUITests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        ArtworkPipeline.configure(.init(directory: directory))
        let pipeline = ArtworkPipeline.pipeline
        let request = ImageRequest(url: URL(string: "https://example.com/foto.jpg"))
        let image = NSImage(size: CGSize(width: 1, height: 1), flipped: false) { _ in true }
        pipeline.cache.storeCachedImage(ImageContainer(image: image), for: request, caches: .memory)
        pipeline.cache.storeCachedData(Data("foto".utf8), for: request)
        try #require(pipeline.configuration.dataCache as? DataCache).flush()
        // Sin lo que apunta Nuke para sí a los cinco segundos de crear la carpeta.
        func files() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { !$0.hasPrefix(".") } }
        #expect(!files().isEmpty && pipeline.cache.containsCachedImage(for: request, caches: .memory))
        await ArtworkPipeline.removeAll()
        #expect(files().isEmpty)
        #expect(!pipeline.cache.containsCachedImage(for: request) && pipeline.cache.cachedData(for: request) == nil)
    }

    @Test func honoursTheMemoryLimit() {
        ArtworkPipeline.configure(.init(memoryLimitMB: 7, diskLimitMB: 50, directory: FileManager.default.temporaryDirectory.appending(path: "PrestoUITests-\(UUID())")))
        #expect(ArtworkPipeline.pipeline.configuration.imageCache != nil)
        #expect(ArtworkPipeline.memoryLimitBytes == 7 * 1_048_576)
    }
}
