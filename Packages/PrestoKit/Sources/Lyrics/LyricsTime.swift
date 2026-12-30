/// Tiempos del TTML de Apple Music, en milisegundos enteros.
enum LyricsTime {
    /// Admite los cuatro formatos vistos: `9.147`, `1:25.193`, `5.293s` y `00:00:03.412`.
    /// Devuelve `nil` si el texto tiene cualquier otra forma o no cabe en 32 bits (49 días).
    ///
    /// Trabaja con enteros de principio a fin: pasar por `Double` y truncar puede perder un
    /// milisegundo. La cuarta cifra decimal redondea; las siguientes se ignoran.
    /// Los minutos y segundos de 60 o más se aceptan y se suman: es preferible a perder la línea.
    static func milliseconds(_ text: String) -> UInt32? {
        var total: UInt64 = 0
        var field: UInt64 = 0
        var digits = 0
        var colons = 0
        var fraction: UInt64 = 0
        var fractionDigits = 0
        var inFraction = false
        var hasSuffix = false

        for byte in text.utf8 {
            guard !hasSuffix else { return nil }
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                let digit = UInt64(byte - UInt8(ascii: "0"))
                if inFraction {
                    fractionDigits += 1
                    if fractionDigits <= 3 {
                        fraction = fraction * 10 + digit
                    } else if fractionDigits == 4, digit >= 5 {
                        fraction += 1
                    }
                } else {
                    digits += 1
                    field = field * 10 + digit
                    guard field <= UInt32.max else { return nil }
                }
            case UInt8(ascii: ":"):
                guard digits > 0, !inFraction, colons < 2 else { return nil }
                total = (total + field) * 60
                field = 0
                digits = 0
                colons += 1
            case UInt8(ascii: "."):
                guard digits > 0, !inFraction else { return nil }
                inFraction = true
            case UInt8(ascii: "s"):
                guard digits > 0, colons == 0 else { return nil }
                hasSuffix = true
            default:
                return nil
            }
        }
        guard digits > 0, !inFraction || fractionDigits > 0 else { return nil }
        if fractionDigits == 1 { fraction *= 100 }
        if fractionDigits == 2 { fraction *= 10 }
        return UInt32(exactly: (total + field) * 1000 + fraction)
    }
}
