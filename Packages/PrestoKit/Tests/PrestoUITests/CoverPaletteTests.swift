import SwiftUI
import Testing
@testable import PrestoUI

@Suite("El color de una página")
struct CoverPaletteTests {
    /// Colores que da Apple con carátulas de verdad: oscuros, medios, claros y casi grises.
    static let covers = ["673e0f", "2f0d16", "8e211d", "5e3530", "1a68c1", "2f2369", "c28145", "436989", "f16e70", "eda8b0", "5b3c75", "497894", "ffe14d", "00ff66", "e0f0ff"]
    /// Los que no llegan a parecer un color.
    static let grays = ["000000", "ffffff", "808080", "31332d", "484e4e", "242630", "928f84", "c8b3b1"]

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
        #expect(PageMark.favorite.color(in: environment) == environment.coverPalette?.secondary.color, "gris, como en Música")
        environment.coverPalette = CoverPalette(HexColor("f16e70"), in: .light)
        #expect(PageMark.playing.color(in: environment) == HexColor.black.color)
    }

    @Test func sinColorNoHayPágina() { #expect(CoverPalette(HexColor(nil), in: .dark) == nil && CoverPalette(HexColor("nada"), in: .dark) == nil) }

    @Test func elContrasteEsElDeLaWCAG() {
        #expect(HexColor.white.contrast(with: .black) == 21)
        #expect(abs((HexColor("777777")?.contrast(with: .white) ?? 0) - 4.48) < 0.01)
    }

    /// Página, y lo que mide encima la barra lateral en claro en capturas de `UIPreview`.
    @Test(arguments: [("080d1e", "888d9f"), ("1a68c1", "7fb7ff"), ("eda8b0", "ffcad3"), ("ffffff", "ededed")])
    func losColoresVivosEnElCristalTeñido(cover: String, glass: String) throws {
        var environment = EnvironmentValues()
        let page = try #require(CoverPalette(HexColor(cover), in: .light)), behind = try #require(HexColor(glass))
        let blue = Color(red: 0, green: 0x7a / 255, blue: 1)
        #expect(GlassInk(color: blue).resolve(in: environment) == blue && GlassInk(color: .red, isText: true).resolve(in: environment) == .red, "sin color")
        environment.pageUnderGlass = page
        #expect(HexColor(GlassInk(color: .red, isText: true).resolve(in: environment), in: environment).contrast(with: behind) >= 4.5, "«Borrar»")
        // El azul de Música, medido en una captura: 0055d1 sobre un álbum oscuro y sin tocar sobre uno claro.
        let icon = HexColor(GlassInk(color: blue).resolve(in: environment), in: environment), music = try #require(HexColor(page.scheme == .dark ? "0055d1" : "007aff"))
        for (one, other) in [(icon.red, music.red), (icon.green, music.green), (icon.blue, music.blue)] { #expect(abs(one - other) <= 6.0 / 255, "\(icon)") }
    }

    /// In Music 97b9f6, 589fe2 and 6eb0ec, depending on the glass. What matters is that it is seen on the glass and,
    /// most of all, that it is not taken for the white of what is off.
    @Test func elÉnfasisSeLeeEnLaCápsulaOscura() throws {
        var environment = EnvironmentValues()
        environment.colorScheme = .dark
        // Medidos en capturas de `UIPreview`, sobre 080d1e, 5a0c00 y 1a68c1. The last two figures are how light the icon
        // is: as Music's on a dark glass, and more only where that would not be seen.
        for (glass, least, lightest) in [("262d43", 3.5, 0.40), ("872816", 3.5, 0.44), ("404040", 3.5, 0.40), ("2271cc", 2.4, 0.55)] {
            environment.darkCapsule = HexColor(glass)
            let ink = HexColor(GlassInk(color: Color(red: 0, green: 0x7a / 255, blue: 1)).resolve(in: environment), in: environment)
            #expect(ink.contrast(with: try #require(HexColor(glass))) >= least, "\(glass): \(ink)")
            #expect(ink.luminance >= 0.37 && ink.luminance <= lightest && ink.blue - ink.red >= 0.4, "\(glass): \(ink)")
        }
    }

    /// Música usa el de énfasis tal cual: 0070f4 en claro.
    @Test func loElegidoSeLeeSobreUnaPáginaConColor() throws {
        for accent in ["0070f4", "007aff", "ffcc00", "ff2d55", "28cd41"] { #expect(SelectionInk.onCover(try #require(HexColor(accent))).contrast(with: .white) >= 4.5, "\(accent)") }
        #expect(SelectionInk.onCover(try #require(HexColor("0070f4"))) == HexColor("0070f4"))
    }
}
