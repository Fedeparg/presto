import Foundation
import MusicAPI
import PrestoUI
import Testing
@testable import AppCore

/// Antetítulos de Inicio, fichas de Buscar y lo que ofrece el menú de un artista.
@Suite struct HomeAndSearchCardTests {
    private func recommendations(display: String) throws -> [Recommendation] {
        let json = """
        {"data": [{"id": "r", "type": "personal-recommendation", "attributes": {"title": {"stringForDisplay": "Para ti"}, "display": {"kind": "\(display)"}, "hasSeeAll": false}, "relationships": {"contents": {"data": [
            {"id": "pl.pm-1", "type": "playlists", "attributes": {"name": "Mix", "playlistType": "personal-mix"}},
            {"id": "pl.2", "type": "playlists", "attributes": {"name": "Lista de Apple", "playlistType": "editorial"}},
            {"id": "ra.u-3", "type": "stations", "attributes": {"name": "Emisora de Ana", "kind": "user"}},
            {"id": "ra.4", "type": "stations", "attributes": {"name": "Marta y similares", "kind": "artistSeeded"}},
            {"id": "5", "type": "albums", "attributes": {"name": "Azotea", "artistName": "Ana"}}
        ]}}}]}
        """
        return try MusicAPIDecoder.decode(Page<Recommendation>.self, from: Data(json.utf8)).data
    }

    @Test func theLargeCardsOfHomeSayWhatTheyAre() throws {
        guard case .shelves(_, let shelves) = DisplayMapper.home(try recommendations(display: "MusicNotesHeroShelf"), title: "Inicio") else { return #expect(Bool(false)) }
        let mine = Strings.text("page.madeForYou")
        #expect(shelves[0].style == .largeCards)
        // De una playlist de Apple o de un álbum no se sabe por qué están ahí: no se inventa.
        #expect(shelves[0].items.map(\.badge) == [mine, nil, mine, Strings.text("kind.station"), nil])
    }

    @Test func theOrdinaryOnesDoNot() throws {
        guard case .shelves(_, let shelves) = DisplayMapper.home(try recommendations(display: "MusicCoverShelf"), title: "Inicio") else { return #expect(Bool(false)) }
        #expect(shelves[0].items.count == 5 && shelves[0].items.allSatisfy { $0.badge == nil })
    }
}
