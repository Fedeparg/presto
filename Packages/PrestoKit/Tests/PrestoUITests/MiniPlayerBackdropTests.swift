import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

@Suite("Lo que hay detrás de los controles del minirreproductor")
struct MiniPlayerBackdropTests {
    /// Una carátula dibujada: `color` da el de cada punto, de 0 a 1 en cada eje.
    private func cover(_ color: (Double, Double) -> (Double, Double, Double)) throws -> CGImage {
        let side = 64
        let context = try #require(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        for y in 0..<side {
            for x in 0..<side {
                let (red, green, blue) = color(Double(x) / Double(side - 1), Double(y) / Double(side - 1))
                context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
                context.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return try #require(context.makeImage())
    }

    private func covers() throws -> [String: CGImage] {
        try [
            "blanca": cover { _, _ in (1, 1, 1) }, "negra": cover { _, _ in (0, 0, 0) }, "amarilla": cover { _, _ in (1, 0.95, 0) },
            "a rayas": cover { x, _ in Int(x * 8) % 2 == 0 ? (1, 1, 1) : (0, 0, 0) }, "roja y azul": cover { x, _ in x < 0.5 ? (1, 0, 0) : (0, 0, 1) },
        ]
    }

    private func pixels(_ image: CGImage) throws -> [BackdropColor] {
        let bitmap = NSBitmapImageRep(cgImage: image)
        return stride(from: 0, to: image.height, by: 5).flatMap { y in
            stride(from: 0, to: image.width, by: 5).compactMap { x in
                bitmap.colorAt(x: x, y: y).map { BackdropColor(red: $0.redComponent, green: $0.greenComponent, blue: $0.blueComponent) }
            }
        }
    }

    /// Blanco con esa opacidad sobre un fondo.
    private func contrast(_ opacity: Double, over color: BackdropColor) -> Double {
        func mix(_ channel: Double) -> Double { opacity + channel * (1 - opacity) }
        return BackdropColor.contrast(BackdropColor(red: mix(color.red), green: mix(color.green), blue: mix(color.blue)).luminance, color.luminance)
    }

    @Test("Con «Aumentar contraste», todo el texto pasa de 4,5:1 y todos los símbolos de 3:1, sea cual sea la carátula")
    func legibleWithMoreContrast() throws {
        let ink = MiniPlayerInk(.increased)
        for (name, cover) in try covers() {
            let veil = try #require(ArtworkVeil(cover, brightest: ArtworkVeil.brightest(.increased)))
            for color in try pixels(veil.deep) + [veil.average] {
                #expect(contrast(ink.artist, over: color) >= 4.5 && contrast(ink.times, over: color) >= 4.5, "\(name): \(color)")
                #expect(contrast(ink.quietSymbol, over: color) >= 3 && contrast(ink.playedOverLine, over: color) >= 3, "\(name): \(color)")
            }
        }
    }

    @Test("Sin él se ve más de la carátula: el título y el artista pasan de 4,5:1, y lo demás de 3:1, cada cosa en su sitio")
    func legible() throws {
        let ink = MiniPlayerInk(.standard)
        for (name, cover) in try covers() {
            let veil = try #require(ArtworkVeil(cover, brightest: ArtworkVeil.brightest(.standard)))
            for color in try pixels(veil.deep) {
                // `depth`: a qué altura de los controles está, de arriba abajo.
                func check(_ what: String, _ opacity: Double, depth: Double, atLeast minimum: Double) {
                    let behind = color.faded(to: 1 - MiniPlayerBackdrop.darkening * depth)
                    #expect(contrast(opacity, over: behind) >= minimum, "\(name), \(what): \(contrast(opacity, over: behind)) sobre \(behind)")
                }
                check("título", 1, depth: 0.08, atLeast: 4.5)
                check("artista", ink.artist, depth: 0.2, atLeast: 4.5)
                check("línea", ink.playedOverLine, depth: 0.43, atLeast: 3)
                check("tiempos", ink.times, depth: 0.55, atLeast: 3)
                check("aleatorio", ink.quietSymbol, depth: 0.78, atLeast: 3)
            }
        }
    }

    @Test("Las manchas claras de la carátula se notan detrás de los controles, y con «Aumentar contraste» casi nada")
    func lightSpotsShow() throws {
        func difference(_ setting: ColorSchemeContrast) throws -> Double {
            let veil = try #require(ArtworkVeil(try cover { x, _ in x < 0.5 ? (0.75, 0.75, 0.8) : (0, 0, 0) }, brightest: ArtworkVeil.brightest(setting)))
            let row = try pixels(veil.deep).prefix(32)
            return row.first!.red - row.last!.red
        }
        #expect(try difference(.standard) > 0.35 && difference(.increased) < 0.16)
    }

    @Test("Los símbolos blancos se leen dentro de su círculo")
    func circle() {
        for setting in [ColorSchemeContrast.standard, .increased] {
            let ink = MiniPlayerInk(setting), limit = ArtworkVeil.brightest(setting)
            let behind = BackdropColor(red: 1, green: 1, blue: 1).limited(to: limit)
            func mix(_ channel: Double) -> Double { ink.circle + channel * (1 - ink.circle) }
            #expect(BackdropColor.contrast(1, BackdropColor(red: mix(behind.red), green: mix(behind.green), blue: mix(behind.blue)).luminance) >= (setting == .increased ? 4.5 : 3))
        }
    }

    @Test("Está desenfocada de verdad, y sigue teniendo los colores de la carátula en su sitio")
    func blurred() throws {
        let stripes = try #require(ArtworkVeil(try cover { x, _ in Int(x * 32) % 2 == 0 ? (1, 1, 1) : (0, 0, 0) }, brightest: 1))
        // Sin los bordes, donde solo cuenta la última raya.
        let tones = try pixels(stripes.deep).enumerated().filter { (4..<28).contains($0.offset % 32) }.map(\.element.luminance)
        #expect(tones.max()! - tones.min()! < 0.08, "rayas finas: ya no se distinguen")
        let halves = try #require(ArtworkVeil(try cover { x, _ in x < 0.5 ? (1, 0, 0) : (0, 0, 1) }, brightest: 0.05))
        let row = try pixels(halves.deep).prefix(32)
        #expect(row.first!.red > 0.1 && row.first!.blue < 0.05 && row.last!.blue > 0.1 && row.last!.red < 0.05)
    }

    @Test("Oscurecer conserva el orden de las luces y casi no toca lo oscuro")
    func softened() {
        let grays = stride(from: 0.0, through: 1, by: 0.05).map { BackdropColor(red: $0, green: $0, blue: $0).softened(to: 0.055).luminance }
        #expect(grays == grays.sorted() && Set(grays).count == grays.count && grays.last! < 0.055)
        let dark = BackdropColor(red: 0.08, green: 0.05, blue: 0.1)
        #expect(abs(dark.softened(to: 0.055).luminance - dark.luminance) < 0.0005)
    }

    @Test("Una carátula que no es cuadrada se recorta por el centro, como la pinta la ventana")
    func cropped() throws {
        let wide = try #require(CGContext(
            data: nil, width: 300, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        wide.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        wide.fill(CGRect(x: 0, y: 0, width: 300, height: 100))
        wide.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        wide.fill(CGRect(x: 100, y: 0, width: 100, height: 100))
        let image = try #require(wide.makeImage()), veil = try #require(ArtworkVeil(image, brightest: 1))
        #expect(try pixels(veil.soft).allSatisfy { $0.green > 0.9 && $0.red < 0.1 }, "de los lados no se ve nada")
    }
}

@MainActor
@Suite("La carátula del minirreproductor y su fondo")
struct MiniPlayerCoverTests {
    /// Nada contesta ahí: lo que se vea es lo que pone la ventana.
    static func spec(_ name: String, _ hex: String) -> ArtworkSpec { ArtworkSpec(urlTemplate: "https://127.0.0.1:9/\(name)/{w}x{h}.jpg", backgroundHex: hex) }

    static func plain(_ color: NSColor) -> NSImage {
        NSImage(size: CGSize(width: 32, height: 32), flipped: false) { rect in
            color.setFill()
            rect.fill()
            return true
        }
    }

    /// Las imágenes llegan cuando se le dice.
    @MainActor final class Images {
        private var waiting: [CheckedContinuation<NSImage, any Error>] = []
        var count: Int { waiting.count }
        func load(_ request: ArtworkRequest) async throws -> NSImage { try await withCheckedThrowingContinuation { waiting.append($0) } }
        func answer(_ color: NSColor?) {
            let next = waiting.removeFirst()
            if let color { next.resume(returning: MiniPlayerCoverTests.plain(color)) } else { next.resume(throwing: CancellationError()) }
        }
    }

    private func show(_ artwork: ArtworkSpec?, in cover: MiniPlayerCover) -> Task<Void, Never> {
        Task { await cover.show(artwork, request: ArtworkRequest(artwork, size: CGSize(width: 320, height: 320), scale: 2), brightest: 0.18) }
    }

    @Test("Cambian a la vez, y si la nueva no llega no se queda la de la canción anterior")
    func together() async throws {
        let images = Images(), cover = MiniPlayerCover(load: images.load), red = Self.spec("a", "ff0000"), blue = Self.spec("b", "0000ff"), lost = Self.spec("c", "00ff00")
        let first = show(red, in: cover)
        #expect(await eventually { images.count == 1 } && cover.shown == nil)
        images.answer(.red)
        await first.value
        #expect(cover.shown?.artwork == red && (cover.shown?.veil?.average.red ?? 0) > 0.2)

        let second = show(blue, in: cover)
        #expect(await eventually { images.count == 1 })
        #expect(cover.shown?.artwork == red && cover.shown?.veil?.average.blue == 0, "mientras llega, todo es de la anterior")
        images.answer(.blue)
        await second.value
        #expect(cover.shown?.artwork == blue && cover.shown?.veil?.average.red == 0)

        let third = show(lost, in: cover)
        #expect(await eventually { images.count == 1 })
        images.answer(nil)
        await third.value
        #expect(cover.shown?.artwork == ArtworkSpec(urlTemplate: "", backgroundHex: "00ff00") && cover.shown?.veil == nil)

        // Al pasar canciones deprisa, la que ya no suena no llega a salir.
        let skipped = show(red, in: cover)
        #expect(await eventually { images.count == 1 })
        skipped.cancel()
        images.answer(.red)
        await skipped.value
        #expect(cover.shown?.artwork?.backgroundHex == "00ff00")

        // La que no ha llegado también es la de su canción.
        cover.forget(unless: lost)
        #expect(cover.shown != nil)
        cover.forget(unless: red)
        #expect(cover.shown == nil)
    }
}

extension Mounted {
    /// El color de un punto, contado desde arriba a la izquierda.
    func color(x: CGFloat, y: CGFloat) throws -> HexColor {
        guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.featureUnsupported) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return try Self.color(of: bitmap, over: backdrop, x: x, y: y, scale: CGFloat(bitmap.pixelsWide) / view.bounds.width)
    }

    /// Las filas, de arriba abajo, donde hay algo de otro color que el de la esquina de abajo.
    func inkedRows(in region: CGRect) throws -> Set<Int> {
        guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.featureUnsupported) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let background = backdrop
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let plain = try Self.color(of: bitmap, over: background, x: 1, y: view.bounds.height - 2, scale: scale).red
        return try Set((Int(region.minY)..<Int(region.maxY)).filter { y in
            try (Int(region.minX)..<Int(region.maxX)).contains { x in try abs(Self.color(of: bitmap, over: background, x: CGFloat(x), y: CGFloat(y), scale: scale).red - plain) > 0.3 }
        })
    }

    /// Lo claro que es cada punto de ahí, de 0 a 1.
    func lights(in region: CGRect) throws -> [Double] {
        guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.featureUnsupported) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let background = backdrop
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        var found: [Double] = []
        for y in stride(from: region.minY, to: region.maxY, by: 0.5) {
            for x in stride(from: region.minX, to: region.maxX, by: 0.5) { try found.append(Self.color(of: bitmap, over: background, x: x, y: y, scale: scale).green) }
        }
        return found
    }

    /// Lo más opaco que se pinta ahí, de 0 a 1.
    func ink(in region: CGRect) throws -> Double {
        guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.featureUnsupported) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        var most = 0.0
        for y in stride(from: region.minY, to: region.maxY, by: 0.5) {
            for x in stride(from: region.minX, to: region.maxX, by: 0.5) { most = max(most, bitmap.colorAt(x: Int(x * scale), y: Int(y * scale))?.alphaComponent ?? 0) }
        }
        return most
    }

    private static func color(of bitmap: NSBitmapImageRep, over background: NSColor, x: CGFloat, y: CGFloat, scale: CGFloat) throws -> HexColor {
        guard let color = bitmap.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB) else { throw CocoaError(.featureUnsupported) }
        return HexColor(color, over: background)
    }
}
