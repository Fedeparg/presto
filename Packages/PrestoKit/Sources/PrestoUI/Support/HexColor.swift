import SwiftUI

/// Color en hexadecimal tal como lo da la API: seis cifras, con o sin almohadilla.
struct HexColor: Hashable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    init(red: Double, green: Double, blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }

    /// El que acaba siendo un color del sistema, que cambia con el modo y con los ajustes.
    init(_ color: Color, in environment: EnvironmentValues) {
        let resolved = color.resolve(in: environment)
        self.init(red: Double(resolved.red), green: Double(resolved.green), blue: Double(resolved.blue))
    }

    init?(_ hex: String?) {
        guard var digits = hex?[...] else { return nil }
        if digits.first == "#" { digits = digits.dropFirst() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
        red = Double(value >> 16 & 0xFF) / 255
        green = Double(value >> 8 & 0xFF) / 255
        blue = Double(value & 0xFF) / 255
    }

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    /// Si el texto encima debe ser oscuro.
    var isLight: Bool { 0.299 * red + 0.587 * green + 0.114 * blue > 0.62 }
}
