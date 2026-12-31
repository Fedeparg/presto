import Foundation
import Testing
@testable import MusicAPI

@Suite("Créditos de una canción")
struct SongCreditsTests {
    let request = APIRequest.songCredits(catalogID: "11")

    /// El token de usuario no se manda a quien no lo necesita.
    @Test func laPetición() {
        #expect(request.cacheKey == "/v1/catalog/{storefront}/songs/11/credits")
        #expect(!request.requiresUserToken)
    }

    @Test func losGruposConSusPersonas() throws {
        let groups = try request.decode(try fixture("catalog-song-credits")).data
        #expect(groups.map(\.kind) == [.performers, .writers, .production])
        #expect(groups.map(\.title) == ["ARTISTAS INTÉRPRETES", "COMPOSICIÓN Y LETRA", "PRODUCCIÓN E INGENIERÍA"])
        #expect(groups.map { $0.people.map(\.name) } == [["Intérprete Inventada"], ["Intérprete Inventada", "Compositor Inventado"], ["Productora Inventada"]])
        #expect(groups.last?.people.first?.roles == ["Producción", "Mezcla"])
        #expect(groups[1].people.map { $0.artwork != nil } == [true, false])
    }

    /// Un grupo nuevo se conserva, y a quien no tiene nombre no se le enseña.
    @Test func loQueNoSeConoceNoRompeElResto() throws {
        let body = #"""
        {"data":[{"id":"g","type":"role-categories","attributes":{"kind":"visuals","title":"IMAGEN"},"relationships":{"credit-artists":{"data":[
        {"id":"a","type":"credit-artists","attributes":{"roleNames":["Foto"]}},{"id":"b","type":"credit-artists","attributes":{"name":"Alguien"}}]}}},
        {"id":"h","type":"role-categories"}]}
        """#
        let groups = try request.decode(Data(body.utf8)).data
        #expect(groups.map(\.kind) == [.other("visuals"), .other("")])
        #expect(groups[0].people.map(\.name) == ["Alguien"] && groups[0].people[0].roles.isEmpty)
        #expect(groups[1].people.isEmpty)
        #expect(try request.decode(Data(#"{"data":[]}"#.utf8)).data.isEmpty)
    }
}
