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
