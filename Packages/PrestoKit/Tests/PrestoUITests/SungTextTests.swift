import AppKit
import Lyrics
import Metal
import QuartzCore
import SwiftUI
import Testing

@testable import PrestoUI

private let epoch = Date(timeIntervalSinceReferenceDate: 0)

/// El texto pintado de verdad, fuera de pantalla. Blanco sobre negro: lo cantado es lo que brilla.
@MainActor
@Suite("El relleno, pintado", .alone)
struct SungTextRenderingTests {
    private static let size: CGFloat = 40

    struct Picture {
        let width: Int, height: Int
        let pixels: [UInt8]

        func columns(above level: UInt8, rows: Range<Int>? = nil) -> [Int] {
            (0..<width).filter { x in (rows ?? 0..<height).contains { pixels[$0 * width + x] > level } }
        }
        /// Filas con texto, agrupadas en renglones.
        var lines: [Range<Int>] {
            var result: [Range<Int>] = []
            for y in 0..<height where (0..<width).contains(where: { pixels[y * width + $0] > 40 }) {
                if let last = result.last, y - last.upperBound < 6 { result[result.count - 1] = last.lowerBound..<y + 1 } else { result.append(y..<y + 1) }
            }
            return result
        }
    }

    /// Lo que pintaría el servidor de ventanas, con sus máscaras y filtros y sin poner nada en pantalla. `ImageRenderer` no
    /// pinta las vistas de AppKit, y lo cantado es una.
    private static func painted(_ view: some View) -> CGImage? {
        let host = NSHostingView(rootView: view.frame(minHeight: 200, alignment: .top).background(.black))
        host.wantsLayer = true
        let size = host.fittingSize, width = Int(size.width.rounded(.up)), height = Int(size.height.rounded(.up))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        // Dos vueltas: en la primera se crean las vistas de dentro.
        for _ in 0..<2 {
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: .now + 0.01)
        }
        guard let layer = host.layer, let device = MTLCreateSystemDefaultDevice() else { return nil }
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        description.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: description), let queue = device.makeCommandQueue() else { return nil }
        // Fuera de la ventana: una capa solo puede estar en un sitio.
        window.contentView = nil
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: width, height: height)
        root.addSublayer(layer)
        layer.frame = root.bounds
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
        renderer.layer = root
        renderer.bounds = root.bounds
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        // La orden vacía acaba cuando ha acabado lo de antes.
        let end = queue.makeCommandBuffer()
        end?.commit()
        end?.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        // La textura sale del revés: el origen de las capas está abajo.
        for row in 0..<height {
            bytes.withUnsafeMutableBytes {
                texture.getBytes($0.baseAddress! + (height - 1 - row) * width * 4, bytesPerRow: width * 4, from: MTLRegionMake2D(0, row, width, 1), mipmapLevel: 0)
            }
        }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        return bytes.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)?.makeImage()
        }
    }

    private func picture(_ pieces: [(String, Range<Int>)], at position: Int, width: CGFloat? = nil, name: String, alignment: TextAlignment = .leading, _ change: @escaping (inout EnvironmentValues) -> Void = { _ in }) throws -> Picture {
        let lyrics = try timedLyrics(pieces)
        let follower = LyricsFollower(lyrics: lyrics, clock: PlaybackClock(position: Double(position) / 1000, date: epoch, duration: 200, isRunning: false), now: { epoch })
        let view = SungText(part: try #require(lyrics.lines.first).main, follower: follower, line: 0, isBackground: false, size: Self.size)
            .font(.system(size: Self.size, weight: .bold))
            .multilineTextAlignment(alignment)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: alignment == .trailing ? .trailing : .leading)
            .padding(10)
            .background(.black)
            .environment(\.colorScheme, .dark)
            .transformEnvironment(\.self, transform: change)
        let image = try #require(Self.painted(view))
        if let folder = ProcessInfo.processInfo.environment["PRESTO_LYRICS_SHOTS"] {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "\(name)-\(position).png"))
        }
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        pixels.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return Picture(width: image.width, height: image.height, pixels: pixels)
    }

    @Test("El borde encendido avanza de izquierda a derecha por dentro de una palabra")
    func sweeps() throws {
        let word = [("mmmmmmmm ", 0..<1000)]
        var edges: [Int] = []
        for position in stride(from: 0, through: 1000, by: 125) {
            edges.append(try picture(word, at: position, name: "palabra").columns(above: 150).last ?? 0)
        }
        #expect(edges.first == 0)
        #expect(zip(edges, edges.dropFirst()).allSatisfy { $0 < $1 }, "\(edges)")
        let all = try picture(word, at: 1000, name: "palabra")
        #expect(try abs(#require(edges.last) - #require(all.columns(above: 60).last)) <= 1, "por encima de 60 ya es letra y no brillo")
    }

    @Test("Con palabras de distinto ancho, cada una se enciende en su sitio")
    func unevenWords() throws {
        let line = [("mmmmm ", 0..<500), ("mm ", 500..<1000), ("mmm ", 1000..<1500)]
        let done = try picture(line, at: 1500, name: "desiguales") { $0._accessibilityReduceTransparency = true }
        // Encendida entera: lo que hay por encima de lo apagado es todo lo que hay.
        #expect(done.columns(above: 180).count > done.columns(above: 60).count * 9 / 10)
        let half = try picture(line, at: 1000, name: "desiguales") { $0._accessibilityReduceTransparency = true }
        let lit = half.columns(above: 180), ink = half.columns(above: 60)
        try #require(!ink.isEmpty)
        #expect(abs(Double(lit.count) / Double(ink.count) - 0.7) < 0.06, "siete letras de diez")
        #expect(try #require(lit.last) < ink[ink.count * 3 / 4])
    }

    @Test("En árabe y hebreo avanza de derecha a izquierda")
    func rightToLeft() throws {
        let line = [("מילה ", 0..<500), ("אחת ", 500..<1000)]
        let half = try picture(line, at: 500, name: "hebreo")
        let ink = half.columns(above: 40), lit = half.columns(above: 150)
        let start = try #require(ink.last)
        #expect(try abs(#require(lit.last) - start) <= 1, "lo primero que se lee ya está")
        #expect(try #require(lit.first) > ink[ink.count / 4], "lo último, no")
        let quarter = try picture(line, at: 250, name: "hebreo").columns(above: 150)
        #expect(try #require(quarter.first) > #require(lit.first))
        #expect(try abs(#require(quarter.last) - start) <= 1)
    }

    @Test("Con varios renglones acaba el de arriba antes de empezar el de abajo")
    func wraps() throws {
        let line = (0..<6).map { ("mmmm ", $0 * 200..<$0 * 200 + 200) }
        let first = try picture(line, at: 300, width: 330, name: "renglones")
        let rows = first.lines
        try #require(rows.count == 3, "\(rows)")
        #expect(!first.columns(above: 150, rows: rows[0]).isEmpty && first.columns(above: 150, rows: rows[1]).isEmpty)
        let second = try picture(line, at: 700, width: 330, name: "renglones")
        #expect(try abs(#require(second.columns(above: 150, rows: rows[0]).last) - #require(second.columns(above: 40, rows: rows[0]).last)) <= 1)
        #expect(!second.columns(above: 150, rows: rows[1]).isEmpty && second.columns(above: 150, rows: rows[2]).isEmpty)
    }

    @Test("El texto ocupa lo mismo apagado, a medias y encendido")
    func layoutIsStable() throws {
        let line = [("can", 0..<200), ("tar ", 200..<1000), ("sol ", 1000..<1500)]
        // Sin brillo, que se sale del texto y taparía lo que se mide.
        let pictures = try [0, 600, 1500].map { try picture(line, at: $0, name: "tamaño") { $0._accessibilityReduceTransparency = true } }
        #expect(Set(pictures.map(\.width)).count == 1 && Set(pictures.map(\.height)).count == 1)
        let left = try pictures.map { try #require($0.columns(above: 30).first) }, right = try pictures.map { try #require($0.columns(above: 30).last) }
        // El suavizado de los bordes se nota un píxel más en lo encendido.
        #expect(left.max()! - left.min()! <= 1 && right.max()! - right.min()! <= 1, "\(left) \(right)")
    }

    @Test("El brillo no mueve el texto, tampoco alineado a la derecha")
    func glowKeepsPlace() throws {
        let line = (0..<5).map { ("mmmm ", $0 * 200..<$0 * 200 + 200) }
        for alignment in [TextAlignment.leading, .trailing] {
            // Sin empezar no brilla nada.
            let edges = try [false, true].map { reducesTransparency in
                let picture = try picture(line, at: 0, width: 330, name: "sitio-\(alignment)-\(reducesTransparency)", alignment: alignment) {
                    $0._accessibilityReduceTransparency = reducesTransparency
                }
                return [try #require(picture.columns(above: 40).first), try #require(picture.columns(above: 40).last)]
            }
            #expect(zip(edges[0], edges[1]).allSatisfy { abs($0 - $1) <= 1 }, "\(edges)")
        }
    }

    @Test("Lo cantado brilla por fuera de las letras; con «Aumentar contraste» o «Reducir transparencia», no")
    func glows() throws {
        let line = [("mmmm ", 0..<500), ("mmmm ", 500..<1000)]
        // Puntos apagados pero no negros alrededor del texto: el halo.
        func halo(_ position: Int, _ change: @escaping (inout EnvironmentValues) -> Void) throws -> Int {
            try picture(line, at: position, name: "brillo", change).pixels.count { (6..<60).contains($0) }
        }
        let plain = try halo(500) { $0._accessibilityReduceTransparency = true }
        #expect(try halo(500) { _ in } > plain * 2)
        #expect(try halo(500) { $0._colorSchemeContrast = .increased } < plain * 2)
    }

    @Test("El texto que se anima cabe en el hueco del que manda sin partirse por otro sitio")
    func sameWrapping() {
        let text = "una línea de relleno bastante más larga que las otras para que ocupe varios renglones"
        func size(_ width: CGFloat) -> CGSize {
            NSHostingController(rootView: Text(verbatim: text).font(.system(size: Self.size, weight: .bold)).fixedSize(horizontal: false, vertical: true)).sizeThatFits(in: CGSize(width: width, height: 10_000))
        }
        for width in stride(from: 200, through: 900, by: 23) {
            let outer = size(CGFloat(width))
            #expect(size(outer.width) == outer)
        }
    }

    @Test("Con «Reducir movimiento» se enciende la palabra entera de golpe")
    func reducedMotion() throws {
        let line = [("mm", 0..<500), ("mm ", 500..<1000), ("mm ", 1000..<1500)]
        func columns(_ position: Int) throws -> [Int] { try picture(line, at: position, name: "sin-movimiento") { $0._accessibilityReduceMotion = true }.columns(above: 150) }
        let early = try columns(10)
        let edge = try #require(early.last, "nada encendido en el primer instante")
        #expect(try columns(490) == early && columns(990) == early, "ni avanza ni se parte por sílabas")
        #expect(try #require(columns(1010).last) > edge)
    }

    @Test("Con «Aumentar contraste» o «Diferenciar sin color», lo cantado va además subrayado")
    func underline() throws {
        let line = [("mm ", 0..<500), ("mm ", 500..<1000)]
        func hasUnderline(_ reducesMotion: Bool, _ change: @escaping (inout EnvironmentValues) -> Void) throws -> [Bool] {
            let picture = try picture(line, at: 499, name: "subrayado\(reducesMotion)") { $0._accessibilityReduceMotion = reducesMotion; change(&$0) }
            // Una «m» no baja de la línea base: ahí solo puede haber un subrayado.
            let ink = picture.columns(above: 40), end = try #require(ink.last), text = 10..<picture.height
            let base = try #require(text.last { y in !picture.columns(above: 200, rows: y..<y + 1).isEmpty })
            let row = base - 1..<base
            return [picture.columns(above: 200, rows: row).count > ink.count / 4, picture.columns(above: 40, rows: row).last.map { $0 > end * 3 / 4 } ?? false]
        }
        for reducesMotion in [false, true] {
            #expect(try hasUnderline(reducesMotion) { $0._accessibilityDifferentiateWithoutColor = true } == [true, false])
            #expect(try hasUnderline(reducesMotion) { $0._colorSchemeContrast = .increased } == [true, false])
        }
    }
}
