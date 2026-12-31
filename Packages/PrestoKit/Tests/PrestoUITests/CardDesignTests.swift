import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Lo que se lee en una tarjeta grande y en una ficha, sobre cualquier imagen y a cualquier tamaño de letra.
@MainActor
@Suite("Texto de las tarjetas")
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

    @Test(arguments: [252, 522, 1088] as [CGFloat], [1, 2] as [CGFloat])
    func elAntetítuloVaSobreElTítuloSinSubirseALaCarátula(width: CGFloat, textScale: CGFloat) throws {
        let layout = PageLayout(width: width, textScale: textScale), size = CGSize(width: layout.largeCardWidth, height: layout.largeCardHeight)
        let long = "Marta Quiroga y artistas similares de siempre"
        let with = try picture(LargeCardView(card: card(long, "Los Faros", badge: "Hecho para ti"), size: size), textScale: textScale)
        let without = try picture(LargeCardView(card: card(long, "Los Faros"), size: size), textScale: textScale)
        let empty = try picture(LargeCardView(card: card("", nil), size: size), textScale: textScale)
        let first = try #require(changedRows(with, empty).first), firstWithout = try #require(changedRows(without, empty).first)
        // Al doble, el texto ya llena su hueco con antetítulo y sin él.
        if textScale == 1 { #expect(first < firstWithout, "el antetítulo empieza antes: \(first), y sin él \(firstWithout)") }
        #expect(CGFloat(first) >= size.width, "y por debajo de la carátula, que acaba en \(size.width)")
    }

    /// Una imagen vertical blanca es el peor caso: el velo de detrás del texto tiene que llegar hasta donde llegue él.
    @Test(arguments: [1, 1.5, 2] as [CGFloat])
    func elVeloMideLoQueElTexto(textScale: CGFloat) throws {
        let layout = PageLayout(width: 1088, textScale: textScale), size = CGSize(width: layout.largeCardWidth, height: layout.largeCardHeight)
        let title = "Marta Quiroga y artistas similares de siempre"
        let white = card(title, "Los Faros, Hotel Norte, DJ Persiana", badge: "Hecho para ti", hex: "ffffff", height: 1400)
        let with = try picture(LargeCardView(card: white, size: size), textScale: textScale)
        // El velo se mira en el margen, donde no hay letras.
        let dark = (0..<with.high).filter { with.brightness(row: $0, column: 8) < 0.45 }
        let top = try #require(dark.first), bottom = try #require(dark.last)
        #expect(with.brightness(row: with.high / 3, column: 8) > 0.97, "la imagen se ve limpia arriba")
        #expect(bottom >= with.high - 3)
        // Antetítulo, dos líneas de título y una de subtítulo.
        #expect(CGFloat(bottom - top) >= 58 * textScale, "\(bottom - top) puntos de velo")
    }

    /// 4,5:1 es el mínimo para una letra pequeña; también en la que va translúcida. Se recorren colores de todo el
    /// espectro: con los saturados la letra translúcida pierde más que con los grises.
    @Test func todoElTextoSeLeeSobreCualquierColor() {
        let faded = LargeCardView.secondaryOpacity, steps = stride(from: 0, through: 1, by: 0.125)
        for red in steps { for green in steps { for blue in steps {
            let color = HexColor(red: red, green: green, blue: blue)
            if color.isLight {
                // Letra negra sobre el color tal cual.
                #expect(color.contrast(white: false, opacity: faded) >= 4.5, "\(color)")
            } else {
                let usual = LargeCardView.backdrop(color, .standard), strong = LargeCardView.backdrop(color, .increased)
                #expect(usual.contrast() >= 5.5 && usual.contrast(opacity: faded) >= 4.5, "\(color)")
                #expect(strong.contrast() >= 7, "\(color)")
            }
        } } }
        // El que ya vale no se toca.
        #expect(HexColor("202020").map { LargeCardView.backdrop($0, .standard) } == HexColor("202020"))
        // El velo, sobre una imagen blanca.
        func veiled(_ contrast: ColorSchemeContrast) -> HexColor {
            let gray = 1 - CardTextScrim.opacity(contrast)
            return HexColor(red: gray, green: gray, blue: gray)
        }
        #expect(veiled(.standard).contrast(opacity: faded) >= 4.5 && veiled(.increased).contrast() >= 7)
    }

    /// Los rótulos de una carátula suelen ir abajo: se ven casi enteros.
    @Test func laCarátulaSoloSeFundeAbajoDelTodo() throws {
        let size = CGSize(width: 240, height: 320)
        // La imagen no llega: se pinta su color, y el de debajo va oscurecido.
        let shown = try picture(LargeCardView(card: card("", nil, hex: "9e9e9e"), size: size))
        let values = (0..<240).map { shown.brightness(row: $0, column: 120) }
        #expect(values[10..<190].allSatisfy { abs($0 - values[60]) < 0.02 }, "limpia hasta el 80 % del lado")
        #expect(abs(shown.brightness(row: 300, column: 120) - values[60]) > 0.05, "y debajo, el color ya oscurecido")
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
