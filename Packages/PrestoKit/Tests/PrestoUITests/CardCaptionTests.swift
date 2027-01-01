import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

extension MountedTests {
    @MainActor
    @Suite("Textos de tarjeta ya pintados")
    struct CardCaptionTests {
        private let ink = CaptionInk(isDark: false, isContrasted: false)

        private func image(_ title: String, _ subtitle: String? = "Ana", isExplicit: Bool = false, width: CGFloat = 180) -> CGImage? {
            CaptionPainter().image(of: MediaCard(id: "1", title: title, subtitle: subtitle, isExplicit: isExplicit, route: .album(id: "1", library: false)), width: width, scale: 2, ink: ink)
        }

        /// Su línea puede ser más alta, o ir al revés: las coloca `Text`.
        @Test("Otra escritura, un emoji, un salto de línea o un explícito van con «Text»", arguments: ["夜に駆ける", "שלום", "مرحبا", "Verano 🏖️", "Uno\nDos"])
        func others(_ title: String) {
            #expect(image(title) == nil)
            #expect(image("Azotea", title) == nil)
        }

        @Test func lasDelSistemaSePintan() throws {
            #expect(image("Azotea", isExplicit: true) == nil)
            let one = try #require(image("Azotea", nil)), two = try #require(image("Canción de otoño", "Ñandú"))
            #expect(two.height == one.height * 2)
            // Solo lo que ocupa el texto, y cortado al ancho de la tarjeta.
            let long = try #require(image(String(repeating: "Larguísimo ", count: 20)))
            #expect(one.width < 120 && long.width <= 360 && long.width > 320)
        }

        /// Solo se guarda la opacidad: la vista pone un color para los dos textos.
        @Test("Título y subtítulo son del mismo blanco o negro, y de cada píxel se guarda un byte", arguments: [false, true], [false, true])
        func colors(isDark: Bool, isContrasted: Bool) throws {
            for onCover in [nil, 0.7] {
                let ink = CaptionInk(isDark: isDark, isContrasted: isContrasted, onCover: onCover), colors = ink.colors
                for color in [colors.title, colors.subtitle] {
                    let parts = try #require(color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components)
                    #expect(parts.prefix(3).allSatisfy { abs($0 - (isDark ? 1 : 0)) < 0.01 }, "\(ink): \(parts)")
                }
            }
            let image = try #require(image("Azotea"))
            #expect(image.bitsPerPixel == 8, "\(image)")
            let bytes = try #require(image.dataProvider?.data as Data?)
            #expect(bytes.contains { $0 > 150 })
        }

        @Test func seGuardaYSeAdelanta() async throws {
            let painter = CaptionPainter(), cards = (0..<3).map { MediaCard(id: "\($0)", title: "Disco \($0)", route: .album(id: "\($0)", library: false)) }
            let first = try #require(painter.image(of: cards[0], width: 180, scale: 2, ink: ink))
            #expect(painter.image(of: cards[0], width: 180, scale: 2, ink: ink) === first)
            painter.prepare(cards)
            #expect(await eventually { painter.isReady(cards[2], width: 180, scale: 2, ink: ink) })
        }

        @Test("Al llenarse suelta los que hace más que no se usan, y al vaciarla, todos")
        func sueltaLosMásViejos() throws {
            let cards = (0..<12).map { MediaCard(id: "\($0)", title: "Disco \($0 + 10)", route: .album(id: "\($0)", library: false)) }
            let one = try #require(CaptionPainter().image(of: cards[0], width: 180, scale: 2, ink: ink))
            // Caben ocho.
            let painter = CaptionPainter(limit: one.bytesPerRow * one.height * 8)
            func isReady(_ card: Int) -> Bool { painter.isReady(cards[card], width: 180, scale: 2, ink: ink) }
            for card in cards[1...] {
                _ = painter.image(of: cards[0], width: 180, scale: 2, ink: ink)
                _ = painter.image(of: card, width: 180, scale: 2, ink: ink)
            }
            #expect(isReady(0) && isReady(11) && !isReady(1))
            painter.purge()
            #expect(!cards.indices.contains(where: isReady))
        }
    }
}
