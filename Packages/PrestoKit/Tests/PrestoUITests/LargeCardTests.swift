import AppKit
import Nuke
import SwiftUI
import Testing
@testable import PrestoUI

/// La imagen de una tarjeta grande: cómo se prolonga una carátula cuadrada y qué se sabe de ella para el texto.
@Suite("Imagen de las tarjetas grandes")
struct CardBackdropTests {
    /// Dibujada con el origen arriba, como se ve.
    private func image(_ width: Int, _ height: Int, _ draw: (CGContext) -> Void) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        draw(context)
        return try #require(context.makeImage())
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [Int] {
        let context = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return (0..<4).map { Int(data[(y * image.width + x) * 4 + $0]) }
    }

    /// Verde arriba, azul en medio y rojo en el quinto de abajo.
    private func bands() throws -> CGImage {
        try image(300, 300) { context in
            for (color, y, height) in [(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1), 0, 150), (CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1), 150, 90), (CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), 240, 60)] {
                context.setFillColor(color)
                context.fill(CGRect(x: 0, y: y, width: 300, height: height))
            }
        }
    }

    @Test("Una cuadrada sigue por debajo con su reflejo: primero lo de abajo, después lo que había encima, y arriba se funde")
    func reflects() throws {
        let strip = try #require(CardBackdrop(bands(), isTall: false)?.reflection)
        // Un tercio del lado más lo que sube sobre la carátula.
        #expect(abs(Double(strip.height) / Double(strip.width) - (1.0 / 3 + CardBackdrop.overlap)) < 0.02)
        let middle = strip.width / 2, seam = Int((Double(strip.width) * CardBackdrop.overlap).rounded())
        let first = try pixel(strip, middle, seam), last = try pixel(strip, middle, strip.height - 1)
        #expect(first[0] > 200 && first[2] < 60 && first[3] == 255, "junto a la carátula, su mismo color: \(first)")
        #expect(last[2] > 150 && last[0] < 100 && last[3] == 255, "abajo, lo de más arriba: \(last)")
        #expect(try pixel(strip, middle, 0)[3] < 60, "y por arriba se va")
    }

    /// En una carátula de rayas finas, lo que queda de las rayas: todo junto al borde y nada al final, sin ningún salto.
    @Test("Lo borroso empieza poco a poco: el borde de la carátula no se nota en un dibujo nítido")
    func blursGradually() throws {
        let stripes = try image(630, 630) { context in
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 630, height: 630))
            context.setFillColor(gray: 1, alpha: 1)
            for x in stride(from: 0, to: 630, by: 80) { context.fill(CGRect(x: x, y: 0, width: 40, height: 630)) }
        }
        let strip = try #require(CardBackdrop(stripes, isTall: false)?.reflection), seam = Int((Double(strip.width) * CardBackdrop.overlap).rounded())
        let contrast = try (0..<strip.height).map { y in
            let row = try (16..<48).map { try pixel(strip, $0, y)[0] }
            return try #require(row.max()) - #require(row.min())
        }
        #expect(contrast[seam] > 180 && contrast[strip.height - 1] < contrast[seam] / 2, "\(contrast)")
        #expect(zip(contrast[seam...], contrast[(seam + 1)...]).allSatisfy { $1 <= $0 + 6 && $0 - $1 < 45 }, "\(contrast)")
        // Y encima de la carátula entra despacio.
        let alpha = try (0...seam).map { try pixel(strip, 30, $0)[3] }
        #expect(alpha[0] < 12 && zip(alpha, alpha.dropFirst()).allSatisfy { $0 <= $1 && $1 - $0 < 35 }, "\(alpha)")
    }

    @Test("Una vertical llena la tarjeta y no se prolonga")
    func tall() throws {
        #expect(try #require(CardBackdrop(bands(), isTall: true)).reflection == nil)
        #expect(ArtworkSpec(urlTemplate: "", width: 1680, height: 2240).isTall && !ArtworkSpec(urlTemplate: "", width: 1000, height: 1000).isTall)
        #expect(!ArtworkSpec(urlTemplate: "", width: 4320, height: 1080).isTall && !ArtworkSpec(urlTemplate: "").isTall)
    }

    @Test("Los tonos se cuentan por alturas: lo claro de arriba no oscurece el texto de abajo")
    func tones() throws {
        let picture = try image(300, 400) { context in
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
            context.setFillColor(gray: 0.1, alpha: 1)
            context.fill(CGRect(x: 0, y: 200, width: 300, height: 200))
        }
        let tone = try #require(CardBackdrop(picture, isTall: true)?.tone)
        #expect(tone.behind(0.35).lightest.luminance < 0.05 && tone.behind(1).lightest.luminance > 0.95)
        #expect(CardInk(behind: tone.behind(0.35), contrast: .standard).veil == 0 && CardInk(behind: tone.behind(1), contrast: .standard).veil > 0.4)
    }

    @Test("Una mancha clara detrás del texto cuenta aunque lo demás sea oscuro")
    func spot() throws {
        let picture = try image(300, 400) { context in
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 100, y: 330, width: 60, height: 50))
        }
        #expect(try #require(CardBackdrop(picture, isTall: true)?.tone).behind(0.35).lightest.luminance > 0.9)
    }
}

@MainActor
@Suite("Tarjetas grandes", .alone)
struct LargeCardTests {
    /// La tarjeta pintada, sin enseñarla, en grises y a un píxel por punto.
    private func pixels(_ card: MediaCard, _ size: CGSize, textScale: CGFloat) throws -> [UInt8] {
        let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        let renderer = ImageRenderer(content: LargeCardView(card: card, size: size).environment(root).environment(\.textScale, textScale))
        let image = try #require(renderer.cgImage), (wide, high) = (Int(size.width), Int(size.height))
        #expect(image.width == wide && image.height == high)
        var gray = [UInt8](repeating: 0, count: wide * high)
        gray.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: wide, height: high))
        }
        return gray
    }

    private func card(_ title: String, _ subtitle: String?, badge: String? = nil) -> MediaCard {
        MediaCard(id: "1", title: title, subtitle: subtitle, artwork: ArtworkSpec(urlTemplate: "https://example.com/{w}x{h}.jpg", width: 1000, height: 1000, backgroundHex: "202020"), route: .album(id: "1", library: false), badge: badge)
    }

    /// En qué filas de la tarjeta se ve el texto: las que cambian al quitarlo.
    private func textRows(_ shown: MediaCard, width: CGFloat, textScale: CGFloat = 1) throws -> (rows: [Int], size: CGSize) {
        let layout = PageLayout(width: width, textScale: textScale), size = CGSize(width: layout.largeCardWidth, height: layout.largeCardHeight)
        let with = try pixels(shown, size, textScale: textScale), without = try pixels(card("", nil), size, textScale: textScale)
        let wide = Int(size.width)
        return ((0..<Int(size.height)).filter { y in (y * wide..<(y + 1) * wide).contains { abs(Int(with[$0]) - Int(without[$0])) > 40 } }, size)
    }

    private static let long = (title: "Marta Quiroga y artistas similares de siempre", subtitle: "Los Faros, Hotel Norte, DJ Persiana, Óscar Lindes, Violeta & The Fuses, Papaya Motel, Olga Fern, Kobo Lane y muchos más de los de siempre")

    /// En la ventana mínima con la cola abierta, en la mínima sin ella, en la de referencia y en una muy ancha.
    @Test(arguments: [252, 522, 1088, 1990] as [CGFloat], [1, 1.5, 2] as [CGFloat])
    func elTextoCabeEnteroAbajo(width: CGFloat, textScale: CGFloat) throws {
        let (rows, size) = try textRows(card(Self.long.title, Self.long.subtitle, badge: "Hecho para ti"), width: width, textScale: textScale)
        let (first, last) = (try #require(rows.first), try #require(rows.last))
        #expect(CGFloat(first) >= size.height / 4 - 2, "arriba se sigue viendo la imagen: empieza en \(first)")
        #expect(CGFloat(last) <= size.height - 12)
        // Antetítulo, título y al menos una línea de subtítulo.
        #expect(CGFloat(last - first) > 40 * textScale)
    }

    @Test("Sin título escrito, el subtítulo tiene hasta tres líneas y no queda un hueco")
    func withoutTitle() throws {
        func height(_ card: MediaCard) throws -> Int {
            let rows = try textRows(card, width: 1303).rows
            return try #require(rows.last) - #require(rows.first)
        }
        var hidden = card(Self.long.title, Self.long.subtitle)
        hidden.showsTitle = false
        let untitled = card("", Self.long.subtitle)
        #expect(try height(hidden) == height(untitled), "ocultarlo es como no tenerlo")
        #expect(try (34...46).contains(height(untitled)), "tres líneas")
        #expect(try height(card(Self.long.title, Self.long.subtitle)) > height(untitled) + 12)
        #expect(CardHelp.text(hidden).hasPrefix(Self.long.title), "la ayuda lo dice")
    }
}

extension LargeCardTests {
    @Test("Lo que está en directo lo dice encima del texto; lo que ya ha acabado, no")
    func live() throws {
        func height(_ airing: DateInterval?) throws -> Int {
            var card = card("Emisora", "Los Faros", badge: "Emisora")
            card.airing = airing
            let rows = try textRows(card, width: 1303).rows
            return try #require(rows.last) - #require(rows.first)
        }
        let usual = try height(nil)
        #expect(try (20...32).contains(height(DateInterval(start: .now - 3600, duration: 7200)) - usual))
        #expect(try height(DateInterval(start: .now - 7200, duration: 3600)) == usual && height(DateInterval(start: .now + 3600, duration: 3600)) == usual)
    }

    @Test("Se repinta al empezar y al acabar, y sin hora no se espera a nada")
    func airingWakesTwiceAtMost() {
        let start = Date(timeIntervalSince1970: 1_000_000), airing = DateInterval(start: start, duration: 600)
        #expect(LargeCardView.changes(of: nil, after: start).isEmpty)
        #expect(LargeCardView.changes(of: airing, after: start - 60) == [61, 600])
        #expect(LargeCardView.changes(of: airing, after: start + 60) == [541])
        #expect(LargeCardView.changes(of: airing, after: start + 601).isEmpty)
    }
}

extension LargeCardTests {
    /// Con vídeo no se sabe qué va a pasar por detrás del texto.
    @Test("Con vídeo cuenta lo más claro de toda la imagen, aunque donde va el texto sea oscura")
    func videoCountsTheWholePicture() async throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB)), context = try #require(CGContext(data: nil, width: 300, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: 0.4, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 250, width: 300, height: 150))
        let artwork = ArtworkSpec(urlTemplate: "https://example.invalid/video-\(UUID())/{w}x{h}.jpg", width: 900, height: 1200, backgroundHex: "666666")
        #expect(await CardBackdrops.prepare(NSImage(cgImage: try #require(context.makeImage()), size: CGSize(width: 300, height: 400)), for: artwork) != nil)
        let size = CGSize(width: 240, height: 320)
        func corner(_ motion: MotionSource?) throws -> UInt8 {
            try pixels(MediaCard(id: "1", title: "Mezcla", artwork: artwork, route: .album(id: "1", library: false), motion: motion), size, textScale: 1)[316 * 240 + 120]
        }
        let (still, moving) = (try corner(nil), try corner(MotionSource(kind: .playlist, id: "1")))
        #expect(still > 95 && moving < still - 25, "\(still) y \(moving)")
    }
}

extension MountedTests {
    /// Lo que tarda en saberse de una tarjeta, o cambia con ella ya puesta.
    @MainActor struct LargeCardUpdateTests {
        private func mount(_ card: MediaCard) -> Mounted {
            let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            return Mounted(LargeCardView(card: card, size: CGSize(width: 240, height: 320)).environment(root), size: CGSize(width: 300, height: 400), isAccessible: true)
        }

        @Test("Al empezar la emisión, la tarjeta que ya estaba puesta pasa a decir que es en directo")
        func startsLive() async {
            let airing = DateInterval(start: .now + 1, duration: 3600), mounted = mount(MediaCard(id: "1", title: "Fin de año", route: .station(id: "1"), airing: airing))
            defer { mounted.close() }
            let isLive = { mounted.elements.contains { $0.label == "\(L10n.live.text), Fin de año" } }
            #expect(await mounted.until(isLive))
            #expect(Date.now >= airing.start)
        }

        @Test("Al acabar, deja de decirlo")
        func stopsLive() async {
            let mounted = mount(MediaCard(id: "1", title: "Fin de año", route: .station(id: "1"), airing: DateInterval(start: .now - 60, end: .now + 1)))
            defer { mounted.close() }
            #expect(await mounted.until { mounted.elements.contains { $0.role == "AXButton" && $0.label == "Fin de año" } })
        }

        /// Con la imagen en memoria y sin saber nada de ella, que es como queda tras enseñar doscientas más.
        @Test("El reflejo nunca se calcula al pintar: llega después")
        func theBackdropComesLater() async throws {
            let artwork = ArtworkSpec(urlTemplate: "https://example.invalid/reflejo-\(UUID())/{w}x{h}.jpg", width: 1000, height: 1000, backgroundHex: "202020")
            let image = NSImage(size: CGSize(width: 400, height: 400), flipped: false) { rect in
                NSColor.orange.setFill()
                rect.fill()
                return true
            }
            let bitmap = NSImage(cgImage: try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil)), size: image.size)
            for scale in [1, 2] as [CGFloat] {
                let request = try #require(ArtworkRequest(artwork, size: CGSize(width: 240, height: 240), scale: scale))
                ArtworkPipeline.pipeline.cache.storeCachedImage(ImageContainer(image: bitmap), for: request.imageRequest(priority: .normal), caches: .memory)
            }
            let mounted = mount(MediaCard(id: "1", title: "Azotea", artwork: artwork, route: .album(id: "1", library: false)))
            defer { mounted.close() }
            mounted.window.contentView?.layoutSubtreeIfNeeded()
            #expect(CardBackdrops.backdrop(of: artwork) == nil)
            BodyCount.reset()
            #expect(await mounted.until { CardBackdrops.backdrop(of: artwork) != nil && (BodyCount.counts["CardReflection"] ?? 0) > 0 })
        }

        /// La misma carátula, ya vista a otro tamaño en otra tarjeta: de esa no se sabe ni el reflejo ni lo clara que es, y si
        /// la suya no llega se quedaría así.
        @Test("Una imagen de otra tarjeta no se enseña sin su reflejo ni su velo")
        func aBorrowedImageIsNotShownBare() async throws {
            // En este Mac y donde no escucha nadie: no llega nunca ni sale a la red.
            let artwork = ArtworkSpec(urlTemplate: "https://127.0.0.1:1/\(UUID())/{w}x{h}.jpg", width: 1000, height: 1000, backgroundHex: "202020")
            let red = NSImage(size: CGSize(width: 10, height: 10), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
            LastArtwork.shared.keep(red, of: artwork)
            func reds(_ view: some View) async throws -> Int {
                let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
                let mounted = Mounted(view.environment(root), size: CGSize(width: 240, height: 320))
                defer { mounted.close() }
                await mounted.settle()
                return try mounted.pixels().count { $0.red > 0.8 && $0.green < 0.4 }
            }
            let card = MediaCard(id: "1", title: "Azotea", artwork: artwork, route: .album(id: "1", library: false))
            #expect(try await reds(MediaCardView(card: card, side: 200)) > 500, "en una pequeña no hace falta nada más")
            #expect(try await reds(LargeCardView(card: card, size: CGSize(width: 240, height: 320))) == 0)
            withExtendedLifetime(red) {}
        }
    }

    @MainActor struct LargeCardAccessTests {
        @Test("VoiceOver dice que está en directo")
        func spokenLive() async {
            let card = MediaCard(id: "1", title: "Fin de año", route: .station(id: "1"), airing: DateInterval(start: .now - 3600, duration: 7200))
            let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            let mounted = Mounted(LargeCardView(card: card, size: CGSize(width: 240, height: 320)).environment(root), size: CGSize(width: 300, height: 400), isAccessible: true)
            defer { mounted.close() }
            await mounted.settle()
            #expect(mounted.elements.contains { $0.role == "AXButton" && $0.label == "\(L10n.live.text), Fin de año" })
        }

        @Test("VoiceOver dice el nombre aunque no esté escrito")
        func spoken() async {
            var card = MediaCard(id: "1", title: "Heavy Rotation", subtitle: "Los Faros y Hotel Norte", route: .playlist(id: "pl.pm-1", library: false), badge: "Hecho para ti")
            card.showsTitle = false
            let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            let mounted = Mounted(LargeCardView(card: card, size: CGSize(width: 240, height: 320)).environment(root), size: CGSize(width: 300, height: 400), isAccessible: true)
            defer { mounted.close() }
            await mounted.settle()
            #expect(mounted.elements.contains { $0.role == "AXButton" && $0.label == "Hecho para ti, Heavy Rotation, Los Faros y Hotel Norte" })
        }
    }
}
