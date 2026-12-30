import CoreGraphics
import Testing
@testable import PrestoUI

@Suite("Quién firma un álbum")
struct ArtistNamesTests {
    /// Los trozos del subtítulo; los que llevan a un artista, como «texto→artista».
    private func parts(_ subtitle: String?, _ names: String...) -> [String] {
        DetailHeader(title: "Disco", subtitle: subtitle, artists: names.map { ArtistLink(name: $0, route: .artist(id: $0, library: false)) })
            .subtitleParts.map { part in part.artist.map { "\(part.text)→\($0.name)" } ?? part.text }
    }

    @Test func unEnlaceParaCadaArtista() {
        #expect(parts("Ana y Eva", "Ana", "Eva") == ["Ana→Ana", " y ", "Eva→Eva"])
        #expect(parts("Eva, Ana y Los Faros en directo", "Ana", "los faros", "Eva") == ["Eva→Eva", ", ", "Ana→Ana", " y ", "Los Faros→los faros", " en directo"])
        #expect(parts("Ana y Eva", "Ana", "Otra") == ["Ana→Ana", " y Eva"])
    }

    /// Las comas van pegadas a la palabra anterior: no pueden quedarse solas en su línea.
    @Test func laFirmaSeParteEnPalabras() {
        let header = DetailHeader(title: "Disco", subtitle: "Ana Faro, Eva y Los 3", artists: ["Ana Faro", "Eva", "Los 3"].map { ArtistLink(name: $0, route: .artist(id: $0, library: false)) })
        let words = SubtitleWord.split(header.subtitleParts)
        #expect(words.map(\.text) == ["Ana\u{A0}", "Faro", ",\u{A0}", "Eva\u{A0}", "y\u{A0}", "Los\u{A0}", "3"])
        #expect(words.map(\.isGlued) == [false, false, true, false, false, false, false])
        #expect(words.map { $0.artist?.name } == ["Ana Faro", "Ana Faro", nil, "Eva", nil, "Los 3", "Los 3"])
        #expect(words.map(\.isFirst) == [true, false, true, true, true, true, false])
    }

    @Test func lasPalabrasFluyenComoUnTexto() {
        let sizes = [40, 40, 10, 50, 200].map { CGSize(width: $0, height: 20) }
        let origins = WordFlow.origins(sizes: sizes, isGlued: [false, false, true, false, false], width: 85)
        // La segunda cabría, pero no con la coma que lleva pegada.
        #expect(origins == [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 20), CGPoint(x: 40, y: 20), CGPoint(x: 0, y: 40), CGPoint(x: 0, y: 60)])
        #expect(WordFlow.origins(sizes: sizes, isGlued: Array(repeating: false, count: 5), width: .infinity).allSatisfy { $0.y == 0 })
    }

    /// Se anuncia el artista al que lleva, aunque el enlace sea la firma entera.
    @Test func conUnoSoloTodaLaFirmaLlevaAÉl() {
        #expect(parts("Ana y Eva", "Ana") == ["Ana y Eva→Ana"])
        #expect(parts("Varios artistas", "Ana", "Eva") == ["Varios artistas→Ana"])
        #expect(parts("Ana y Eva") == ["Ana y Eva"])
        #expect(parts(nil, "Ana").isEmpty && parts("", "Ana").isEmpty)
    }

    @Test func losNombresSonPalabrasEnterasYElMásLargoManda() {
        #expect("Fairground".range(ofName: "Air") == nil && "Air y Ana".range(ofName: "air") != nil && "Ana".range(ofName: "") == nil)
        #expect(parts("Ana Faro y Ana", "Ana Faro", "Eva") == ["Ana Faro→Ana Faro", " y Ana"])
        #expect(parts("Ana Faro", "Ana", "Ana Faro") == ["Ana Faro→Ana Faro"])
        // La primera aparición no es la buena: es parte de otra palabra o de otro nombre.
        #expect(parts("Anabel y Ana", "Anabel", "Ana") == ["Anabel→Anabel", " y ", "Ana→Ana"])
        #expect(parts("Ana Faro y Ana", "Ana", "Ana Faro") == ["Ana Faro→Ana Faro", " y ", "Ana→Ana"])
    }
}
