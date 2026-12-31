import SwiftUI
import Testing
@testable import PrestoUI

@Suite("El color de una página")
struct CoverPaletteTests {
    /// Colores que da Apple con carátulas de verdad: oscuros, medios, claros y casi grises.
    static let covers = ["673e0f", "2f0d16", "8e211d", "5e3530", "1a68c1", "2f2369", "c28145", "436989", "f16e70", "eda8b0", "5b3c75", "497894", "ffe14d", "00ff66", "e0f0ff"]

    @Test(arguments: covers)
    func siempreSeLee(_ hex: String) throws {
        let cover = try #require(HexColor(hex)), palette = try #require(CoverPalette(cover))
        #expect(CoverPalette.secondaryContrast(palette.scheme, over: palette.background) >= 4.5, "el texto secundario")
        let text = palette.background.mixed(with: palette.scheme == .dark ? .white : .black, by: 0.85)
        #expect(text.contrast(with: palette.background) >= 5, "el principal")
        // Se sigue reconociendo: conserva la mayor parte de su color.
        #expect(palette.background.chroma >= cover.chroma * 0.6, "\(palette)")
    }

    @Test func elTextoVaConElColorYNoConElModo() throws {
        func scheme(_ hex: String) throws -> ColorScheme { try #require(CoverPalette(HexColor(hex))).scheme }
        #expect(try scheme("2f0d16") == .dark && scheme("1a68c1") == .dark)
        #expect(try scheme("f16e70") == .light && scheme("ffe14d") == .light)
        #expect(CoverPalette(HexColor("2f0d16"))?.background == HexColor("2f0d16"), "si ya se lee, no se toca")
    }

    /// El cristal claro se lee encima de todo; el oscuro, sobre un color claro, no.
    @Test func loQueFlotaVaEnClaroSobreUnaPáginaClara() throws {
        let light = try #require(CoverPalette(HexColor("f16e70"))), dark = try #require(CoverPalette(HexColor("2f0d16")))
        #expect(FloatingScheme.over(light, window: .dark, contrast: .standard) == .light)
        #expect(FloatingScheme.over(dark, window: .dark, contrast: .standard) == nil && FloatingScheme.over(nil, window: .dark, contrast: .standard) == nil)
        #expect(FloatingScheme.over(light, window: .light, contrast: .standard) == nil && FloatingScheme.over(dark, window: .light, contrast: .standard) == nil)
        #expect(FloatingScheme.over(light, window: .dark, contrast: .increased) == nil, "la página no lleva color")
    }

    /// Los colores de énfasis del sistema, y el amarillo de la estrella.
    @Test(arguments: ["007aff", "af52de", "ff2d55", "ff3b30", "ff9500", "ffcc00", "28cd41", "8e8e93"])
    func lasMarcasSeVenSobreCualquierColor(_ hex: String) throws {
        let mark = try #require(HexColor(hex))
        for cover in Self.covers {
            let palette = try #require(CoverPalette(HexColor(cover)))
            #expect(palette.mark(mark).contrast(with: palette.background) >= 3, "\(hex) sobre \(cover)")
        }
    }

    @Test func soloCambianDeColorSiHaceFalta() throws {
        var environment = EnvironmentValues()
        environment.colorScheme = .dark
        #expect(PageMark.favorite.color(in: environment) == .yellow && PageMark.playing.color(in: environment) == .accentColor)
        environment.coverPalette = CoverPalette(HexColor("2f0d16"))
        #expect(PageMark.favorite.color(in: environment) == .yellow)
        environment.coverPalette = CoverPalette(HexColor("f16e70"))
        #expect(PageMark.favorite.color(in: environment) == HexColor.black.color && PageMark.playing.color(in: environment) == HexColor.black.color)
    }

    @Test(arguments: ["000000", "ffffff", "808080", "31332d", "484e4e", "242630", "928f84", "c8b3b1"])
    func enBlancoYNegroNoSeTiñe(_ hex: String) { #expect(CoverPalette(HexColor(hex)) == nil) }

    @Test func sinColorNoHayPágina() { #expect(CoverPalette(HexColor(nil)) == nil && CoverPalette(HexColor("nada")) == nil) }

    @Test func elContrasteEsElDeLaWCAG() {
        #expect(HexColor.white.contrast(with: .black) == 21)
        #expect(abs((HexColor("777777")?.contrast(with: .white) ?? 0) - 4.48) < 0.01)
    }
}
