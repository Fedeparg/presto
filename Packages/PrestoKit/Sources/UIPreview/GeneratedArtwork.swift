import AppKit
import PrestoUI

/// Carátulas dibujadas en el propio Mac, para que en las capturas públicas no salga ninguna imagen
/// de terceros. Se encienden con `PRESTO_PREVIEW_ARTWORK=generated`.
///
/// Cada una sale de su número: la misma carátula es siempre igual, a cualquier tamaño. La interfaz
/// las pide como las de verdad, por una dirección web, y `GeneratedArtworkProtocol` las contesta sin
/// tocar la red.
enum GeneratedArtwork {
    static let isOn = ProcessInfo.processInfo.environment["PRESTO_PREVIEW_ARTWORK"] == "generated"
    /// `.invalid` está reservado: no puede existir en Internet.
    static let host = "artwork.presto.invalid"

    enum Subject: Equatable {
        /// Portada de un disco de `Showcase.albums`; por encima, vuelve a empezar con otros colores.
        case cover(Int)
        /// Foto de un artista, cuadrada o apaisada según lo que se pida.
        case portrait(Int)
        /// Portada de una mezcla o una playlist.
        case mix(Int)
        /// Lisa, del 0 (negra) al 100 (blanca): los dos extremos con los que se mira si algo se lee encima.
        case blank(Int)

        var path: String {
            switch self {
            case .cover(let number): "cover/\(number)"
            case .portrait(let number): "portrait/\(number)"
            case .mix(let number): "mix/\(number)"
            case .blank(let number): "blank/\(number)"
            }
        }

        init?(kind: String, number: String) {
            guard let number = Int(number), number >= 0 else { return nil }
            switch kind {
            case "cover": self = .cover(number)
            case "portrait": self = .portrait(number)
            case "mix": self = .mix(number)
            case "blank": self = .blank(number)
            default: return nil
            }
        }
    }

    /// `sr` en la plantilla: la imagen llega ya con la forma del hueco, también las apaisadas.
    static func spec(_ subject: Subject) -> ArtworkSpec {
        ArtworkSpec(urlTemplate: "https://\(host)/\(subject.path)/{w}x{h}sr.{f}", width: 3000, height: 3000, backgroundHex: palette(of: subject).background)
    }

    /// Lo que pide una dirección hecha por `spec`. `nil` si no es suya.
    static func request(_ url: URL) -> (subject: Subject, size: CGSize)? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard url.host() == host, parts.count == 3, let subject = Subject(kind: parts[0], number: parts[1]) else { return nil }
        let sides = parts[2].split(separator: "x").prefix(2).compactMap { Int($0.prefix { $0.isNumber }) }
        guard sides.count == 2, sides.allSatisfy({ (1...6000).contains($0) }) else { return nil }
        return (subject, CGSize(width: sides[0], height: sides[1]))
    }

    static func png(_ subject: Subject, size: CGSize) -> Data? {
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        // Se dibuja con el origen arriba y el lado corto de 1000 puntos.
        let scale = min(size.width, size.height) / 1000
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: scale, y: -scale)
        let canvas = Canvas(context: context, size: CGSize(width: size.width / scale, height: size.height / scale), palette: palette(of: subject), scale: scale)
        switch subject {
        case .cover(let number): drawCover(number, on: canvas)
        case .portrait(let number): drawPortrait(number, on: canvas)
        case .mix(let number): drawMix(number, on: canvas)
        case .blank: canvas.fill(CGRect(origin: .zero, size: canvas.size), canvas.palette.background)
        }
        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    // MARK: Colores

    struct Palette: Equatable {
        /// Del más oscuro al más claro; los dos de en medio son los vivos.
        var background: String, deep: String, vivid: String, warm: String, light: String
    }

    static let palettes: [Palette] = [
        Palette(background: "1b1440", deep: "4a2a8c", vivid: "ff6b5e", warm: "ffb347", light: "fff1d6"),
        Palette(background: "06283d", deep: "136f8a", vivid: "2ec4b6", warm: "ffd166", light: "f1faee"),
        Palette(background: "3b0d2c", deep: "8e1f5a", vivid: "f72585", warm: "ff9e6d", light: "ffe5ec"),
        Palette(background: "102a1e", deep: "2d6a4f", vivid: "74c69d", warm: "f4d35e", light: "f3f9e8"),
        Palette(background: "2b1608", deep: "9a3412", vivid: "f97316", warm: "fcd34d", light: "fff7e6"),
        Palette(background: "0d1b4c", deep: "2a4bd7", vivid: "5fa8ff", warm: "ff8fa3", light: "eef4ff"),
        Palette(background: "2a1a1f", deep: "6d3b47", vivid: "e5989b", warm: "ffcdb2", light: "fff4ec"),
        Palette(background: "151518", deep: "3f3f4a", vivid: "e63946", warm: "f1c40f", light: "f5f5f2"),
        Palette(background: "12313a", deep: "2c7a7b", vivid: "f9844a", warm: "f9c74f", light: "fdf6e3"),
        Palette(background: "23104d", deep: "5b2bb5", vivid: "38d9f0", warm: "ff70d2", light: "f3ecff"),
    ]

    static func palette(of subject: Subject) -> Palette {
        switch subject {
        case .cover(let number):
            let count = Showcase.albums.count
            return palettes[(Showcase.albums[number % count].palette + number / count * 3) % palettes.count]
        case .portrait(let number): return palettes[number * 3 % palettes.count]
        case .mix(let number): return palettes[(number * 7 + 2) % palettes.count]
        case .blank(let number):
            let channel = String(min(number, 100) * 255 / 100, radix: 16), gray = String(repeating: channel.count == 1 ? "0" + channel : channel, count: 3)
            return Palette(background: gray, deep: gray, vivid: gray, warm: gray, light: gray)
        }
    }

    // MARK: Portadas

    enum Style: Int, CaseIterable { case sunset, orbits, waves, quarters, hills, stripes, glow, dots, bloom, skyline, arcs, ripples }

    private static func drawCover(_ number: Int, on canvas: Canvas) {
        let album = Showcase.albums[number % Showcase.albums.count]
        var random = SeededGenerator(seed: UInt64(number) &* 7919 &+ 17)
        draw(album.style, on: canvas, random: &random)
        switch album.lettering {
        case .none: break
        case .top, .bottom:
            // Sobre fondo claro, letra oscura.
            let isInk = album.lettering == .top && [.waves, .arcs, .bloom].contains(album.style)
            canvas.text(album.title, artist: album.artistName, atTop: album.lettering == .top, isInk: isInk, design: album.design)
        }
    }

    private static func drawMix(_ number: Int, on canvas: Canvas) {
        var random = SeededGenerator(seed: UInt64(number) &* 104_729 &+ 5)
        draw([.glow, .arcs, .waves, .ripples, .dots][number % 5], on: canvas, random: &random)
    }

    private static func draw(_ style: Style, on canvas: Canvas, random: inout SeededGenerator) {
        let palette = canvas.palette, width = canvas.size.width, height = canvas.size.height
        switch style {
        case .sunset:
            canvas.gradient([palette.background, palette.deep, palette.vivid], locations: [0, 0.45, 0.78])
            let center = CGPoint(x: width / 2, y: height * 0.52)
            canvas.sun(center: center, radius: 270, from: palette.warm, to: palette.vivid)
            // El mar, con el reflejo en tiras.
            canvas.fill(CGRect(x: 0, y: height * 0.66, width: width, height: height), palette.background)
            for row in 0..<9 {
                let progress = Double(row) / 9, length = 420 * (1 - progress) + random.next(in: 20...120)
                canvas.capsule(CGRect(x: width / 2 - length / 2 + random.next(in: -30...30), y: height * 0.69 + Double(row) * 32, width: length, height: 9), palette.warm, alpha: 0.85 - progress * 0.7)
            }
        case .orbits:
            canvas.radial([palette.deep, palette.background], center: CGPoint(x: width * 0.5, y: height * 0.55), radius: 780)
            for _ in 0..<90 {
                canvas.circle(CGPoint(x: random.next(in: 0...width), y: random.next(in: 0...height)), random.next(in: 1...3.4), palette.light, alpha: random.next(in: 0.25...0.9))
            }
            let center = CGPoint(x: width / 2, y: height * 0.55)
            canvas.sun(center: center, radius: 120, from: palette.warm, to: palette.vivid)
            for ring in 1...4 {
                let a = 120 + Double(ring) * 85, b = a * 0.34, angle = random.next(in: 0...(2 * Double.pi))
                canvas.ellipse(center: center, a: a, b: b, tilt: -0.38, width: 3, palette.light, alpha: 0.5)
                let planet = CGPoint(x: center.x + a * cos(angle) * cos(-0.38) - b * sin(angle) * sin(-0.38), y: center.y + a * cos(angle) * sin(-0.38) + b * sin(angle) * cos(-0.38))
                canvas.circle(planet, 14 + Double(ring) * 6, [palette.warm, palette.vivid, palette.light, palette.vivid][ring - 1])
            }
        case .waves:
            canvas.gradient([palette.light, palette.warm], locations: [0, 1])
            let colors = [palette.warm, palette.vivid, palette.deep, palette.background]
            for layer in 0..<8 {
                let mixed = Canvas.mix(colors, Double(layer) / 7)
                canvas.wave(top: height * (0.3 + Double(layer) * 0.09), amplitude: random.next(in: 26...58), length: random.next(in: 420...900), phase: random.next(in: 0...6.28), mixed)
            }
        case .quarters:
            canvas.fill(CGRect(origin: .zero, size: canvas.size), palette.light)
            let side = 250.0, colors = [palette.background, palette.deep, palette.vivid, palette.warm]
            for row in 0..<Int((height / side).rounded(.up)) {
                for column in 0..<Int((width / side).rounded(.up)) {
                    let cell = CGRect(x: Double(column) * side, y: Double(row) * side, width: side, height: side)
                    let first = random.index(4), second = (first + 1 + random.index(3)) % 4
                    canvas.fill(cell, random.index(5) == 0 ? palette.light : colors[first])
                    canvas.quarter(cell, corner: random.index(4), colors[second])
                }
            }
        case .hills:
            canvas.gradient([palette.deep, palette.vivid, palette.warm], locations: [0, 0.4, 0.75])
            canvas.circle(CGPoint(x: width * 0.8, y: height * 0.37), 84, palette.light, alpha: 0.95)
            for layer in 0..<5 {
                canvas.ridge(base: height * (0.5 + Double(layer) * 0.11), roughness: 120 - Double(layer) * 12, Canvas.mix([palette.vivid, palette.deep, palette.background], Double(layer) / 4), random: &random)
            }
        case .stripes:
            canvas.fill(CGRect(origin: .zero, size: canvas.size), palette.background)
            let colors = [palette.deep, palette.vivid, palette.warm, palette.light]
            canvas.rotated(-0.5) {
                for band in 0..<9 {
                    let mixed = Canvas.mix(colors, Double(band) / 8)
                    canvas.fill(CGRect(x: -width, y: height * 0.18 + Double(band) * 74, width: width * 3, height: 74 - Double(band) * 6), mixed)
                }
            }
        case .glow:
            canvas.fill(CGRect(origin: .zero, size: canvas.size), palette.deep)
            for color in [palette.vivid, palette.background, palette.warm, palette.vivid, palette.deep, palette.warm] {
                canvas.glow(CGPoint(x: random.next(in: 0...width), y: random.next(in: 0...height)), random.next(in: 420...720), color)
            }
        case .dots:
            canvas.gradient([palette.background, palette.deep], locations: [0, 1])
            let step = 1000.0 / 16
            for row in 0...Int(height / step) {
                for column in 0...Int(width / step) {
                    let point = CGPoint(x: (Double(column) + 0.5) * step, y: (Double(row) + 0.5) * step)
                    let distance = hypot(point.x - width * 0.62, point.y - height * 0.42) / 760
                    let radius = step * 0.52 * max(0.06, 1 - distance)
                    canvas.circle(point, radius, Canvas.mix([palette.warm, palette.vivid, palette.deep], min(1, distance * 1.15)))
                }
            }
        case .bloom:
            canvas.radial([palette.light, palette.warm], center: CGPoint(x: width / 2, y: height * 0.46), radius: 760)
            let center = CGPoint(x: width / 2, y: height * 0.46)
            // Desde margaritas de muchos pétalos finos hasta flores de cinco anchos.
            let outer = [5, 7, 9, 16, 22][random.index(5)], breadth = min(0.62, 3.4 / Double(outer)), turn = random.next(in: 0...1)
            for (ring, color) in [palette.deep, palette.vivid, palette.warm].enumerated() {
                let petals = max(5, outer - ring * 2), length = 400.0 - Double(ring) * 110
                for petal in 0..<petals {
                    canvas.petal(center: center, angle: (Double(petal) + Double(ring) * 0.5 + turn) / Double(petals) * 2 * .pi, length: length, width: length * breadth, color, alpha: 0.82)
                }
            }
            canvas.circle(center, 62, palette.background)
        case .skyline:
            canvas.gradient([palette.background, palette.deep, palette.vivid], locations: [0, 0.55, 1])
            canvas.circle(CGPoint(x: width * 0.3, y: height * 0.36), 130, palette.warm)
            for layer in 0..<2 {
                var x = -20.0
                while x < width {
                    let towerWidth = random.next(in: 70...150), top = height * (layer == 0 ? random.next(in: 0.42...0.66) : random.next(in: 0.58...0.8))
                    canvas.fill(CGRect(x: x, y: top, width: towerWidth, height: height - top), layer == 0 ? Canvas.mix([palette.deep, palette.background], 0.45) : palette.background)
                    if layer == 1 {
                        for windowY in stride(from: top + 24, to: height - 20, by: 42) {
                            for windowX in stride(from: x + 16, to: x + towerWidth - 26, by: 34) where random.index(3) > 0 {
                                canvas.fill(CGRect(x: windowX, y: windowY, width: 15, height: 21), palette.warm, alpha: random.next(in: 0.35...1))
                            }
                        }
                    }
                    x += towerWidth + random.next(in: 0...16)
                }
            }
        case .arcs:
            canvas.fill(CGRect(origin: .zero, size: canvas.size), palette.light)
            let corner = random.index(2) == 0 ? CGPoint(x: width * 0.1, y: height) : CGPoint(x: width * 0.9, y: height)
            for (index, color) in [palette.background, palette.deep, palette.vivid, palette.warm, palette.light, palette.vivid, palette.deep].enumerated() {
                canvas.circle(corner, 860 - Double(index) * 112, color)
            }
        case .ripples:
            canvas.gradient([palette.deep, palette.background], locations: [0, 1])
            for center in [CGPoint(x: width * 0.36, y: height * 0.42), CGPoint(x: width * 0.66, y: height * 0.6)] {
                for ring in 1...15 {
                    canvas.ellipse(center: center, a: Double(ring) * 46, b: Double(ring) * 46, tilt: 0, width: 13, ring % 3 == 0 ? palette.warm : palette.vivid, alpha: 0.8 - Double(ring) * 0.045)
                }
            }
        }
    }

    // MARK: Artistas

    /// Siluetas a contraluz: una persona o, para los grupos, varias.
    private static func drawPortrait(_ number: Int, on canvas: Canvas) {
        var random = SeededGenerator(seed: UInt64(number) &* 6151 &+ 31)
        let palette = canvas.palette, width = canvas.size.width, height = canvas.size.height
        let isWide = width > height * 1.3
        canvas.gradient([palette.deep, palette.vivid, palette.warm], locations: [0, 0.55, 1])
        let people = Showcase.artists[number % Showcase.artists.count].people
        let light = CGPoint(x: width * (people == 1 && isWide ? 0.64 : 0.5), y: height * 0.44)
        canvas.glow(light, isWide ? 900 : 620, palette.light)
        canvas.sun(center: light, radius: isWide ? 340 : 330, from: palette.light, to: palette.warm)
        if isWide {
            for layer in 0..<3 {
                canvas.ridge(base: height * (0.62 + Double(layer) * 0.12), roughness: 90, Canvas.mix([palette.vivid, palette.deep, palette.background], Double(layer) / 2 * 0.8 + 0.1), random: &random)
            }
        }
        let spacing = isWide ? 250.0 : 235.0
        // De fuera a dentro: quien está en el centro tapa a los demás.
        let places = (0..<people).sorted { abs(Double($0) - Double(people - 1) / 2) > abs(Double($1) - Double(people - 1) / 2) }
        for place in places {
            let offset = Double(place) - Double(people - 1) / 2
            let size = (people == 1 ? 1 : 0.74) * (isWide ? 0.72 : 1) * random.next(in: 0.95...1.05)
            canvas.person(
                center: light.x + offset * spacing, bottom: height, size: size, hair: random.index(4),
                Canvas.mix([palette.background, palette.deep], abs(offset) * 0.22), light: palette.warm
            )
        }
    }
}

/// Números al azar que salen siempre iguales con la misma semilla.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    mutating func next(in range: ClosedRange<Double>) -> Double { Double.random(in: range, using: &self) }
    mutating func index(_ count: Int) -> Int { Int.random(in: 0..<count, using: &self) }
}
