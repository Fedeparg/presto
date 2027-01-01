import AppKit
import ObjectiveC
import PrestoUI

/// Lo que se mide en `FluiditySelfTest`: una biblioteca del tamaño de una de verdad, con una carátula distinta en
/// cada álbum. Con las 39 de `PreviewData` casi todas salían de la memoria y no se veía lo que cuesta decodificarlas.
///
/// Las carátulas son JPEG dibujados en este Mac, con el peso de los de Apple, y se conservan de una pasada a otra
/// como en la app: nada sale a la red.
enum FluidityData {
    static let isOn = ["fluidez", "panel-paint", "memoria"].contains(ProcessInfo.processInfo.environment["PRESTO_SELFTEST_ONLY"])
    /// `PRESTO_FLUID_COVERS=0`: solo el color de fondo, para saber cuánto pesan.
    static let hasCovers = ProcessInfo.processInfo.environment["PRESTO_FLUID_COVERS"] != "0"
    /// `PRESTO_FLUID_SONGS`: cuántas tiene la página Canciones.
    static let songCount = ProcessInfo.processInfo.environment["PRESTO_FLUID_SONGS"].flatMap(Int.init) ?? 6_000
    static let albumCount = 800, playlistCount = 1_000, trackCount = 15
    static let host = "fluidez.presto.invalid"
    static let playlist = Route.playlist(id: "fluidez", library: false)

    static func cover(_ number: Int) -> ArtworkSpec {
        ArtworkSpec(urlTemplate: hasCovers ? "https://\(host)/\(number)/{w}x{h}bb.{f}" : "", width: 3000, height: 3000, backgroundHex: GeneratedArtwork.palette(of: .cover(number)).background)
    }

    static func album(_ number: Int, library: Bool = true) -> MediaCard {
        var card = PreviewData.album(number, library: library)
        card.artwork = cover(number)
        return card
    }

    static func track(_ index: Int, number: Int? = nil, hasArtwork: Bool = true) -> TrackRow {
        var row = PreviewData.track(index, number: number, hasArtwork: false)
        row.artwork = hasArtwork ? cover(index / 8) : nil
        return row
    }

    /// `nil`: lo de siempre.
    static func content(for route: Route) -> PageContent? {
        switch route {
        case .home: home
        case .libraryAlbums: .grid(title: PreviewText.albums, (0..<albumCount).map { album($0) })
        case .librarySongs: .tracks(title: PreviewText.songs, (0..<songCount).map { track($0) })
        case playlist:
            .detail(DetailHeader(title: "Mil canciones", subtitle: "Apple Music", artwork: cover(3), footnote: "1000 canciones"), tracks: (0..<playlistCount).map { track($0 * 5) }, more: [])
        case .album(let id, _):
            Int(id).map { number in
                .detail(
                    DetailHeader(title: PreviewData.title(number), subtitle: PreviewData.artist(number), artists: [ArtistLink(name: PreviewData.artist(number), route: .artist(id: "\(number)", library: false))], caption: "Pop · 2019", artwork: cover(number), footnote: "\(trackCount) canciones, 53 minutos"),
                    tracks: (0..<trackCount).map { place in
                        var row = PreviewData.track(number * trackCount + place, number: place + 1, artist: PreviewData.artist(number), artists: [number], album: id, hasArtwork: false)
                        row.artwork = nil
                        return row
                    },
                    more: [shelf(200 + number % 7, title: "Más de \(PreviewData.artist(number))"), shelf(210 + number % 7, title: "También te puede gustar")]
                )
            }
        default: nil
        }
    }

    private static func shelf(_ index: Int, title: String) -> Shelf {
        Shelf(id: "shelf-\(index)", title: title, items: (0..<20).map { album((index * 21 + $0) % albumCount, library: false) }, seeAll: .shelf(id: "\(index)", title: title))
    }

    /// Como el de una cuenta con uso: las ocho tarjetas grandes se mueven, y debajo hay catorce filas.
    private static var home: PageContent {
        guard case .shelves(let title, var shelves) = PreviewData.home else { return PreviewData.home }
        for index in shelves[0].items.indices { shelves[0].items[index].artwork = cover(700 + index) }
        for index in shelves.indices.dropFirst() {
            let old = shelves[index]
            shelves[index] = shelf(index, title: old.title)
        }
        return .shelves(title: title, shelves)
    }
}

/// Contesta a las carátulas de `FluidityData` con un JPEG del Mac, y no deja salir nada más a la red.
final class FluidityArtworkProtocol: URLProtocol, @unchecked Sendable {
    @MainActor
    static func configurePipeline() {
        typealias Getter = @convention(c) (AnyObject, Selector) -> URLSessionConfiguration
        let selector = NSSelectorFromString("defaultSessionConfiguration")
        guard let method = class_getClassMethod(URLSessionConfiguration.self, selector) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        let replacement: @convention(block) (AnyObject) -> URLSessionConfiguration = { owner in
            let configuration = original(owner, selector)
            configuration.protocolClasses = [FluidityArtworkProtocol.self] + (configuration.protocolClasses ?? [])
            return configuration
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
        ArtworkPipeline.configure(.init(directory: .cachesDirectory.appending(components: "app.presto.UIPreview", "Fluidez")))
    }

    override class func canInit(with request: URLRequest) -> Bool { ["http", "https"].contains(request.url?.scheme?.lowercased()) }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let data = Self.jpeg(for: url),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/jpeg", "Content-Length": "\(data.count)"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func jpeg(for url: URL) -> Data? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard url.host() == FluidityData.host, parts.count == 2, let number = Int(parts[0]), let side = Int(parts[1].prefix { $0.isNumber }) else { return nil }
        let size = CGSize(width: side, height: side)
        guard let png = GeneratedArtwork.png(.cover(number), size: size), let image = NSBitmapImageRep(data: png)?.cgImage,
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(origin: .zero, size: size))
        // Un dibujo liso se comprime a la quinta parte que una foto y se decodifica antes: con algo de grano pesa lo
        // mismo que una carátula de verdad (unos 44 KB a 384 píxeles).
        if let pixels = context.data?.assumingMemoryBound(to: UInt8.self) {
            var noise = UInt64(number) &* 0x9E37_79B9_7F4A_7C15 | 1
            for pixel in 0..<(side * side) {
                noise ^= noise << 13; noise ^= noise >> 7; noise ^= noise << 17
                let grain = Int(noise & 15) - 8
                for channel in 0..<3 { pixels[pixel * 4 + channel] = UInt8(clamping: Int(pixels[pixel * 4 + channel]) + grain) }
            }
        }
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) }
    }
}
