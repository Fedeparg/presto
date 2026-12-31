import AppKit

/// Lo que saben pintar las carátulas generadas. El origen está arriba y el lado corto mide 1000.
struct Canvas {
    enum Lettering { case none, top, bottom }

    let context: CGContext
    let size: CGSize
    let palette: GeneratedArtwork.Palette
    /// Píxeles por punto. Las sombras no siguen la escala del lienzo: hay que aplicársela a mano.
    let scale: Double

    // MARK: Color

    private static func components(_ hex: String) -> [Double] {
        let value = Int(hex, radix: 16) ?? 0
        return [value >> 16 & 255, value >> 8 & 255, value & 255].map { Double($0) / 255 }
    }

    private static func color(_ hex: String, alpha: Double = 1) -> CGColor {
        let parts = components(hex)
        return CGColor(srgbRed: parts[0], green: parts[1], blue: parts[2], alpha: alpha)
    }

    /// El color que toca en `progress` (de 0 a 1) al ir pasando por todos.
    static func mix(_ colors: [String], _ progress: Double) -> String {
        let position = min(max(progress, 0), 1) * Double(colors.count - 1), index = min(Int(position), colors.count - 2)
        let from = components(colors[index]), to = components(colors[index + 1]), part = position - Double(index)
        return zip(from, to).map { String(format: "%02x", Int((($0 + ($1 - $0) * part) * 255).rounded())) }.joined()
    }

    // MARK: Formas

    func fill(_ rect: CGRect, _ hex: String, alpha: Double = 1) {
        context.setFillColor(Self.color(hex, alpha: alpha))
        context.fill(rect)
    }

    func capsule(_ rect: CGRect, _ hex: String, alpha: Double = 1) {
        context.setFillColor(Self.color(hex, alpha: alpha))
        context.addPath(CGPath(roundedRect: rect, cornerWidth: min(rect.width, rect.height) / 2, cornerHeight: min(rect.width, rect.height) / 2, transform: nil))
        context.fillPath()
    }

    func circle(_ center: CGPoint, _ radius: Double, _ hex: String, alpha: Double = 1) {
        context.setFillColor(Self.color(hex, alpha: alpha))
        context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    func ellipse(center: CGPoint, a: Double, b: Double, tilt: Double, width: Double, _ hex: String, alpha: Double) {
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: tilt)
        context.setStrokeColor(Self.color(hex, alpha: alpha))
        context.setLineWidth(width)
        context.strokeEllipse(in: CGRect(x: -a, y: -b, width: a * 2, height: b * 2))
        context.restoreGState()
    }

    func quarter(_ cell: CGRect, corner: Int, _ hex: String) {
        let center = CGPoint(x: corner % 2 == 0 ? cell.minX : cell.maxX, y: corner < 2 ? cell.minY : cell.maxY)
        context.saveGState()
        context.clip(to: cell)
        circle(center, cell.width, hex)
        context.restoreGState()
    }

    func petal(center: CGPoint, angle: Double, length: Double, width: Double, _ hex: String, alpha: Double) {
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: angle)
        context.setFillColor(Self.color(hex, alpha: alpha))
        context.fillEllipse(in: CGRect(x: 0, y: -width / 2, width: length, height: width))
        context.restoreGState()
    }

    func rotated(_ angle: Double, _ draw: () -> Void) {
        context.saveGState()
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.rotate(by: angle)
        context.translateBy(x: -size.width / 2, y: -size.height / 2)
        draw()
        context.restoreGState()
    }

    /// Una ola que llena hasta abajo.
    func wave(top: Double, amplitude: Double, length: Double, phase: Double, _ hex: String) {
        context.beginPath()
        context.move(to: CGPoint(x: 0, y: size.height))
        for x in stride(from: 0, through: size.width + 8, by: 8) {
            context.addLine(to: CGPoint(x: x, y: top + amplitude * sin(x / length * 2 * .pi + phase)))
        }
        context.addLine(to: CGPoint(x: size.width, y: size.height))
        context.closePath()
        context.setFillColor(Self.color(hex))
        context.fillPath()
    }

    /// Una sierra que llena hasta abajo.
    func ridge(base: Double, roughness: Double, _ hex: String, random: inout SeededGenerator) {
        let step = 110.0
        var points = [CGPoint(x: -step, y: base)]
        while points.last!.x < size.width + step {
            points.append(CGPoint(x: points.last!.x + step, y: base + random.next(in: -roughness...roughness * 0.4)))
        }
        context.beginPath()
        context.move(to: CGPoint(x: -step, y: size.height))
        context.addLine(to: points[0])
        for (previous, point) in zip(points, points.dropFirst()) {
            let middle = CGPoint(x: (previous.x + point.x) / 2, y: (previous.y + point.y) / 2)
            context.addQuadCurve(to: middle, control: previous)
        }
        context.addLine(to: CGPoint(x: size.width + step, y: size.height))
        context.closePath()
        context.setFillColor(Self.color(hex))
        context.fillPath()
    }

    // MARK: Degradados

    private func gradient(_ colors: [CGColor], _ locations: [Double]?) -> CGGradient {
        let places = locations ?? (0..<colors.count).map { Double($0) / Double(colors.count - 1) }
        return CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: places.map { CGFloat($0) })!
    }

    /// De arriba abajo, en todo el lienzo.
    func gradient(_ colors: [String], locations: [Double]) {
        context.drawLinearGradient(gradient(colors.map { Self.color($0) }, locations), start: .zero, end: CGPoint(x: 0, y: size.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    func radial(_ colors: [String], center: CGPoint, radius: Double) {
        context.drawRadialGradient(gradient(colors.map { Self.color($0) }, nil), startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: .drawsAfterEndLocation)
    }

    /// Una mancha de luz que se pierde hacia fuera.
    func glow(_ center: CGPoint, _ radius: Double, _ hex: String) {
        let stops = [0.95, 0.6, 0.22, 0].map { Self.color(hex, alpha: $0) }
        context.drawRadialGradient(gradient(stops, [0, 0.35, 0.7, 1]), startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    func sun(center: CGPoint, radius: Double, from top: String, to bottom: String) {
        context.saveGState()
        context.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        context.clip()
        context.drawLinearGradient(gradient([Self.color(top), Self.color(bottom)], nil), start: CGPoint(x: 0, y: center.y - radius), end: CGPoint(x: 0, y: center.y + radius), options: [])
        context.restoreGState()
    }

    // MARK: Personas y letras

    /// Busto de espaldas a la luz, con uno de cuatro peinados.
    func person(center: Double, bottom: Double, size: Double, hair: Int, _ hex: String, light: String) {
        context.saveGState()
        context.translateBy(x: center, y: bottom)
        context.scaleBy(x: size, y: size)
        let body = CGMutablePath()
        body.move(to: CGPoint(x: -330, y: 20))
        body.addCurve(to: CGPoint(x: -78, y: -262), control1: CGPoint(x: -320, y: -170), control2: CGPoint(x: -190, y: -222))
        body.addLine(to: CGPoint(x: -70, y: -340))
        body.addLine(to: CGPoint(x: 70, y: -340))
        body.addLine(to: CGPoint(x: 78, y: -262))
        body.addCurve(to: CGPoint(x: 330, y: 20), control1: CGPoint(x: 190, y: -222), control2: CGPoint(x: 320, y: -170))
        body.closeSubpath()
        let head = CGPath(ellipseIn: CGRect(x: -112, y: -590, width: 224, height: 282), transform: nil)
        let crown: CGPath = switch hair {
        // Melena.
        case 0: CGPath(roundedRect: CGRect(x: -158, y: -628, width: 316, height: 400), cornerWidth: 150, cornerHeight: 150, transform: nil)
        // Rizos.
        case 1: {
            let curls = CGMutablePath()
            for step in 0..<11 {
                let angle = Double.pi * (0.92 + Double(step) / 10 * 1.16)
                curls.addEllipse(in: CGRect(x: 128 * cos(angle) - 66, y: -480 + 128 * sin(angle) - 66, width: 132, height: 132))
            }
            return curls
        }()
        // Moño.
        case 2: {
            let bun = CGMutablePath()
            bun.addEllipse(in: CGRect(x: -64, y: -716, width: 128, height: 128))
            bun.addEllipse(in: CGRect(x: -126, y: -618, width: 252, height: 210))
            return bun
        }()
        // Sombrero.
        default: {
            let hat = CGMutablePath()
            hat.addEllipse(in: CGRect(x: -212, y: -560, width: 424, height: 62))
            hat.addRoundedRect(in: CGRect(x: -112, y: -668, width: 224, height: 140), cornerWidth: 54, cornerHeight: 54)
            return hat
        }()
        }
        // Todo a la vez en una sola capa, para que el borde de luz no marque cada pieza.
        context.setShadow(offset: .zero, blur: 26 * scale, color: Self.color(light, alpha: 0.75))
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setFillColor(Self.color(hex))
        for path in [body, head, crown] {
            context.addPath(path)
            context.fillPath()
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// Título y artista, encogidos lo que haga falta para no salirse.
    func text(_ title: String, artist: String, atTop: Bool, isInk: Bool, design: NSFontDescriptor.SystemDesign) {
        let margin = 64.0, width = size.width - margin * 2
        func attributes(_ points: Double, _ weight: NSFont.Weight, kern: Double) -> [NSAttributedString.Key: Any] {
            let base = NSFont.systemFont(ofSize: points, weight: weight)
            let font = base.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: points) } ?? base
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(isInk ? 0 : 0.35)
            shadow.shadowBlurRadius = 14 * scale
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineHeightMultiple = 0.88
            return [.font: font, .kern: kern, .foregroundColor: NSColor(cgColor: Self.color(isInk ? palette.background : palette.light)) ?? .white, .shadow: shadow, .paragraphStyle: paragraph]
        }
        var points = 128.0
        func measure(_ text: NSAttributedString) -> CGSize {
            text.boundingRect(with: CGSize(width: width, height: 900), options: [.usesLineFragmentOrigin]).size
        }
        var heading = NSAttributedString(string: title, attributes: attributes(points, .heavy, kern: -2))
        // Que ninguna palabra se parta y que no pase de dos líneas.
        while points > 60, title.split(separator: " ").contains(where: { NSAttributedString(string: String($0), attributes: attributes(points, .heavy, kern: -2)).size().width > width }) || measure(heading).height > points * 2.3 {
            points -= 6
            heading = NSAttributedString(string: title, attributes: attributes(points, .heavy, kern: -2))
        }
        let caption = NSAttributedString(string: artist.uppercased(), attributes: attributes(34, .semibold, kern: 5))
        let headingHeight = measure(heading).height, captionHeight = measure(caption).height
        let top = atTop ? margin - 8 : size.height - margin - headingHeight - captionHeight - 8
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        heading.draw(with: CGRect(x: margin, y: top, width: width, height: headingHeight + 20), options: [.usesLineFragmentOrigin])
        caption.draw(with: CGRect(x: margin + 4, y: top + headingHeight + 12, width: width, height: captionHeight + 10), options: [.usesLineFragmentOrigin])
        NSGraphicsContext.restoreGraphicsState()
    }
}
