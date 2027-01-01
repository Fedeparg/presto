import AppKit
import Foundation
import Metrics
import Nuke
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import PrestoUI

/// Un servidor de mentira de carátulas subidas: apunta lo que se le pide y contesta 403 a lo caducado.
private final class FakeUploads: Sendable {
    private let state = Mutex<(requests: [URL], bytes: Int)>(([], 0))
    let image: Data
    /// Las firmas que ya no valen.
    let expired: Set<String>

    init(image: Data, expired: Set<String> = []) {
        self.image = image
        self.expired = expired
    }

    var requests: [URL] { state.withLock { $0.requests } }
    var bytes: Int { state.withLock { $0.bytes } }

    var download: ArtworkDownload {
        { [self] url in
            let isExpired = expired.contains { url.query()?.contains("X-Amz-Signature=\($0)") == true }
            let body = isExpired ? Data("caducada".utf8) : image
            state.withLock { $0.requests.append(url); $0.bytes += body.count }
            return (body, isExpired ? 403 : 200)
        }
    }
}

/// No contesta a las imágenes «lenta…» ni «en-cola» hasta que se llama a `release()`.
private final class HeldUploads: Sendable {
    private struct State {
        var started = 0
        var cancelled = 0
        var isReleased = false
    }
    private let state = Mutex(State())
    let image: Data

    init(image: Data) { self.image = image }

    var started: Int { state.withLock { $0.started } }
    var cancelled: Int { state.withLock { $0.cancelled } }
    func release() { state.withLock { $0.isReleased = true } }

    var download: ArtworkDownload {
        { [self] url in
            state.withLock { $0.started += 1 }
            while url.path().contains("guardada") == false, !state.withLock({ $0.isReleased }) {
                do { try await Task.sleep(for: .milliseconds(5)) } catch {
                    state.withLock { $0.cancelled += 1 }
                    throw error
                }
            }
            return (image, 200)
        }
    }
}

/// Un `Mutex` que se puede compartir entre cierres.
private final class Shared<Value>: Sendable {
    let state: Mutex<Value>
    init(_ value: consuming sending Value) { state = Mutex(value) }
}

private func signed(_ signature: String, object: String = "abc") -> String {
    "https://store-1.blobstore.example.com/u/\(object)/image?X-Amz-Date=\(signature)&X-Amz-Expires=86400&X-Amz-Signature=\(signature)"
}

/// Ruido, para que pese de verdad. Con `isClear`, transparente del todo.
private func noise(_ width: Int, _ height: Int, type: UTType = .png, orientation: Int = 1, isClear: Bool = false) -> Data {
    var pixels = [UInt32](repeating: 0, count: width * height)
    if !isClear { pixels.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) } }
    let alpha: CGImageAlphaInfo = isClear ? .premultipliedLast : .noneSkipLast
    let context = pixels.withUnsafeMutableBytes {
        CGContext(data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: alpha.rawValue)!.makeImage()!
    }
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context, [kCGImagePropertyOrientation: orientation] as CFDictionary)
    CGImageDestinationFinalize(destination)
    return data as Data
}

private func pixels(_ data: Data) -> [Int] {
    let image = NSBitmapImageRep(data: data)
    return [image?.pixelsWide ?? 0, image?.pixelsHigh ?? 0]
}

private func temporary() -> URL { FileManager.default.temporaryDirectory.appending(path: "PrestoUITests-\(UUID())") }

/// Los archivos de la caché, con su tamaño, una vez escrito todo.
@MainActor private func stored(in directory: URL) -> [Int] {
    (ArtworkPipeline.pipeline.configuration.dataCache as? DataCache)?.flush()
    let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
    return files.filter { !$0.lastPathComponent.hasPrefix(".") }.compactMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }
}

/// Contesta sin red a la descarga de verdad: el último trozo de la ruta es el estado. A `/colgada` no
/// contesta nunca, y apunta que se la han cancelado.
private final class StubProtocol: URLProtocol, @unchecked Sendable {
    static let cancelled = Mutex<Set<URL>>([])
    static let started = Mutex<Set<URL>>([])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        Self.started.withLock { _ = $0.insert(url) }
        guard let status = Int(url.lastPathComponent) else { return }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("cuerpo \(status)".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        Self.cancelled.withLock { _ = $0.insert(request.url!) }
    }
}

@MainActor
struct ArtworkDownloadTests {
    private var download: ArtworkDownload {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return ReducedArtworkStore.download(with: configuration)
    }

    @Test("La descarga de verdad da los bytes y el estado que contesta el servidor", arguments: [200, 403, 404, 503])
    func reportsTheStatus(status: Int) async throws {
        let (data, answered) = try await download(URL(string: "https://caratulas.example.com/\(status)")!)
        #expect(answered == status)
        #expect(data == Data("cuerpo \(status)".utf8))
    }

    @Test("La descarga de verdad se cancela con la tarea que la espera")
    func cancelsWithItsTask() async throws {
        let url = URL(string: "https://caratulas.example.com/colgada")!
        let download = download
        let task = Task { try await download(url) }
        #expect(await eventually { StubProtocol.started.withLock { $0.contains(url) } })
        task.cancel()
        #expect(await eventually { StubProtocol.cancelled.withLock { $0.contains(url) } })
        await #expect(throws: (any Error).self) { try await task.value }
    }
}

struct ArtworkIdentityTests {
    private func id(_ address: String) -> String { ArtworkPipeline.resourceID(of: URL(string: address)!) }

    @Test("La misma imagen con otra firma es la misma")
    func signatureDoesNotCount() {
        #expect(id(signed("a")) == id(signed("b")))
        #expect(id(signed("a")) != id(signed("a", object: "otra")))
    }

    @Test("Los mosaicos comparten la ruta: los distinguen sus parámetros")
    func mosaicsKeepTheirParameters() {
        let path = "https://is1-ssl.example.com/image/thumb/gen/600x600AM.PDCXS01.jpg"
        #expect(id("\(path)?c1=111111&vkey=1&signature=aa") != id("\(path)?c1=222222&vkey=1&signature=bb"))
        #expect(id("\(path)?c1=111111&vkey=1") == id("\(path)?vkey=1&c1=111111"), "el orden no cuenta")
    }

    @Test("Se guarda con el lado corto a 1200 como mucho, sin recodificar lo que ya es pequeño")
    func reducesOnlyWhatIsBig() throws {
        #expect(ReducedArtworkStore.side(covering: 80) == 1200 && ReducedArtworkStore.side(covering: 1201) == 2400)
        let wide = try #require(ReducedArtworkStore.reduced(noise(2000, 1600), side: 1200))
        #expect(pixels(wide) == [1500, 1200])
        let small = noise(300, 300)
        #expect(ReducedArtworkStore.reduced(small, side: 1200) == small)
        #expect(ReducedArtworkStore.reduced(Data("no es una imagen".utf8), side: 1200) == nil)
    }

    @Test("Una foto hecha con el móvil de lado se guarda derecha")
    func keepsTheOrientation() throws {
        // Orientación 6: hay que girarla un cuarto de vuelta.
        let photo = try #require(ReducedArtworkStore.reduced(noise(2000, 1600, type: .jpeg, orientation: 6), side: 1200))
        #expect(pixels(photo) == [1200, 1500])
        let source = try #require(CGImageSourceCreateWithData(photo as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        #expect(properties?[kCGImagePropertyOrientation] as? Int ?? 1 == 1, "ya girada: que nadie la gire otra vez")
    }

    @Test("Lo transparente sigue siéndolo; lo demás se guarda en JPEG")
    func keepsTheTransparency() throws {
        let clear = try #require(ReducedArtworkStore.reduced(noise(2000, 2000, isClear: true), side: 1200))
        #expect(NSBitmapImageRep(data: clear)?.colorAt(x: 600, y: 600)?.alphaComponent == 0)
        let opaque = try #require(ReducedArtworkStore.reduced(noise(2000, 2000), side: 1200))
        #expect(CGImageSourceCreateWithData(opaque as CFData, nil).flatMap(CGImageSourceGetType) as String? == UTType.jpeg.identifier)
    }
}

/// Con la canalización compartida: van con las demás que la configuran, de una en una.
extension ArtworkPipelineTests {
    private func configure(_ server: FakeUploads, directory: URL, renew: ArtworkRenewal? = nil) {
        var configuration = ArtworkPipeline.Configuration(directory: directory, renew: renew)
        configuration.download = server.download
        ArtworkPipeline.configure(configuration)
    }

    private func request(_ address: String, side: CGFloat) throws -> ArtworkRequest {
        try #require(ArtworkRequest(ArtworkSpec(urlTemplate: address), size: CGSize(width: side, height: side), scale: 2))
    }

    private func width(_ image: NSImage) -> Int { image.cgImage(forProposedRect: nil, context: nil, hints: nil)?.width ?? 0 }

    @Test("Una subida grande: se baja una vez, se guarda reducida y se decodifica al tamaño que se pinta")
    func downloadsAnUploadOnlyOnce() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = FakeUploads(image: noise(2000, 2000))
        configure(server, directory: directory)

        #expect(width(try await request(signed("a"), side: 40).load()) == 80)
        #expect(server.bytes == server.image.count && server.bytes > 10_000_000)
        let files = stored(in: directory)
        #expect(files.count == 1 && files[0] < 2_000_000, "en disco, la reducida: \(files)")

        // Sin memoria y con otra firma: sale del disco.
        ArtworkPipeline.purgeMemoryCache()
        #expect(width(try await request(signed("b"), side: 40).load()) == 80)
        // Otro tamaño de la misma imagen, también.
        #expect(width(try await request(signed("c"), side: 270).load()) == 540)
        // Y con la memoria caliente sale a la primera aunque la dirección sea nueva.
        #expect(try request(signed("d"), side: 40).cachedImage != nil)
        #expect(server.requests.count == 1)
    }

    @Test("Una copia dañada en disco se vuelve a bajar, una vez", arguments: [0, 7, 100, 60_000])
    func replacesADamagedCopy(length: Int) async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        // En JPEG, que cortado se sigue decodificando: se vería a medias.
        let server = FakeUploads(image: noise(300, 300, type: .jpeg))
        configure(server, directory: directory)
        _ = try await request(signed("a"), side: 40).load()
        let whole = try #require(stored(in: directory).first)
        #expect(whole > 60_000)
        let file = try #require(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .first { !$0.lastPathComponent.hasPrefix(".") })
        try Data(contentsOf: file).prefix(length).write(to: file)

        // Como al volver a abrir la app.
        configure(server, directory: directory)
        #expect(width(try await request(signed("a"), side: 40).load()) == 80)
        #expect(server.requests.count == 2 && stored(in: directory) == [whole])
        ArtworkPipeline.purgeMemoryCache()
        #expect(width(try await request(signed("a"), side: 40).load()) == 80)
        #expect(server.requests.count == 2)
    }

    @Test("Dos tamaños pedidos a la vez comparten la descarga")
    func sharesTheDownloadBetweenSizes() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = FakeUploads(image: noise(600, 600))
        configure(server, directory: directory)
        let small = try request(signed("a"), side: 40), big = try request(signed("a"), side: 270)
        async let first = small.load()
        async let second = big.load()
        let widths = try await [width(first), width(second)]
        #expect(widths == [80, 540] && server.requests.count == 1)
    }

    @Test("Traerlas por adelantado las deja en disco, ya reducidas")
    func prefetchesTheReducedCopy() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = FakeUploads(image: noise(1600, 1600))
        configure(server, directory: directory)
        let prefetcher = ArtworkPrefetcher()
        prefetcher.start([try request(signed("a"), side: 160)])
        #expect(await eventually { stored(in: directory).count == 1 })
        _ = try await request(signed("b"), side: 160).load()
        #expect(server.requests.count == 1)
    }

    @Test("Una dirección caducada se renueva una vez")
    func renewsAnExpiredAddress() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = FakeUploads(image: noise(300, 300), expired: ["vieja"])
        let asked = Mutex(0)
        configure(server, directory: directory) { _ in
            asked.withLock { $0 += 1 }
            return signed("nueva")
        }
        #expect(width(try await request(signed("vieja"), side: 40).load()) == 80)
        #expect(asked.withLock { $0 } == 1 && server.requests.count == 2)
        // La misma vieja a otro tamaño que no está en disco: va directa a la nueva.
        #expect(width(try await request(signed("vieja"), side: 700).load()) == 300)
        #expect(asked.withLock { $0 } == 1 && server.requests.count == 3)
        #expect(server.requests.last?.query()?.contains("nueva") == true)
    }

    /// Contesta 403 a las firmas «vieja» y espera a `release()` para dar la dirección nueva.
    private func configureHeldRenewal(directory: URL, answer: String?) -> (server: FakeUploads, asked: () -> Int, release: () -> Void) {
        let server = FakeUploads(image: noise(300, 300), expired: ["vieja"])
        let shared = Shared((asked: 0, isReleased: false))
        configure(server, directory: directory) { _ in
            shared.state.withLock { $0.asked += 1 }
            while !shared.state.withLock({ $0.isReleased }) { try await Task.sleep(for: .milliseconds(5)) }
            return answer
        }
        return (server, { shared.state.withLock { $0.asked } }, { shared.state.withLock { $0.isReleased = true } })
    }

    @Test("Mientras se pregunta por las caducadas, las demás carátulas se siguen bajando")
    func renewingDoesNotHoldTheDownloads() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let renewal = configureHeldRenewal(directory: directory, answer: nil)
        defer { renewal.release() }
        // Tantas como descargas a la vez.
        let expired = try (0..<6).map { try request(signed("vieja", object: "o\($0)"), side: 40) }.map { pending in Task { try await pending.load() } }
        defer { expired.forEach { $0.cancel() } }
        #expect(await eventually { renewal.asked() == 6 })
        let visible = try request(signed("buena", object: "visible"), side: 40)
        let shown = Mutex(false)
        let load = Task {
            _ = try await visible.load()
            shown.withLock { $0 = true }
        }
        defer { load.cancel() }
        #expect(await eventually { shown.withLock { $0 } })
    }

    @Test("Dos tamaños de una caducada preguntan una vez")
    func sharesTheRenewalBetweenSizes() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let renewal = configureHeldRenewal(directory: directory, answer: signed("nueva"))
        let small = try request(signed("vieja"), side: 40), big = try request(signed("vieja"), side: 700)
        async let first = small.load()
        async let second = big.load()
        #expect(await eventually { renewal.asked() == 1 && renewal.server.requests.count == 2 })
        renewal.release()
        let widths = try await [width(first), width(second)]
        #expect(widths == [80, 300] && renewal.asked() == 1)
    }

    @Test("Si se cierra la sesión mientras se pregunta, la nueva no se baja")
    func forgettingDropsRenewalsInFlight() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let renewal = configureHeldRenewal(directory: directory, answer: signed("nueva"))
        let pending = try request(signed("vieja"), side: 40)
        let load = Task { try await pending.load() }
        #expect(await eventually { renewal.asked() == 1 })
        await ArtworkPipeline.removeAll()
        renewal.release()
        await #expect(throws: (any Error).self) { try await load.value }
        #expect(renewal.server.requests.count == 1 && stored(in: directory).isEmpty)
    }

    @Test("Con la sesión cerrada no se pregunta por una carátula de la cuenta anterior")
    func forgettingAsksNoMore() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (started, start) = AsyncStream<Void>.makeStream()
        let (finish, resume) = AsyncStream<Void>.makeStream()
        let asked = Mutex(0)
        var configuration = ArtworkPipeline.Configuration(directory: directory) { _ in
            asked.withLock { $0 += 1 }
            return signed("nueva")
        }
        configuration.download = { _ in
            start.yield()
            for await _ in finish { break }
            return (Data(), 403)
        }
        ArtworkPipeline.configure(configuration)
        let pending = try request(signed("vieja"), side: 40)
        let load = Task { try await pending.load() }
        for await _ in started { break }
        await ArtworkPipeline.removeAll()
        resume.yield()
        await #expect(throws: (any Error).self) { try await load.value }
        #expect(asked.withLock { $0 } == 0)
    }

    /// Lo que pasaba en Álbumes: cada ancho de ventana volvía a bajar las 780 carátulas.
    @Test("Con una copia en el disco no se baja nada, mida lo que mida el hueco")
    func aStoredCopyServesEverySize() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "PrestoUITests-\(UUID())")
        ArtworkPipeline.configure(.init(directory: directory))
        defer { ArtworkPipeline.configure(); try? FileManager.default.removeItem(at: directory) }
        let host = "\(UUID()).invalid".lowercased(), artwork = ArtworkSpec(urlTemplate: "https://\(host)/{w}x{h}.jpg", width: 3000, height: 3000)
        var downloads: [URL] = []
        ArtworkPipeline.onDownload = { if $0.host() == host { downloads.append($0) } }
        defer { ArtworkPipeline.onDownload = nil }
        func request(_ side: CGFloat) throws -> ArtworkRequest { try #require(ArtworkRequest(artwork, size: CGSize(width: side, height: side), scale: 2)) }
        let disk = try #require(ArtworkPipeline.pipeline.configuration.dataCache)
        let context = try #require(CGContext(data: nil, width: 640, height: 640, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        disk.storeData(try #require(NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [:])), for: try request(200).url.absoluteString)

        for side in [40, 120, 180, 200, 320] as [CGFloat] {
            let loaded = try await request(side).load()
            #expect(width(loaded) == Int(side * 2), "reducida al hueco")
            #expect(try request(side).cachedImage != nil, "la próxima vez sale de la memoria")
        }
        #expect(downloads.isEmpty)

        // Mayor que la guardada: se enseña esa y se pide la buena, que aquí no llega.
        var previews = 0
        _ = try? await request(500).load { _ in previews += 1 }
        let larger = try request(500).url
        #expect(previews == 1 && downloads == [larger])
    }

    /// La biblioteca entera en el disco: lo que se mira después no pide nada, mida lo que mida.
    @Test("Las carátulas de la biblioteca se bajan una vez, no se desalojan y no se vuelven a pedir")
    func keepsTheLibraryOnDisk() async throws {
        let root = temporary(), directory = root.appending(path: "Artwork"), library = root.appending(path: "LibraryArtwork")
        defer { ArtworkPipeline.configure(); try? FileManager.default.removeItem(at: root) }
        let server = FakeUploads(image: noise(640, 640, type: .jpeg))
        var configuration = ArtworkPipeline.Configuration(directory: directory, libraryDirectory: library)
        configuration.download = server.download
        ArtworkPipeline.configure(configuration)
        var downloads = 0
        ArtworkPipeline.onDownload = { if $0.host() == "biblioteca.invalid" { downloads += 1 } }
        defer { ArtworkPipeline.onDownload = nil }

        let albums = (0..<12).map { ArtworkSpec(urlTemplate: "https://biblioteca.invalid/\($0)/{w}x{h}bb.jpg", width: 3000, height: 3000) }
        let uploaded = ArtworkSpec(urlTemplate: signed("a")), again = ArtworkSpec(urlTemplate: signed("b"))
        func keep(_ artworks: [ArtworkSpec]) async {
            ArtworkPipeline.keeper?.keep({ artworks }, isBusy: { false }, delay: .zero)
            await ArtworkPipeline.keeper?.finished()
        }
        func files() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: library.path))?.count ?? 0 }
        await keep(albums + [uploaded])
        #expect(server.requests.count == 13 && files() == 13)
        await keep(albums + [again])
        #expect(server.requests.count == 13, "la misma con otra firma tampoco se repite")

        let disk = try #require(ArtworkPipeline.pipeline.configuration.dataCache as? ArtworkDisk)
        disk.recent.removeAll()
        for side in [40, 180, 200, 320] as [CGFloat] {
            for artwork in albums + [again] {
                let request = try #require(ArtworkRequest(artwork, size: CGSize(width: side, height: side), scale: 2))
                #expect(width(try await request.load()) == Int(side * 2))
            }
        }
        #expect(downloads == 0 && server.requests.count == 13)

        // Una ha cambiado de carátula: se baja la nueva y se va la vieja.
        await keep(Array(albums.dropFirst()) + [again, ArtworkSpec(urlTemplate: "https://biblioteca.invalid/nueva/{w}x{h}bb.jpg")])
        #expect(server.requests.count == 14 && files() == 13)
        await keep([])
        #expect(files() == 13, "vacía puede ser que no se haya podido leer")
        await ArtworkPipeline.removeAll()
        #expect(files() == 0)
    }

    @Test("Cargar una carátula, guardada, rota o sin bajar, no toca el disco desde el hilo principal")
    func neverReadsTheDiskOnTheMainThread() async throws {
        let root = temporary(), library = root.appending(path: "LibraryArtwork")
        defer { ArtworkPipeline.configure(); try? FileManager.default.removeItem(at: root) }
        let server = FakeUploads(image: noise(640, 640, type: .jpeg))
        var configuration = ArtworkPipeline.Configuration(directory: root.appending(path: "Artwork"), libraryDirectory: library)
        configuration.download = server.download
        ArtworkPipeline.configure(configuration)
        let sized = ArtworkSpec(urlTemplate: "https://biblioteca.invalid/1/{w}x{h}bb.jpg", width: 3000, height: 3000), uploaded = ArtworkSpec(urlTemplate: signed("a"))
        ArtworkPipeline.keeper?.keep({ [sized, uploaded] }, isBusy: { false }, delay: .zero)
        await ArtworkPipeline.keeper?.finished()
        func waits() -> [String] { MainThreadWait.recent.map(\.what).filter { $0.hasPrefix("carátula") } }
        MainThreadWait.reset()

        for artwork in [sized, uploaded] {
            let request = try #require(ArtworkRequest(artwork, size: CGSize(width: 180, height: 180), scale: 2))
            #expect(width(try await request.load()) == 360)
        }
        // Un archivo que no es una imagen: se borra y se pide otra vez, que aquí no llega.
        ArtworkPipeline.purgeMemoryCache()
        let request = try #require(ArtworkRequest(sized, size: CGSize(width: 180, height: 180), scale: 2))
        let disk = try #require(ArtworkPipeline.pipeline.configuration.dataCache as? ArtworkDisk)
        let key = try #require(ArtworkRequest(sized, size: CGSize(width: 640, height: 640), scale: 1)).url.absoluteString
        try disk.library.store(Data("rota".utf8), for: key, generation: disk.library.generation)
        _ = try? await request.load()
        #expect(!disk.library.contains(key))
        // Una que no está.
        _ = try await self.request(signed("otra", object: "otra"), side: 40).load()
        #expect(waits().isEmpty, "\(waits())")

        // Y el vigilante ve las que sí.
        _ = disk.containsData(for: key)
        #expect(waits().count == 1)
    }

    @Test("Si la nueva admite tamaño, se pide al del hueco")
    func fillsTheSizeOfARenewedTemplate() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = FakeUploads(image: noise(300, 300), expired: ["vieja"])
        let template = "https://is1-ssl.example.com/image/thumb/x/{w}x{h}bb.{f}"
        configure(server, directory: directory) { _ in template }
        // Las que admiten tamaño las baja Nuke: en su disco ya está justo la que toca, y no hace falta red.
        let disk = try #require(ArtworkPipeline.pipeline.configuration.dataCache as? DataCache)
        disk.storeData(noise(160, 160), for: "https://is1-ssl.example.com/image/thumb/x/160x160bb.jpg")
        let old = try request(signed("vieja"), side: 40)
        #expect(width(try await old.load()) == 80)
        #expect(server.requests.count == 1, "solo la caducada")
        // Es la misma que se pedirá cuando la pantalla reciba la dirección nueva.
        #expect(try request(template, side: 40).cachedImage === old.cachedImage && old.cachedImage != nil)
    }

    @Test("Si la nueva es otra imagen, se guarda como la nueva y no como la vieja")
    func storesARenewedImageAsItself() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = FakeUploads(image: noise(300, 300), expired: ["vieja"])
        configure(server, directory: directory) { _ in signed("nueva", object: "otra") }
        #expect(width(try await request(signed("vieja"), side: 40).load()) == 80)
        ArtworkPipeline.purgeMemoryCache()
        // La pantalla recibe la dirección nueva, ya con otra firma.
        #expect(width(try await request(signed("otra-firma", object: "otra"), side: 40).load()) == 80)
        #expect(server.requests.count == 2)
        // Quien siga enseñando la vieja con una firma que valga no ve la nueva.
        _ = try await request(signed("buena"), side: 40).load()
        #expect(server.requests.count == 3)
    }

    @Test("Si la nueva tampoco vale, o no la hay, no se insiste", arguments: [signed("tambien"), signed("vieja"), nil])
    func asksOnlyOnce(answer: String?) async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = FakeUploads(image: noise(300, 300), expired: ["vieja", "tambien"])
        let asked = Mutex(0)
        configure(server, directory: directory) { _ in
            asked.withLock { $0 += 1 }
            return answer
        }
        for _ in 0..<3 { await #expect(throws: (any Error).self) { try await request(signed("vieja"), side: 40).load() } }
        #expect(asked.withLock { $0 } == 1)
        #expect(stored(in: directory).isEmpty, "un error no se guarda como si fuera la imagen")
    }

    @Test("Si no se pudo preguntar, se pregunta la próxima vez")
    func asksAgainAfterAFailedQuestion() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = FakeUploads(image: noise(300, 300), expired: ["vieja"])
        let asked = Mutex(0)
        configure(server, directory: directory) { _ in
            if asked.withLock({ $0 += 1; return $0 }) == 1 { throw URLError(.notConnectedToInternet) }
            return signed("nueva")
        }
        await #expect(throws: (any Error).self) { try await request(signed("vieja"), side: 40).load() }
        #expect(width(try await request(signed("vieja"), side: 40).load()) == 80)
    }

    @Test("Cerrar la sesión borra la copia reducida, de memoria y de disco")
    func forgettingErasesTheReducedCopy() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = FakeUploads(image: noise(1600, 1600))
        configure(server, directory: directory)
        _ = try await request(signed("a"), side: 40).load()
        #expect(stored(in: directory).count == 1)
        await ArtworkPipeline.removeAll()
        #expect(stored(in: directory).isEmpty)
        #expect(try request(signed("a"), side: 40).cachedImage == nil)
        _ = try await request(signed("a"), side: 40).load()
        #expect(server.requests.count == 2)
    }

    @Test("Lo que se estaba bajando al cerrar la sesión no se guarda")
    func forgettingDropsDownloadsInFlight() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = noise(300, 300)
        let (started, start) = AsyncStream<Void>.makeStream()
        let (finish, resume) = AsyncStream<Void>.makeStream()
        var configuration = ArtworkPipeline.Configuration(directory: directory)
        configuration.download = { _ in
            start.yield()
            for await _ in finish { break }
            return (image, 200)
        }
        ArtworkPipeline.configure(configuration)
        let pending = try request(signed("a"), side: 40)
        let load = Task { try await pending.load() }
        for await _ in started { break }
        await ArtworkPipeline.removeAll()
        resume.yield()
        await #expect(throws: (any Error).self) { try await load.value }
        #expect(stored(in: directory).isEmpty && pending.cachedImage == nil)
    }

    /// Un servidor que no contesta hasta que se le deja: apunta lo empezado y lo cancelado.
    private func configureHeld(directory: URL) -> HeldUploads {
        let server = HeldUploads(image: noise(300, 300))
        var configuration = ArtworkPipeline.Configuration(directory: directory)
        configuration.download = server.download
        ArtworkPipeline.configure(configuration)
        return server
    }

    private func held(_ objects: Range<Int>) throws -> [ArtworkRequest] {
        try objects.map { try request(signed("a", object: "lenta\($0)"), side: 40) }
    }

    @Test("Si ya nadie la espera, la descarga se cancela")
    func cancelsTheDownloadNobodyWaitsFor() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = configureHeld(directory: directory)
        defer { server.release() }
        let requests = try held(0..<10)
        let loads = requests.map { pending in Task { try await pending.load() } }
        #expect(await eventually { server.started == 6 }, "seis a la vez como mucho")
        loads.forEach { $0.cancel() }
        #expect(await eventually { server.cancelled == server.started }, "\(server.cancelled) canceladas de \(server.started)")

        // Traerlas por adelantado y dejarlo, igual.
        let before = server.started
        let prefetcher = ArtworkPrefetcher()
        prefetcher.start(try held(20..<23))
        #expect(await eventually { server.started == before + 3 })
        prefetcher.stop()
        #expect(await eventually { server.cancelled == server.started }, "\(server.cancelled) canceladas de \(server.started)")
    }

    @Test("Un error pasajero con la dirección ya renovada no la da por perdida", arguments: [500, 503, 429])
    func keepsTheRenewedAddressAfterATransientError(status: Int) async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = noise(300, 300)
        let requests = Mutex<[String]>([])
        let asked = Mutex(0)
        var configuration = ArtworkPipeline.Configuration(directory: directory) { _ in
            asked.withLock { $0 += 1 }
            return signed("nueva")
        }
        configuration.download = { url in
            let count = requests.withLock { $0.append(url.absoluteString); return $0.count }
            if url.absoluteString == signed("vieja") { return (Data(), 403) }
            // La nueva falla la primera vez y luego va bien.
            return count == 2 ? (Data(), status) : (image, 200)
        }
        ArtworkPipeline.configure(configuration)
        await #expect(throws: (any Error).self) { try await request(signed("vieja"), side: 40).load() }
        #expect(width(try await request(signed("vieja"), side: 40).load()) == 80)
        #expect(asked.withLock { $0 } == 1)
        #expect(requests.withLock { $0 } == [signed("vieja"), signed("nueva"), signed("nueva")])
    }

    @Test("La copia que ya está en disco no espera detrás de las descargas")
    func storedCopyDoesNotQueue() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = configureHeld(directory: directory)
        defer { server.release() }
        let stored = try request(signed("a", object: "guardada"), side: 40)
        _ = try await stored.load()
        ArtworkPipeline.purgeMemoryCache()
        let loads = try held(0..<6).map { pending in Task { try await pending.load() } }
        defer { loads.forEach { $0.cancel() } }
        #expect(await eventually { server.started == 7 })
        let shown = Mutex(false)
        let load = Task {
            _ = try await stored.load()
            shown.withLock { $0 = true }
        }
        defer { load.cancel() }
        #expect(await eventually { shown.withLock { $0 } })
    }

    @Test("Pedirla otra vez tras cerrar la sesión no se une a la descarga de antes")
    func forgettingDoesNotShareTheOldDownload() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = configureHeld(directory: directory)
        let address = signed("a", object: "lenta")
        let first = try request(address, side: 40)
        let old = Task { try await first.load() }
        #expect(await eventually { server.started == 1 })
        await ArtworkPipeline.removeAll()
        let second = try request(address, side: 40)
        let new = Task { try await second.load() }
        #expect(await eventually { server.started == 2 })
        server.release()
        await #expect(throws: (any Error).self) { try await old.value }
        #expect(width(try await new.value) == 80)
    }

    @Test("Lo que esperaba turno al cerrar la sesión ni se baja ni se guarda")
    func forgettingDropsQueuedDownloads() async throws {
        let directory = temporary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = configureHeld(directory: directory)
        let busy = try held(0..<6).map { pending in Task { try await pending.load() } }
        #expect(await eventually { server.started == 6 })
        let waiting = try request(signed("a", object: "en-cola"), side: 40)
        let queued = Task(priority: .high) { try await waiting.load() }
        let queue = ArtworkPipeline.pipeline.configuration.dataLoadingQueue
        #expect(await eventually { queue.operationCount == 7 }, "seis bajándose y esta detrás")
        await ArtworkPipeline.removeAll()
        server.release()
        await #expect(throws: (any Error).self) { try await queued.value }
        for load in busy { _ = await load.result }
        #expect(server.started == 6 && stored(in: directory).isEmpty)
    }
}
