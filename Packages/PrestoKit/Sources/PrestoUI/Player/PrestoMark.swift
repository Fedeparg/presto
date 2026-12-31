import SwiftUI

/// El símbolo del icono de Presto, de un solo color: las dos semicorcheas con sus dos cuñas detrás. Sale de
/// `design/icono/plantilla.svg`, que lo dibuja en una rejilla de 180.
struct PrestoMark: Shape {
    /// La caja del dibujo en esa rejilla.
    private static let box = CGRect(x: 14, y: 10, width: 152, height: 160)
    /// Ancho entre alto.
    static let ratio = box.width / box.height

    /// Una curva: dos puntos de control y el final. Una recta repite el final.
    private typealias Step = (CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)

    private struct Outline {
        let start: CGPoint
        let steps: [Step]
    }

    private static func line(_ x: CGFloat, _ y: CGFloat) -> Step { (x, y, x, y, x, y) }

    private static let outlines: [Outline] = [
        // La cuña de arriba.
        Outline(start: CGPoint(x: 16.1, y: 23.6), steps: [
            (14.7, 23.5, 13.7, 22.1, 14.1, 20.7), line(14.8, 17.8), (15, 16.8, 15.9, 16.1, 16.9, 16), line(71.1, 10.4),
            (72.8, 10.2, 74.1, 11.7, 73.7, 13.3), line(70.1, 27.5), (69.9, 28.7, 68.8, 29.4, 67.6, 29.3),
        ]),
        // La de abajo.
        Outline(start: CGPoint(x: 18.1, y: 63.6), steps: [
            (16.7, 63.4, 15.7, 62, 16.1, 60.6), line(16.8, 57.6), (17.1, 56.6, 17.9, 55.9, 18.8, 55.8), line(61.1, 50.3),
            (62.8, 50.1, 64.1, 51.6, 63.7, 53.2), line(60.2, 67.3), (59.9, 68.5, 58.8, 69.2, 57.6, 69.1),
        ]),
        // La plica y las dos barras, por fuera.
        Outline(start: CGPoint(x: 50.9, y: 147.9), steps: [
            line(84.7, 12.4), (85, 11, 86.3, 10, 87.8, 10), line(142.1, 10), (157.6, 10, 169, 24.6, 165.3, 39.7),
            line(163.5, 46.9), (160.2, 60.1, 148.3, 69.4, 134.7, 69.4), line(90.3, 69.4), (89.7, 69.4, 89.3, 69.7, 89.1, 70.3),
            line(69.8, 147.9),
        ]),
        // El hueco de la «P».
        Outline(start: CGPoint(x: 100.2, y: 29.5), steps: [
            (99.7, 29.5, 99.2, 29.9, 99.1, 30.4), line(94.6, 48.4), (94.4, 49.1, 95, 49.8, 95.7, 49.8), line(135.3, 49.8),
            (140, 49.8, 144, 46.7, 145.1, 42.1), line(145.8, 39.7), (147, 34.5, 143.1, 29.5, 137.8, 29.5),
        ]),
        // La cabeza de la nota.
        Outline(start: CGPoint(x: 69.4, y: 138), steps: [
            (73.4, 149, 64.5, 162.3, 49.6, 167.7), (34.7, 173.1, 19.4, 168.6, 15.5, 157.7), (11.5, 146.7, 20.3, 133.4, 35.2, 128), (50.1, 122.6, 65.4, 127.1, 69.4, 138),
        ]),
    ]

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / Self.box.width, rect.height / Self.box.height)
        func place(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.midX + (x - Self.box.midX) * scale, y: rect.midY + (y - Self.box.midY) * scale) }
        return Path { path in
            for outline in Self.outlines {
                path.move(to: place(outline.start.x, outline.start.y))
                for step in outline.steps { path.addCurve(to: place(step.4, step.5), control1: place(step.0, step.1), control2: place(step.2, step.3)) }
                path.closeSubpath()
            }
        }
    }
}
