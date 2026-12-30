import Foundation
import MusicAPI
import PrestoUI
import Testing
@testable import AppCore

/// La foto de la cabecera de artista.
@Suite struct ArtistHeaderTests {
    @Test func aWideArtistPhotoBecomesTheHeader() throws {
        let response = try MusicAPIDecoder.decode(Page<Artist>.self, from: try fixture("artist-detail"))
        let artist = try #require(response.data.first)
        guard case .artist(let header, let shelves) = DisplayMapper.artist(artist) else { Issue.record("sin cabecera"); return }
        #expect(header.name == artist.name && !shelves.isEmpty)
        // La apaisada, pedida recortada al tamaño del hueco.
        #expect(header.artwork.urlTemplate == artist.wideArtwork?.urlTemplate)
        #expect(header.artwork.urlTemplate.contains("{w}x{h}sr"))
    }

    @Test func aSquarePhotoIsCroppedByTheServer() throws {
        let response = try MusicAPIDecoder.decode(Page<Artist>.self, from: try fixture("artist-detail"))
        let square = try #require(response.data.first?.artwork)
        let spec = try #require(DisplayMapper.heroArtwork(square))
        #expect(square.urlTemplate.contains("{w}x{h}bb"))
        #expect(spec.urlTemplate.contains("{w}x{h}sr") && !spec.urlTemplate.contains("{w}x{h}bb"))
    }

    @Test func anArtistWithoutPhotoKeepsThePlainPage() throws {
        let artist = try Sample.decode(Artist.self, ["id": "1", "type": "artists", "attributes": ["name": "Sin foto"]])
        guard case .shelves(let title, _) = DisplayMapper.artist(artist) else { Issue.record("no debería tener cabecera"); return }
        #expect(title == "Sin foto")
    }
}
