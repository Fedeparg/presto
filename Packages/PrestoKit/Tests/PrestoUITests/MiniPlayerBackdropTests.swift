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

    @Test("Todo el texto pasa de 4,5:1 y todos los símbolos de 3:1, sea cual sea la carátula", arguments: [ColorSchemeContrast.standard, .increased])
    func legible(_ setting: ColorSchemeContrast) throws {
        let ink = MiniPlayerInk(setting)
        for (name, cover) in try covers() {
            let veil = try #require(ArtworkVeil(cover, brightest: ArtworkVeil.brightest(setting)))
            for color in try pixels(veil.deep) + [veil.average] {
                #expect(contrast(ink.artist, over: color) >= 4.5 && contrast(ink.times, over: color) >= 4.5, "\(name): \(color)")
                #expect(contrast(ink.quietSymbol, over: color) >= 3 && contrast(ink.played, over: color) >= 3, "\(name): \(color)")
            }
        }
    }

    @Test("Los símbolos blancos se leen dentro de su círculo")
    func circle() {
        for setting in [ColorSchemeContrast.standard, .increased] {
            let ink = MiniPlayerInk(setting), limit = ArtworkVeil.brightest(setting)
            let behind = BackdropColor(red: 1, green: 1, blue: 1).limited(to: limit)
            func mix(_ channel: Double) -> Double { ink.circle + channel * (1 - ink.circle) }
            #expect(BackdropColor.contrast(1, BackdropColor(red: mix(behind.red), green: mix(behind.green), blue: mix(behind.blue)).luminance) >= 4.5)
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
