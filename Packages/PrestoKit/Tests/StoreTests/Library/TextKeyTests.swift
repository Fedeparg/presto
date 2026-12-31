import Testing
@testable import Store

@Suite struct TextKeyTests {
    /// Cada lista ya está en el orden que se espera.
    @Test(arguments: [
        // Mayúsculas y acentos no cuentan; los artículos determinados iniciales tampoco.
        ["Ábaco", "abadía", "The Beatles", "bebé", "Cánticos", "canto", "El Canto del Loco", "ZZ Top"],
        // La ñ, detrás de la n.
        ["Ana", "Anzuelo", "Año", "Aopa"],
        ["Nube", "Nz", "Ñandú", "Oca"],
        // «A», «un» y «una» no son artículos que se quiten.
        ["A Dios le pido", "Adiós", "Dios", "Un beso", "Una"],
        // Los signos no cuentan y los números van por su valor.
        ["¿Dónde?", "(Dos)", "'Tres'", "Vol. 2", "Vol. 10", "Vol. 010 bis"],
        // Números, otros alfabetos y vacíos, detrás de la Z.
        ["zeta", "2 Unlimited", "21", "The 1975", "Кино", "宇多田ヒカル", "", "…"],
        ["Ærø", "Aes", "Björk", "Bjørk B", "Łona", "Lona 2"],
    ])
    func order(_ expected: [String]) {
        let keys = expected.map { TextKey.sort($0) }
        #expect(keys == keys.sorted(), "\(keys)")
    }

    @Test func sameKeyForEquivalentTexts() {
        #expect(TextKey.sort("CANCIÓN") == TextKey.sort("cancion"))
        #expect(TextKey.sort("Los Planetas") == TextKey.sort("planetas"))
        // La misma letra compuesta y descompuesta.
        #expect(TextKey.sort("man\u{303}ana") == TextKey.sort("ma\u{F1}ana"))
        #expect(TextKey.sort("AC/DC") == "acdc")
        #expect(TextKey.sort("The The") == "the")
        #expect(TextKey.sort("El") == "el")
        #expect(TextKey.sort("The Beatles", strippingArticle: false) == "the beatles")
    }

    @Test func sections() {
        func letter(_ text: String) -> String { TextKey.section(firstCharacter: String(TextKey.sort(text).prefix(1))) }
        #expect(letter("The Beatles") == "B")
        #expect(letter("Ñu") == "N")
        #expect(letter("Élan") == "E")
        #expect(letter("1999") == "#")
        #expect(letter("") == "#")
        #expect(letter("Кино") == "#")
    }

    @Test func searchWords() {
        #expect(TextKey.searchable("Canción  del Mar") == "cancion del mar")
        #expect(TextKey.searchable("AC/DC") == "ac dc acdc")
        #expect(TextKey.searchable("L’amour") == "l amour lamour")
        #expect(TextKey.searchable("¡Ñu!") == "nu")
        #expect(TextKey.searchTerms("  Don't \"stop\" * ") == ["don", "t", "stop"])
        #expect(TextKey.searchable("") == "" && TextKey.searchTerms("  ") == [])
    }

    /// Un título de signos se puede buscar, pero junto a otras palabras no estorban.
    @Test func signs() {
        #expect(TextKey.searchable("÷") == "\u{E001}0000f7")
        #expect(TextKey.searchable("!!! (Deluxe)") == "\u{E001}000021000021000021 deluxe")
        #expect(TextKey.searchTerms("!!") == ["\u{E001}000021000021"])
        #expect(TextKey.searchTerms("Simon & Garfunkel") == ["simon", "garfunkel"])
        // Nada de lo que se escriba llega como sintaxis: solo la marca, letras y cifras.
        #expect(TextKey.searchTerms("\"*:()^-").allSatisfy { $0.dropFirst().allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } })
    }

    @Test func textsWithoutSpaces() {
        #expect(TextKey.searchable("夜に駆ける") == "夜 に 駆 け る")
        #expect(TextKey.searchTerms("駆ける YOASOBI") == ["駆 け る", "yoasobi"])
        #expect(TextKey.searchable("宇多田ヒカルsings") == "宇 多 田 ヒ カ ル sings")
        #expect(TextKey.searchable("君の・名は") == "君 の 名 は")
        // El coreano y el ruso sí separan las palabras.
        #expect(TextKey.searchable("봄날 Кино") == "봄날 кино")
    }
}
