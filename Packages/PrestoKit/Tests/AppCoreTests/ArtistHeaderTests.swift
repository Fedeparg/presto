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
        #expect(header.name == "Sin foto" && header.artwork == nil && header.playables.isEmpty)
    }

    /// Cabecera de un artista cuyo botón reproduce esto.
    private func header(of playable: [String: Any]?, station: [String: Any]? = nil, songs: [[String: Any]] = []) throws -> ArtistHeader {
        var json: [String: Any] = ["id": "1", "type": "artists", "attributes": ["name": "Sin foto"]]
        var relationships: [String: Any] = [:]
        if let playable { relationships["default-playable-content"] = ["data": [playable]] }
        if let station { relationships["station"] = ["data": [station]] }
        json["relationships"] = relationships
        json["views"] = ["top-songs": ["attributes": ["title": "Lo más escuchado"], "data": songs]]
        guard case .artist(let header, _) = DisplayMapper.artist(try Sample.decode(Artist.self, json)) else { throw CocoaError(.coderInvalidValue) }
        return header
    }

    @Test func thePlayButtonPlaysWhatAppleSays() throws {
        let station: [String: Any] = ["id": "ra.a-1", "type": "stations", "attributes": ["name": "Sin foto", "isLive": false, "playParams": ["id": "ra.a-1", "kind": "radioStation", "format": "tracks"]]]
        let card = try #require(try header(of: station).playables.first)
        #expect(card.playable == .station(id: "ra.a-1", isLive: false))
        #expect(PlayableMapper.station(card)?.id == "ra.a-1")

        #expect(try header(of: Sample.album("5", library: false)).playables.first?.route == .album(id: "5", library: false))
        // Ni una referencia sin datos ni algo de otra clase dan un botón que no haría nada.
        #expect(try header(of: ["id": "ra.a-1", "type": "stations"]).playables.isEmpty)
        #expect(try header(of: ["id": "9", "type": "songs", "attributes": ["name": "Una"]]).playables.isEmpty)
    }

    /// `default-playable-content` no está documentado: sin él, el botón sigue estando.
    @Test func withoutTheUndocumentedRelationshipTheButtonStaysThere() throws {
        func station(_ id: String) -> [String: Any] {
            ["id": id, "type": "stations", "attributes": ["name": "Emisora", "isLive": false, "playParams": ["id": id, "kind": "radioStation", "format": "tracks"]]]
        }
        let songs = ["11", "12", "13"].map { Sample.song($0, library: false, playable: $0 != "12") }
        #expect(try header(of: station("ra.a-1"), station: station("ra.1"), songs: songs).playables.map(\.id) == ["ra.a-1", "ra.1", "top-songs:1"], "manda lo mismo que en la web")
        #expect(try header(of: station("ra.1"), station: station("ra.1"), songs: songs).playables.map(\.id) == ["ra.1", "top-songs:1"], "la misma emisora no se prueba dos veces")
        #expect(try header(of: nil, station: station("ra.1"), songs: songs).playables.first?.playable == .station(id: "ra.1", isLive: false))
        let card = try #require(try header(of: nil, songs: songs).playables.first)
        guard case .tracks(let rows) = card.playable else { Issue.record("no son sus canciones"); return }
        #expect(rows.map(\.id) == ["11", "13"], "solo las que se pueden reproducir")
        #expect(card.title == "Sin foto" && card.route == nil)
        #expect(try header(of: nil, songs: [songs[1]]).playables.isEmpty)
    }
}
