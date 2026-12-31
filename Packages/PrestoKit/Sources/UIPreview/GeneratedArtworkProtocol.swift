import Foundation
import ObjectiveC
import PrestoUI

/// Contesta a las peticiones de carátulas con dibujos de `GeneratedArtwork`.
///
/// Atiende todas las direcciones web, no solo las suyas: una imagen de fuera falla en vez de
/// descargarse. Así una captura hecha con carátulas generadas no puede llevar una ajena.
final class GeneratedArtworkProtocol: URLProtocol, @unchecked Sendable {
    /// Prepara las carátulas de la interfaz. Se llama en lugar de `ArtworkPipeline.configure()`.
    @MainActor
    static func configurePipeline() {
        guard GeneratedArtwork.isOn else {
            // Con su propia carpeta: la de la app de verdad es de quien use este Mac.
            return ArtworkPipeline.configure(.init(directory: .cachesDirectory.appending(components: "app.presto.UIPreview", "Artwork")))
        }
        interceptDefaultSessions()
        // Una carpeta nueva cada vez: con la de siempre saldría el dibujo de una versión anterior.
        let directory = FileManager.default.temporaryDirectory.appending(path: "presto-generated-artwork-\(UUID().uuidString)")
        ArtworkPipeline.configure(.init(directory: directory))
        atexit_b { try? FileManager.default.removeItem(at: directory) }
    }

    /// `URLProtocol.registerClass` no alcanza a las sesiones propias, como la de las carátulas: hay que
    /// estar en su configuración, y esa la crea PrestoUI. Se cambia lo que devuelve `.default`.
    private static func interceptDefaultSessions() {
        typealias Getter = @convention(c) (AnyObject, Selector) -> URLSessionConfiguration
        let selector = NSSelectorFromString("defaultSessionConfiguration")
        guard let method = class_getClassMethod(URLSessionConfiguration.self, selector) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        let replacement: @convention(block) (AnyObject) -> URLSessionConfiguration = { owner in
            let configuration = original(owner, selector)
            configuration.protocolClasses = [GeneratedArtworkProtocol.self] + (configuration.protocolClasses ?? [])
            return configuration
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }

    override class func canInit(with request: URLRequest) -> Bool { ["http", "https"].contains(request.url?.scheme?.lowercased()) }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let (subject, size) = GeneratedArtwork.request(url), let data = GeneratedArtwork.png(subject, size: size),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png", "Content-Length": "\(data.count)"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
