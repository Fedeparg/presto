import Foundation

/// Claves de texto para ordenar y buscar en la biblioteca.
///
/// Se calculan al guardar y se escriben en la base de datos: así ordenar es recorrer un índice
/// de bytes, sin comparaciones que dependan del idioma. Si cambian estas reglas hay que volver
/// a calcular lo guardado con una migración.
enum TextKey {
    // MARK: Ordenar

    /// Solo artículos determinados. «A», «un» y «una» se quedan: en español «a» es también
    /// preposición («A Dios le pido» va en la A).
    private static let articles: Set<Substring> = ["the", "el", "la", "los", "las"]

    /// Si un artículo de los que se quitan empieza por esto: «th» es el principio de «The Weeknd».
    static func isStartOfArticle(_ term: String) -> Bool { articles.contains { $0.hasPrefix(term) } }

    /// Marca de la ñ mientras se quitan los acentos: del área de uso privado, no sale en ningún título.
    private static let enye: Character = "\u{E000}"

    /// La clave de lo que no tiene letras ni números.
    static let empty = "|"

    /// Clave para ordenar un título o un nombre:
    /// - sin mayúsculas, acentos ni signos, y sin el artículo inicial («The Beatles» → `beatles`);
    /// - la ñ va detrás de la n, como en español (`n~`);
    /// - los números se comparan por su valor: cada uno lleva delante cuántas cifras tiene (`Vol. 2` < `Vol. 10`);
    /// - lo que no empieza por una letra latina va detrás de la Z (`{`), y lo vacío, al final (`|`).
    ///
    /// Para buscar por el principio del título se conserva el artículo: quien escribe «la» no
    /// espera que se le quite.
    static func sort(_ text: String, strippingArticle: Bool = true) -> String {
        var source = text
        if !isASCII(text) {
            source = text.precomposedStringWithCanonicalMapping
                .replacingOccurrences(of: "ñ", with: String(enye)).replacingOccurrences(of: "Ñ", with: String(enye))
        }
        let words = words(in: folded(source))
        let start = strippingArticle && words.count > 1 && articles.contains(Substring(words[0].joined())) ? 1 : 0
        var key = ""
        for word in words[start...] {
            if !key.isEmpty { key += " " }
            for part in word { append(part, to: &key) }
        }
        guard let first = key.utf8.first else { return empty }
        return isLatinLetter(first) ? key : "{" + key
    }

    private static func append(_ part: Substring, to key: inout String) {
        var rest = part
        while let character = rest.first {
            if character == enye {
                key += "n~"
                rest.removeFirst()
            } else if isDigit(character) {
                let digits = rest.prefix(while: isDigit)
                let value = digits.drop { $0 == "0" }
                key += String(min(value.count, 9)) + value
                rest = rest[digits.endIndex...]
            } else {
                key.append(character)
                rest.removeFirst()
            }
        }
    }

    private static func isDigit(_ character: Character) -> Bool { character >= "0" && character <= "9" }

    private static func isLatinLetter(_ byte: UInt8) -> Bool { byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z") }

    /// Letra del índice lateral a partir del primer carácter de una clave de `sort`: `A`…`Z` o `#`.
    static func section(firstCharacter: String) -> String {
        guard let byte = firstCharacter.utf8.first, isLatinLetter(byte) else { return "#" }
        return firstCharacter.uppercased()
    }

    // MARK: Buscar

    /// Texto que se indexa: las palabras sin mayúsculas ni acentos.
    /// - Una palabra con signos dentro se guarda partida y entera, para encontrar «AC/DC» con `acdc` y
    ///   «L'amour» con `amour`.
    /// - En japonés y en chino no hay espacios entre palabras: cada carácter va suelto, para encontrar
    ///   «夜に駆ける» con `駆ける`.
    /// - Una palabra que es solo de signos se guarda en clave: «÷» y «!!!» son títulos.
    static func searchable(_ text: String) -> String {
        folded(text).split(whereSeparator: \.isWhitespace).map { word in
            let parts = parts(of: word)
            if parts.isEmpty { return signs(word) }
            let separated = parts.map(spaced).joined(separator: " ")
            return parts.count > 1 && !parts.contains { $0.contains(where: isUnspaced) } ? separated + " " + parts.joined() : separated
        }.joined(separator: " ")
    }

    /// Términos de lo que ha escrito el usuario. Cada uno es una palabra o, en japonés y en chino, varios
    /// caracteres separados por espacios que tienen que ir seguidos. Solo contienen letras y cifras, así
    /// que se pueden poner entre comillas en una consulta de FTS5 sin escapar nada.
    ///
    /// Los signos sueltos solo cuentan si no hay nada más: quien escribe «simon & garfunkel» no
    /// espera que se le exija el «&».
    static func searchTerms(_ text: String) -> [String] {
        let words = folded(text).split(whereSeparator: \.isWhitespace)
        let terms = words.flatMap { parts(of: $0).map(spaced) }
        return terms.isEmpty ? words.map(signs) : terms
    }

    /// Si es de los que se escriben sin espacios entre palabras: ideogramas y kana.
    private static func isUnspaced(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value, scalar >= 0x3005 else { return false }
        return switch scalar {
        case 0x3005...0x3007, 0x3040...0x30FF, 0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF: true
        default: false
        }
    }

    /// Un trozo de palabra con un espacio alrededor de cada carácter de esos.
    private static func spaced(_ part: Substring) -> String {
        guard part.contains(where: isUnspaced) else { return String(part) }
        var result = "", wasUnspaced = true
        for character in part {
            let isUnspaced = isUnspaced(character)
            if !result.isEmpty, isUnspaced || wasUnspaced { result += " " }
            result.append(character)
            wasUnspaced = isUnspaced
        }
        return result
    }

    /// Una palabra de signos, en letras y cifras: SQLite no indexa los signos. Lleva delante una marca del
    /// área de uso privado para no confundirse con ninguna otra, y seis cifras por signo para que
    /// los primeros sigan siendo el principio.
    private static func signs(_ word: Substring) -> String {
        word.unicodeScalars.reduce(into: "\u{E001}") { key, scalar in
            let hexadecimal = String(scalar.value, radix: 16)
            key += String(repeating: "0", count: 6 - hexadecimal.count) + hexadecimal
        }
    }

    // MARK: Piezas

    private static func isASCII(_ text: String) -> Bool { text.utf8.allSatisfy { $0 < 0x80 } }

    /// Letras que Unicode no considera «letra más acento» y `folding` deja como están.
    private static let special: [Character: String] = [
        "ø": "o", "æ": "ae", "œ": "oe", "ß": "ss", "ł": "l", "đ": "d", "ð": "d", "þ": "th", "ı": "i",
    ]

    private static func folded(_ text: String) -> String {
        // La mayoría de los títulos son ASCII y se ahorran el paso caro por Foundation.
        if isASCII(text) { return text.lowercased() }
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        guard folded.contains(where: { special[$0] != nil }) else { return folded }
        return folded.reduce(into: "") { $0 += special[$1] ?? String($1) }
    }

    /// Palabras separadas por espacios; cada una, en los trozos que dejan los signos que lleva dentro.
    private static func words(in text: String) -> [[Substring]] {
        text.split(whereSeparator: \.isWhitespace).compactMap { word in
            let parts = parts(of: word)
            return parts.isEmpty ? nil : parts
        }
    }

    private static func parts(of word: Substring) -> [Substring] {
        word.split { !($0.isLetter || $0.isNumber || $0 == enye) }
    }
}
