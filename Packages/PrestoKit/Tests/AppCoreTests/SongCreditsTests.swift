import Foundation
import MusicAPI
import PrestoUI
import Store
import Testing
@testable import AppCore

/// Los créditos de «Obtener información», pedidos a un servidor de mentira.
@MainActor
@Suite("Créditos de una canción en «Obtener información»")
struct SongCreditsInfoTests {
    private let store = LocalStore.inMemory()
    private let reply = Shared(StubServer.Reply())

    private func makeSource(_ stub: StubServer) throws -> LivePageSource {
        try store.state.set(testContext, for: .apiContext)
        let access = makeAccess(stub, store: store)
        return LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
    }

    private var stub: StubServer {
        let reply = reply
        return StubServer { url, _ in url.path == "/v1/catalog/es/songs/11/credits" ? reply.withLock { $0 } : .init(status: 404) }
    }

    private static func group(_ kind: String, _ title: String, _ people: [(String, [String])]) -> [String: Any] {
        let people = people.enumerated().map { ["id": "\(kind)-\($0.offset)", "type": "credit-artists", "attributes": ["name": $0.element.0, "roleNames": $0.element.1]] as [String: Any] }
        return ["id": kind, "type": "role-categories", "attributes": ["kind": kind, "title": title], "relationships": ["credit-artists": ["data": people]]]
    }

    private func song(_ id: String, isVideo: Bool = false) -> LibraryTarget { .track(TrackRow(id: id, title: "Faro", artist: "Ana", isVideo: isVideo), route: .home) }

    @Test func porGruposYUnaVezAlDía() async throws {
        let stub = stub, source = try makeSource(stub)
        reply.withLock {
            $0 = .json(Sample.page([
                Self.group("performer", "ARTISTAS", [("Ana", ["Voz"]), ("Ana", ["Voz"]), ("Eva", ["Piano"])]), Self.group("composer-and-lyrics", "LETRA", []), Self.group("visuals", "IMAGEN", [("Leo", [])]),
            ]))
        }
        let request = try #require(source.credits(of: song("11")))
        let expected = CreditsAnswer.found([
            CreditSection(id: "performer", kind: .performers, people: [.init(name: "Ana", roles: ["Voz"]), .init(name: "Eva", roles: ["Piano"])]),
            CreditSection(id: "visuals", kind: .other("IMAGEN"), people: [.init(name: "Leo")]),
        ])
        #expect(await request() == expected)
        #expect(stub.received.map(\.path) == ["/v1/catalog/es/songs/11/credits"])
        // Guardados: se ven otra vez sin preguntar, también sin red.
        reply.withLock { $0 = .offline }
        #expect(await request() == expected && stub.received.count == 1)
    }

    @Test func sinCréditosODondeNoSePuedenPedir() async throws {
        let source = try makeSource(stub)
        reply.withLock { $0 = .init(status: 404) }
        #expect(await source.credits(of: song("11"))?() == .found([]))
        reply.withLock { $0 = .json(Sample.page([])) }
        #expect(await source.credits(of: song("11"))?() == .found([]))
        #expect(source.credits(of: song("11", isVideo: true)) == nil && source.credits(of: song("i.9")) == nil)
        #expect(source.credits(of: .card(MediaCard(id: "70", title: "Disco", route: .album(id: "70", library: false)))) == nil)
        #expect(source.credits(of: .card(MediaCard(id: "11", title: "Ana", route: .artist(id: "11", library: false)))) == nil)
    }

    /// Sin red se dice, y al repetir se vuelve a preguntar.
    @Test func sinRedSeDiceYSePuedeRepetir() async throws {
        let source = try makeSource(stub)
        reply.withLock { $0 = .offline }
        let request = try #require(source.credits(of: song("11")))
        #expect(await request() == .failed(Strings.text("error.offline")))
        reply.withLock { $0 = .json(Sample.page([Self.group("performer", "", [("Ana", [])])])) }
        guard case .found(let groups) = await request() else { return #expect(Bool(false)) }
        #expect(groups.map(\.people.count) == [1])
    }
}
