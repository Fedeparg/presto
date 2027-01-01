import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Lo que se lee en una tarjeta grande y en una ficha, sobre cualquier imagen y a cualquier tamaño de letra.
@MainActor
@Suite("Texto de las tarjetas", .alone)
struct CardTextTests {
    private struct Picture {
        let gray: [UInt8]
        let wide: Int
        var high: Int { gray.count / wide }

        /// El punto más claro de una fila, entre esas columnas: 1 es blanco.
        func brightest(row: Int, columns: Range<Int>) -> Double { Double(columns.map { gray[row * wide + $0] }.max() ?? 0) / 255 }
        func brightness(row: Int, column: Int) -> Double { Double(gray[row * wide + column]) / 255 }
    }

    private func picture(_ view: some View, textScale: CGFloat = 1) throws -> Picture {
        let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        let image = try #require(ImageRenderer(content: view.environment(root).environment(\.textScale, textScale)).cgImage)
        var gray = [UInt8](repeating: 0, count: image.width * image.height)
        gray.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return Picture(gray: gray, wide: image.width)
    }

    private func card(_ title: String, _ subtitle: String?, badge: String? = nil, hex: String = "202020", height: Int = 1000) -> MediaCard {
        MediaCard(id: "1", title: title, subtitle: subtitle, artwork: ArtworkSpec(urlTemplate: "https://example.invalid/{w}x{h}.jpg", width: 1000, height: height, backgroundHex: hex), route: .album(id: "1", library: false), badge: badge)
    }

    private func changedRows(_ first: Picture, _ second: Picture) -> [Int] {
        (0..<first.high).filter { y in (y * first.wide..<(y + 1) * first.wide).contains { abs(Int(first.gray[$0]) - Int(second.gray[$0])) > 40 } }
    }

    /// Una imagen vertical blanca es el peor caso: el velo de detrás del texto tiene que llegar hasta donde llegue él.
    @Test(arguments: [1, 1.5, 2] as [CGFloat])
    func elVeloMideLoQueElTexto(textScale: CGFloat) throws {
        let layout = PageLayout(width: 1088, textScale: textScale), size = CGSize(width: layout.largeCardWidth, height: layout.largeCardHeight)
        let title = "Marta Quiroga y artistas similares de siempre"
        let white = card(title, "Los Faros, Hotel Norte, DJ Persiana", badge: "Hecho para ti", hex: "ffffff", height: 1400)
        let with = try picture(LargeCardView(card: white, size: size), textScale: textScale)
        // El velo se mira en el margen, donde no hay letras.
        let dark = (0..<with.high).filter { with.brightness(row: $0, column: 8) < 0.6 }
        let top = try #require(dark.first), bottom = try #require(dark.last)
        #expect(with.brightness(row: textScale == 1 ? with.high / 3 : 10, column: 8) > (textScale == 1 ? 0.97 : 0.85), "la imagen se ve limpia arriba")
        #expect(bottom >= with.high - 3)
        // Antetítulo, dos líneas de título y una de subtítulo.
        #expect(CGFloat(bottom - top) >= 58 * textScale, "\(bottom - top) puntos de velo")
    }

    /// El velo de siempre es suave, y el de «Aumentar contraste» llega a 7:1. Se recorren colores de todo el espectro.
    @Test func todoElTextoSeLeeSobreCualquierColor() {
        let steps = stride(from: 0, through: 1, by: 0.125)
        for red in steps { for green in steps { for blue in steps {
            let color = HexColor(red: red, green: green, blue: blue)
            let usual = CardInk(behind: (color, color), contrast: .standard), strong = CardInk(behind: (color, color), contrast: .increased)
            let ground = color.mixed(with: usual.veilColor, by: usual.veil), white = HexColor.white.contrast(with: ground)
            #expect(white >= (color.chroma < 0.01 ? CardInk.plainContrast : CardInk.vividContrast) && usual.hasShadow == (white < 4.5), "\(color)")
            #expect(HexColor(usual.badge, in: EnvironmentValues()).contrast(with: ground) >= min(4.5, white * CardInk.badgeShare) - 0.01, "\(color)")
            #expect(HexColor.white.contrast(with: color.veiled(strong.veil)) >= 7 && strong.badge == .white && strong.veilColor == .black && !strong.hasShadow, "\(color)")
            // Nunca más negro que el que se pone a ciegas.
            #expect(ground.luminance >= color.veiled(CardTextScrim.opacity(.standard)).luminance - 0.001 && strong.veil <= CardTextScrim.opacity(.increased), "\(color)")
        } } }
        // El velo a ciegas, sobre una imagen blanca.
        #expect(HexColor.white.contrast(with: HexColor.white.veiled(CardTextScrim.opacity(.standard))) >= 4.5)
        #expect(HexColor.white.contrast(with: HexColor.white.veiled(CardTextScrim.opacity(.increased))) >= 7)
    }

    /// Con negro, la naranja se volvía marrón y la amarilla, verde oliva.
    @Test(arguments: ["F0932F", "F5C83C", "5DC53C", "F56AA0", "40C8E0"])
    func laTarjetaConservaSuColor(hex: String) throws {
        let color = try #require(HexColor(hex)), ink = CardInk(behind: (color, color), contrast: .standard), ground = color.mixed(with: ink.veilColor, by: ink.veil)
        func look(_ color: HexColor) -> NSColor { NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1) }
        #expect(abs(look(ground).hueComponent - look(color).hueComponent) < 0.04)
        #expect(look(ground).saturationComponent >= look(color).saturationComponent && look(ground).brightnessComponent > look(color).brightnessComponent * 0.74, "\(ground)")
    }

    /// El degradado es una parte de la tarjeta: en una ventana ancha no se queda en una franja.
    @Test func elVeloCreceConLaTarjeta() throws {
        func fade(_ width: CGFloat) throws -> Int {
            let size = CGSize(width: width, height: width * 4 / 3)
            let with = try picture(LargeCardView(card: card("Azotea", nil, hex: "ffffff", height: 1400), size: size), textScale: 1)
            return (0..<with.high).filter { (0.6..<0.97).contains(with.brightness(row: $0, column: 8)) }.count
        }
        #expect(try Double(fade(400)) > Double(fade(200)) * 1.7)
    }

    /// Como en Música: del color de la tarjeta, aclarado. Sobre una oscura no hace falta velo.
    @Test func elAntetítuloSaleDelColorDeLaTarjeta() {
        let blue = HexColor(red: 0.05, green: 0.1, blue: 0.4), ink = CardInk(behind: (blue, blue), contrast: .standard)
        let badge = HexColor(ink.badge, in: EnvironmentValues())
        #expect(ink.veil == 0 && badge.blue > badge.red + 0.2 && badge.blue > 0.95)
    }

    @Test(arguments: [1, 1.5, 2] as [CGFloat])
    func ampliadoElTítuloSeParteAntesDeCortarse(textScale: CGFloat) throws {
        let long = card("La ciudad que no duerme (Edición de aniversario)", nil), short = card("Azotea", nil), side: CGFloat = 188
        func rows(_ card: MediaCard) throws -> Int {
            let picture = try picture(MediaCardView(card: card, side: side).background(.black).environment(\.colorScheme, .dark), textScale: textScale)
            #expect(CGFloat(picture.high) == MediaCardView.height(side: side, textScale: textScale), "la tarjeta mide lo que se calcula")
            return (Int(side) + 6..<picture.high).filter { picture.brightest(row: $0, columns: 0..<picture.wide) > 0.4 }.count
        }
        let (many, few) = (try rows(long), try rows(short))
        if textScale > 1 { #expect(Double(many) > Double(few) * 1.5, "\(many) filas pintadas frente a \(few)") } else { #expect(many <= few + 6) }
    }
}

extension MountedTests {
    /// Lo que se dice y lo que se puede pulsar en una tarjeta.
    @MainActor struct CardAccessTests {
        private func mount(_ card: MediaCard) async -> Mounted {
            let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            let mounted = Mounted(MediaCardView(card: card, side: 188).environment(root), size: CGSize(width: 300, height: 300), isAccessible: true)
            await mounted.settle()
            return mounted
        }

        private func hint(_ mounted: Mounted, _ title: String) throws -> String {
            let element = try #require(mounted.elements.first { $0.role == "AXButton" && $0.label.hasPrefix(title) })
            return (element.object.value(forKey: "accessibilityHelp") as? String) ?? ""
        }

        @Test func whatPlaysOnClickSaysSo() async throws {
            let song = await mount(MediaCard(id: "1", title: "Azotea", subtitle: "Ana", playable: .track(TrackRow(id: "1", title: "Azotea", artist: "Ana"))))
            defer { song.close() }
            #expect(try hint(song, "Azotea") == L10n.play.text)
        }

        /// La ayuda del ratón es también la pista de VoiceOver: repetiría lo que acaba de leer.
        @Test func whatOpensAPageDoesNotRepeatItsName() async throws {
            let album = await mount(MediaCard(id: "1", title: "Azotea", subtitle: "Ana", route: .album(id: "1", library: false)))
            defer { album.close() }
            #expect(try hint(album, "Azotea").isEmpty)
        }

        @Test func theHelpHasTheWholeTitleAndSubtitle() {
            #expect(CardHelp.text(MediaCard(id: "1", title: "Azotea", subtitle: "Ana")) == "Azotea — Ana")
            #expect(CardHelp.text(MediaCard(id: "1", title: "Azotea")) == "Azotea")
        }
    }
}
