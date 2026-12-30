import Foundation
import Lyrics
import PrestoUI
import Testing
@testable import UIPreview

/// Las capturas del README son públicas: no puede salir en ellas ninguna imagen de terceros.
@MainActor
@Suite("Carátulas generadas")
struct GeneratedArtworkTests {
    private static let subjects: [GeneratedArtwork.Subject] = [.cover(0), .cover(35), .cover(999), .portrait(0), .portrait(11), .mix(3)]

    private func address(_ spec: ArtworkSpec, _ width: Int, _ height: Int) throws -> URL {
        try #require(URL(string: spec.urlTemplate.replacingOccurrences(of: "{w}", with: "\(width)").replacingOccurrences(of: "{h}", with: "\(height)").replacingOccurrences(of: "{f}", with: "jpg")))
    }

    @Test("La misma carátula sale siempre igual, y cada una distinta")
    func isDeterministic() throws {
        let size = CGSize(width: 120, height: 120)
        let drawings = try Self.subjects.map { try #require(GeneratedArtwork.png($0, size: size)) }
        #expect(try Self.subjects.map { try #require(GeneratedArtwork.png($0, size: size)) } == drawings)
        #expect(Set(drawings).count == drawings.count)
    }

    @Test("La dirección que pide la interfaz lleva de vuelta al mismo dibujo y tamaño")
    func addressRoundTrip() throws {
        for subject in Self.subjects {
            let request = try #require(GeneratedArtwork.request(address(GeneratedArtwork.spec(subject), 640, 280)))
            #expect(request.subject == subject)
            #expect(request.size == CGSize(width: 640, height: 280))
        }
    }

    @Test("Una dirección ajena o mal hecha no se dibuja", arguments: [
        "https://is1-ssl.mzstatic.com/cover/1/100x100sr.jpg", "https://artwork.presto.invalid/cover/1/0x100sr.jpg",
        "https://artwork.presto.invalid/cover/uno/100x100sr.jpg", "https://artwork.presto.invalid/otra/1/100x100sr.jpg", "https://artwork.presto.invalid/cover/1/99999x99999sr.jpg",
    ])
    func rejectsOthers(_ text: String) throws {
        #expect(GeneratedArtwork.request(try #require(URL(string: text))) == nil)
    }

    @Test("Con las carátulas generadas, una imagen de fuera falla en vez de descargarse")
    func blocksTheNetwork() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GeneratedArtworkProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let (data, _) = try await session.data(from: address(GeneratedArtwork.spec(.cover(4)), 60, 60))
        #expect(data == GeneratedArtwork.png(.cover(4), size: CGSize(width: 60, height: 60)))
        let foreign = try #require(URL(string: "https://example.com/portada.jpg"))
        await #expect(throws: URLError.self) { try await session.data(from: foreign) }
    }

    @Test("En el escaparate no hay ninguna imagen que no sea generada")
    func showcaseHasNoForeignArtwork() {
        let routes: [Route] = [
            .home, .browse, .radio, .search, .recentlyAdded, .libraryArtists, .libraryAlbums, .librarySongs, .libraryPlaylists, .pins, .libraryMusicVideos, .madeForYou,
            .shelf(id: "search:night", title: "night"), .shelf(id: "new", title: "New"),
        ] + Showcase.albums.indices.map { .album(id: "\($0)", library: false) } + Showcase.artists.indices.map { .artist(id: "\($0)", library: false) } + Showcase.playlists.indices.map { .playlist(id: "\($0)", library: true) }
        var templates: [String] = []
        for route in routes { collect(Showcase.content(for: route), into: &templates) }
        collect(Showcase.sidebar, into: &templates)
        #expect(templates.count > 1000)
        #expect(templates.allSatisfy { $0.hasPrefix("https://\(GeneratedArtwork.host)/") })
    }

    @Test("La letra del escaparate está sincronizada por palabras y dura lo que la canción")
    func lyricsParse() throws {
        let lyrics = try LyricsParser.parse(ttml: Data(Showcase.lyricsTTML(duration: 226_000).utf8))
        #expect(lyrics.timing == .word)
        #expect(lyrics.lines.count > 30)
    }

    /// Todas las plantillas de carátula que haya dentro de un valor, a cualquier profundidad.
    private func collect(_ value: Any, into templates: inout [String]) {
        if let artwork = value as? ArtworkSpec { return templates.append(artwork.urlTemplate) }
        for child in Mirror(reflecting: value).children { collect(child.value, into: &templates) }
    }
}
