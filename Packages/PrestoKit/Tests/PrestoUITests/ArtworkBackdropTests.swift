import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
@Suite("El color de la carátula detrás de la letra")
struct ArtworkBackdropTests {
    private let covers = [
        BackdropColor(red: 1, green: 1, blue: 1), BackdropColor(red: 0, green: 0, blue: 0), BackdropColor(red: 1, green: 0.9, blue: 0),
        BackdropColor(red: 0.9, green: 0.1, blue: 0.2), BackdropColor(red: 0, green: 0.8, blue: 0.9),
    ]

    /// Lo que se ve al poner blanco o negro con esa opacidad sobre un fondo.
    private func text(_ value: Double, opacity: Double, over color: BackdropColor) -> BackdropColor {
        func mix(_ channel: Double) -> Double { value * opacity + channel * (1 - opacity) }
        return BackdropColor(red: mix(color.red), green: mix(color.green), blue: mix(color.blue))
    }

    @Test("A pantalla completa la letra se lee sobre cualquier carátula, y más con «Aumentar contraste»")
    func fullScreen() {
        let normal = BackdropLook(contrast: .standard, reduceTransparency: false)
        for cover in covers {
            let background = normal.color(cover)
            #expect(BackdropColor.contrast(1, background.luminance) > 10)
            let dimmed = text(1, opacity: LyricsStyle.dimmed(.standard, colorScheme: .dark), over: background)
            #expect(BackdropColor.contrast(dimmed.luminance, background.luminance) > 2.1, "con la blanca se quedaba en 1,8")
            for (contrast, reduceTransparency) in [(ColorSchemeContrast.increased, false), (.standard, true), (.increased, true)] {
                let plain = BackdropLook(contrast: contrast, reduceTransparency: reduceTransparency).color(cover)
                let dimmed = text(1, opacity: LyricsStyle.dimmed(contrast, reduceTransparency: reduceTransparency, colorScheme: .dark), over: plain)
                #expect(BackdropColor.contrast(dimmed.luminance, plain.luminance) > (contrast == .increased ? 7 : 4.5), "\(cover), \(contrast), \(reduceTransparency)")
            }
        }
    }

    @Test("Limitar la luz conserva el tono y no toca lo que ya es oscuro")
    func limited() {
        let dark = BackdropColor(red: 0.1, green: 0.05, blue: 0.2)
        #expect(dark.limited(to: 0.06) == dark)
        let red = BackdropColor(red: 0.9, green: 0.3, blue: 0.1).limited(to: 0.06)
        #expect(abs(red.luminance - 0.06) < 0.0001 && red.red > red.green && red.green > red.blue && red.blue > 0)
    }

    @Test("En el panel claro lo atenuado se lee como en Música con cualquier carátula, y con «Aumentar contraste» llega a 4,5:1; en el oscuro el fondo sigue siendo oscuro")
    func panel() {
        func panel(_ base: Double, _ cover: BackdropColor, _ scheme: ColorScheme) -> BackdropColor {
            let tint = ArtworkTint.color(cover, in: scheme), part = ArtworkTint.strength(scheme)
            func mix(_ channel: Double) -> Double { channel * part + base * (1 - part) }
            return BackdropColor(red: mix(tint.red), green: mix(tint.green), blue: mix(tint.blue))
        }
        for cover in covers {
            // Los fondos del sistema en cada aspecto, aproximados.
            let light = panel(0.92, cover, .light), dark = panel(0.12, cover, .dark)
            let dimmed = text(0, opacity: LyricsStyle.dimmed(.standard, colorScheme: .light, isPanel: true) * LyricsTuning.brightest(.light), over: light)
            #expect(BackdropColor.contrast(dimmed.luminance, light.luminance) >= 2.7, "\(cover)")
            let plain = text(0, opacity: LyricsStyle.dimmed(.increased, colorScheme: .light, isPanel: true), over: light)
            #expect(BackdropColor.contrast(plain.luminance, light.luminance) >= 4.5, "\(cover)")
            #expect(dark.luminance < 0.03)
        }
    }

    @Test("La carátula de una canción que ya no suena no pisa los colores de la nueva")
    func cancelled() async {
        let artwork = ArtworkSpec(urlTemplate: "https://example.com/{w}x{h}.jpg", width: 100, height: 100)
        let image = NSImage(size: CGSize(width: 4, height: 4), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        let colors = await ArtworkColors.load(artwork) { _ in image }
        #expect(colors?.count == 4 && colors?.first.map { $0.red > 0.8 && $0.green < 0.4 } == true)
        // Se cancela mientras se espera a la imagen, con error y sin él.
        for fails in [true, false] {
            let task = Task { @MainActor in
                await ArtworkColors.load(artwork) { _ in
                    withUnsafeCurrentTask { $0?.cancel() }
                    if fails { throw CancellationError() }
                    return image
                }
            }
            #expect(await task.value == nil)
        }
        #expect(await ArtworkColors.load(nil) == [], "sin carátula sí se quitan")
    }
}
