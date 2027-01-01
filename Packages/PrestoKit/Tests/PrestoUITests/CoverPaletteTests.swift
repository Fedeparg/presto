import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

@Suite("El color de una página")
struct CoverPaletteTests {
    /// Colores que da Apple con carátulas de verdad: oscuros, medios, claros y casi grises.
    static let covers = ["673e0f", "2f0d16", "8e211d", "5e3530", "1a68c1", "2f2369", "c28145", "436989", "f16e70", "eda8b0", "5b3c75", "497894", "ffe14d", "00ff66", "e0f0ff"]
    /// Los que no llegan a parecer un color.
    static let grays = ["000000", "ffffff", "808080", "31332d", "484e4e", "242630", "928f84", "c8b3b1"]

    /// Lo que se pinta en el primer píxel.
    @MainActor private func shown(_ view: some View) throws -> HexColor {
        let image = try #require(ImageRenderer(content: view).cgImage)
        let color = try #require(NSBitmapImageRep(cgImage: image).colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB))
        return HexColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
    }

    private func vividness(_ color: HexColor) -> Double { hypot(color.oklab.a, color.oklab.b) }

    @Test(arguments: covers + grays)
    func siempreSeLee(_ hex: String) throws {
        let cover = try #require(HexColor(hex))
        for window in [ColorScheme.dark, .light] {
            let palette = try #require(CoverPalette(cover, in: window))
            #expect(palette.secondary.contrast(with: palette.background) >= 4.5, "el texto secundario")
            #expect(palette.primary.contrast(with: palette.background) >= palette.secondary.contrast(with: palette.background), "el principal")
            #expect(palette.background.mixed(with: palette.primary, by: palette.captionOpacity).contrast(with: palette.background) >= 4.5, "el de una tarjeta")
            // Se sigue reconociendo: conserva la mayor parte de su color. En oscuro, un verde o un amarillo muy vivos
            // no caben enteros en la pantalla.
            #expect(vividness(palette.background) >= vividness(cover) * (window == .light ? 0.6 : 0.4), "\(palette)")
        }
    }

    /// Lo que da Apple con la carátula y lo que pinta Música en modo oscuro, medido en tres capturas suyas. La pantalla
    /// de la captura puede mover cada canal un punto.
    @Test(arguments: [("fba28e", "5a0c00"), ("3a3b55", "2a2b44"), ("0f1116", "101216")])
    func enOscuroEsElDeMúsica(cover: String, music: String) throws {
        let shown = try #require(CoverPalette(HexColor(cover), in: .dark)).background, wanted = try #require(HexColor(music))
        for (one, other) in [(shown.red, wanted.red), (shown.green, wanted.green), (shown.blue, wanted.blue)] { #expect(abs(one - other) <= 1.6 / 255, "\(shown)") }
    }

    /// Título y texto secundario de Música, medidos en sus capturas. El suavizado de las letras finas los mueve unos puntos.
    @Test(arguments: [("ffffff", ColorScheme.light, "464646", nil), ("080d1e", .light, "f3f9ff", "898d9e"), ("fba28e", .dark, "fffbe8", "da8c7e")] as [(String, ColorScheme, String, String?)])
    func elTextoEsElDeMúsica(cover: String, window: ColorScheme, title: String, quiet: String?) throws {
        let palette = try #require(CoverPalette(HexColor(cover), in: window))
        for (shown, music) in [(palette.primary, title), (palette.secondary, quiet)] {
            guard let wanted = HexColor(music) else { continue }
            for (one, other) in [(shown.red, wanted.red), (shown.green, wanted.green), (shown.blue, wanted.blue)] { #expect(abs(one - other) <= 7 / 255, "\(shown)") }
        }
    }

    @Test func enOscuroLaPáginaSiempreEsOscura() throws {
        for cover in Self.covers { #expect(CoverPalette(HexColor(cover), in: .dark)?.scheme == .dark) }
        #expect(CoverPalette(HexColor("2f0d16"), in: .dark)?.background == HexColor("2f0d16"), "la que ya lo es no se aclara")
    }

    @Test func enClaroElTextoVaConElColor() throws {
        func scheme(_ hex: String) throws -> ColorScheme { try #require(CoverPalette(HexColor(hex), in: .light)).scheme }
        #expect(try scheme("2f0d16") == .dark && scheme("1a68c1") == .dark)
        #expect(try scheme("f16e70") == .light && scheme("ffe14d") == .light)
        #expect(CoverPalette(HexColor("2f0d16"), in: .light)?.background == HexColor("2f0d16"), "si ya se lee, no se toca")
    }

    /// Los colores de énfasis del sistema, y el amarillo de la estrella.
    @Test(arguments: ["007aff", "af52de", "ff2d55", "ff3b30", "ff9500", "ffcc00", "28cd41", "8e8e93"])
    func lasMarcasSeVenSobreCualquierColor(_ hex: String) throws {
        let mark = try #require(HexColor(hex))
        for cover in Self.covers {
            for window in [ColorScheme.dark, .light] {
                let palette = try #require(CoverPalette(HexColor(cover), in: window))
                #expect(palette.mark(mark).contrast(with: palette.background) >= 3, "\(hex) sobre \(cover)")
            }
        }
    }

    @Test func soloCambianDeColorSiHaceFalta() throws {
        var environment = EnvironmentValues()
        environment.colorScheme = .dark
        #expect(PageMark.favorite.color(in: environment) == .yellow && PageMark.playing.color(in: environment) == .accentColor)
        environment.coverPalette = CoverPalette(HexColor("2f0d16"), in: .dark)
        #expect(PageMark.favorite.color(in: environment) == .yellow)
        environment.coverPalette = CoverPalette(HexColor("f16e70"), in: .light)
        #expect(PageMark.favorite.color(in: environment) == HexColor.black.color && PageMark.playing.color(in: environment) == HexColor.black.color)
    }

    @Test func sinColorNoHayPágina() { #expect(CoverPalette(HexColor(nil), in: .dark) == nil && CoverPalette(HexColor("nada"), in: .dark) == nil) }

    @Test func elContrasteEsElDeLaWCAG() {
        #expect(HexColor.white.contrast(with: .black) == 21)
        #expect(abs((HexColor("777777")?.contrast(with: .white) ?? 0) - 4.48) < 0.01)
    }

    /// Lo que mide la barra lateral en claro sobre una página oscura, con el cristal a la mitad.
    @Test func losColoresVivosSeLeenEnElCristalTeñido() throws {
        var environment = EnvironmentValues()
        (environment.isOnTintedGlass, environment.isOverDarkPage) = (true, true)
        for glass in ["8694c3", "b689a7", "88a2ab", "829db1", "919090"] {
            let behind = try #require(HexColor(glass))
            #expect(HexColor(GlassInk(color: .red, isText: true).resolve(in: environment), in: environment).contrast(with: behind) >= 4.5, "«Borrar» en \(glass)")
        }
        // El azul de Música, medido en una captura: 0055d1 sobre un álbum oscuro y sin tocar sobre uno claro.
        let blue = Color(red: 0, green: 0x7a / 255, blue: 1), icon = HexColor(GlassInk(color: blue).resolve(in: environment), in: environment)
        for (one, other) in [(icon.red, 0), (icon.green, 0x55), (icon.blue, 0xd1)] { #expect(abs(one * 255 - Double(other)) <= 6, "\(icon)") }
        environment.isOverDarkPage = false
        #expect(GlassInk(color: blue).resolve(in: environment) == blue && GlassInk(color: .red, isText: true).resolve(in: environment) != .red)
        environment.isOnTintedGlass = false
        #expect(GlassInk(color: .red, isText: true).resolve(in: environment) == .red)
    }

    /// En Música, 97b9f6, 589fe2 y 6eb0ec según el cristal: siempre entre 4,6:1 y 4,8:1.
    @Test func elÉnfasisSeLeeEnLaCápsulaOscura() throws {
        var environment = EnvironmentValues()
        environment.colorScheme = .dark
        // Medidos en capturas de `UIPreview`, sobre 080d1e, 5a0c00 y 1a68c1.
        for (glass, least) in [("262d43", 4.5), ("872816", 4.4), ("2271cc", 3)] {
            environment.darkCapsule = HexColor(glass)
            let ink = HexColor(GlassInk(color: Color(red: 0, green: 0x7a / 255, blue: 1)).resolve(in: environment), in: environment)
            #expect(ink.contrast(with: try #require(HexColor(glass))) >= least && ink.contrast(with: .white) > 1.3, "\(glass): \(ink)")
        }
    }

    /// Música usa el de énfasis tal cual: 0070f4 en claro.
    @Test @MainActor func loElegidoSeLeeSobreUnaPáginaConColor() throws {
        for scheme in [ColorScheme.light, .dark] {
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            environment.coverPalette = CoverPalette(HexColor("ffffff"), in: scheme)
            let view = Rectangle().fill(SelectionInk.fill).frame(width: 4, height: 4).environment(\.coverPalette, environment.coverPalette).environment(\.colorScheme, scheme)
            #expect(HexColor.white.contrast(with: try shown(view)) >= 4.45)
        }
    }
}
