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
        #expect(header.artwork?.urlTemplate == artist.wideArtwork?.urlTemplate)
        #expect(header.artwork?.urlTemplate.contains("{w}x{h}sr") == true)
    }

    @Test func aSquarePhotoIsCroppedByTheServer() throws {
        let response = try MusicAPIDecoder.decode(Page<Artist>.self, from: try fixture("artist-detail"))
        let square = try #require(response.data.first?.artwork)
        let spec = try #require(DisplayMapper.heroArtwork(square))
        #expect(square.urlTemplate.contains("{w}x{h}bb"))
        #expect(spec.urlTemplate.contains("{w}x{h}sr") && !spec.urlTemplate.contains("{w}x{h}bb"))
    }

    @Test func anArtistWithoutPhotoStillHasItsHeader() throws {
        let header = try header(of: nil)
        #expect(header.name == "Sin foto" && header.artwork == nil && header.playable == nil)
    }

    /// Cabecera de un artista cuyo botón reproduce esto.
    private func header(of playable: [String: Any]?) throws -> ArtistHeader {
        var json: [String: Any] = ["id": "1", "type": "artists", "attributes": ["name": "Sin foto"]]
        if let playable { json["relationships"] = ["default-playable-content": ["data": [playable]]] }
        guard case .artist(let header, _) = DisplayMapper.artist(try Sample.decode(Artist.self, json)) else { throw CocoaError(.coderInvalidValue) }
        return header
    }

    @Test func thePlayButtonPlaysWhatAppleSays() throws {
        let station: [String: Any] = ["id": "ra.a-1", "type": "stations", "attributes": ["name": "Sin foto", "isLive": false, "playParams": ["id": "ra.a-1", "kind": "radioStation", "format": "tracks"]]]
        let card = try #require(try header(of: station).playable)
        #expect(card.playable == .station(id: "ra.a-1", isLive: false))
        #expect(PlayableMapper.station(card)?.id == "ra.a-1")

        #expect(try header(of: Sample.album("5", library: false)).playable?.route == .album(id: "5", library: false))
        // Ni una referencia sin datos ni algo de otra clase dan un botón que no haría nada.
        #expect(try header(of: ["id": "ra.a-1", "type": "stations"]).playable == nil)
        #expect(try header(of: ["id": "9", "type": "songs", "attributes": ["name": "Una"]]).playable == nil)
    }
}
