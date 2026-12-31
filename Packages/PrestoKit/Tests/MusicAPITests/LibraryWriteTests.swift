import Foundation
import Testing
@testable import MusicAPI

@Suite("Escrituras de la biblioteca")
struct LibraryWriteTests {
    private func client(_ server: StubServer, allowsWrites: Bool = true, userTokens: FakeUserTokens = FakeUserTokens()) -> MusicAPIClient {
        MusicAPIClient(
            developerTokens: FakeDeveloperTokens(), userTokens: userTokens, storefront: "es", language: "es-ES",
            session: server.session, retryPolicy: RetryPolicy(baseDelay: 0.01, maximumDelay: 0.05), allowsWrites: allowsWrites
        )
    }

    /// Lo que de verdad sale por la red.
    private struct Sent: Equatable {
        var method: String
        var path: String
        var query: [String: String]
        var body: String?
    }

    private func sent(_ request: URLRequest) -> Sent {
        let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
        return Sent(
            method: request.httpMethod!, path: components.path,
            query: Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") }),
            body: body(of: request)
        )
    }

    /// A un `URLProtocol` el cuerpo le llega como flujo.
    private func body(of request: URLRequest) -> String? {
        if let data = request.httpBody { return String(decoding: data, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        return data.isEmpty ? nil : String(decoding: data, as: UTF8.self)
    }

    private func expectSent<Response>(
        _ request: APIWriteRequest<Response>, _ method: String, _ path: String, _ query: [String: String] = [:], body: String? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let server = StubServer { _, _ in .init(status: 202, body: Data()) }
        try await client(server).send(request)
        let received = try #require(server.received.first, sourceLocation: sourceLocation)
        #expect(server.received.count == 1, sourceLocation: sourceLocation)
        // Las lecturas añaden el idioma; las escrituras, también.
        #expect(sent(received) == Sent(method: method, path: path, query: query.merging(["l": "es-ES"]) { a, _ in a }, body: body), sourceLocation: sourceLocation)
        #expect(received.value(forHTTPHeaderField: "Authorization") == "Bearer app-0", sourceLocation: sourceLocation)
        #expect(received.value(forHTTPHeaderField: "Music-User-Token") == "user-0", sourceLocation: sourceLocation)
        #expect(received.value(forHTTPHeaderField: "Origin") == "https://music.apple.com", sourceLocation: sourceLocation)
        #expect(received.value(forHTTPHeaderField: "Content-Type") == (body == nil ? nil : "application/json"), sourceLocation: sourceLocation)
    }

    @Test func añadirALaBiblioteca() async throws {
        try await expectSent(.addToLibrary(.songs, catalogIDs: ["11", "22"]), "POST", "/v1/me/library", ["ids[songs]": "11,22", "representation": "ids"])
        try await expectSent(.addToLibrary(.albums, catalogIDs: ["33"]), "POST", "/v1/me/library", ["ids[albums]": "33", "representation": "ids"])
        try await expectSent(.addToLibrary(.playlists, catalogIDs: ["pl.abc"]), "POST", "/v1/me/library", ["ids[playlists]": "pl.abc", "representation": "ids"])
        try await expectSent(.addToLibrary(.musicVideos, catalogIDs: ["44"]), "POST", "/v1/me/library", ["ids[music-videos]": "44", "representation": "ids"])
    }

    @Test func quitarDeLaBiblioteca() async throws {
        try await expectSent(.removeFromLibrary(.songs, id: "i.a"), "DELETE", "/v1/me/library/songs/i.a")
        try await expectSent(.removeFromLibrary(.albums, id: "l.b"), "DELETE", "/v1/me/library/albums/l.b")
        try await expectSent(.removeFromLibrary(.playlists, id: "p.c"), "DELETE", "/v1/me/library/playlists/p.c")
        try await expectSent(.removeFromLibrary(.musicVideos, id: "i.v"), "DELETE", "/v1/me/library/music-videos/i.v")
    }

    @Test func favoritas() async throws {
        try await expectSent(.addFavorite(.songs, id: "11", isLibraryID: false), "POST", "/v1/me/favorites", ["ids[songs]": "11"])
        try await expectSent(.addFavorite(.songs, id: "i.a", isLibraryID: true), "POST", "/v1/me/favorites", ["ids[library-songs]": "i.a"])
        try await expectSent(.removeFavorite(.albums, id: "33", isLibraryID: false), "DELETE", "/v1/me/favorites", ["ids[albums]": "33"])
        try await expectSent(.removeFavorite(.playlists, id: "p.c", isLibraryID: true), "DELETE", "/v1/me/favorites", ["ids[library-playlists]": "p.c"])
        try await expectSent(.addFavorite(.artists, id: "7", isLibraryID: false), "POST", "/v1/me/favorites", ["ids[artists]": "7"])
        try await expectSent(.removeFavorite(.artists, id: "7", isLibraryID: false), "DELETE", "/v1/me/favorites", ["ids[artists]": "7"])
        try await expectSent(.addFavorite(.musicVideos, id: "44", isLibraryID: false), "POST", "/v1/me/favorites", ["ids[music-videos]": "44"])
        try await expectSent(.removeFavorite(.musicVideos, id: "i.v", isLibraryID: true), "DELETE", "/v1/me/favorites", ["ids[library-music-videos]": "i.v"])
    }

    @Test func valoraciones() throws {
        let request = APIRequest.ratings(.songs, ids: ["11", "12"])
        #expect(request.cacheKey == "/v1/me/ratings/songs?ids=11,12" && request.requiresUserToken)
        #expect(APIRequest.ratings(.songs, ids: ["i.a"], isLibraryIDs: true).path == "/v1/me/ratings/library-songs")
        #expect(APIRequest.ratings(.artists, ids: ["7"]).path == "/v1/me/ratings/artists")
        #expect(APIRequest.ratings(.musicVideos, ids: ["i.v"], isLibraryIDs: true).path == "/v1/me/ratings/library-music-videos")
        let page = try request.decode(Data(#"{"data":[{"id":"11","type":"ratings","href":"x","attributes":{"value":1}},{"id":"12","type":"ratings","attributes":{"value":-1}}]}"#.utf8))
        #expect(page.data.map(\.isFavorite) == [true, false])
        #expect(page.data.map(\.isSuggestedLess) == [false, true])
        #expect(try request.decode(Data(#"{"data":[]}"#.utf8)).data.isEmpty)
    }

    @Test func sugerirMenosYDeshacerlo() async throws {
        let body = #"{"attributes":{"value":-1},"type":"rating"}"#
        try await expectSent(.suggestLess(.songs, id: "11"), "PUT", "/v1/me/ratings/songs/11", body: body)
        try await expectSent(.suggestLess(.songs, id: "i.a", isLibraryID: true), "PUT", "/v1/me/ratings/library-songs/i.a", body: body)
        try await expectSent(.removeRating(.songs, id: "11"), "DELETE", "/v1/me/ratings/songs/11")
        try await expectSent(.removeRating(.songs, id: "i.a", isLibraryID: true), "DELETE", "/v1/me/ratings/library-songs/i.a")
        let answer = try APIWriteRequest.suggestLess(.songs, id: "11").decode(Data(#"{"data":[{"id":"11","type":"ratings","attributes":{"value":-1}}]}"#.utf8))
        #expect(answer.data.first?.isSuggestedLess == true)
    }

    @Test func fijados() async throws {
        let positions = try APIRequest.libraryPinPositions.decode(try fixture("me-library-pin-positions"))
        #expect(positions.data.map(\.id) == ["p.FAKEPIN1", "l.FAKEPIN2"])
        // Lo que llega sin sitio no sirve para mover nada.
        #expect(positions.droppedCount == 1)
        try await expectSent(.pin(id: "l.b"), "POST", "/v1/me/library/pins/l.b")
        try await expectSent(.unpin(id: "l.b"), "DELETE", "/v1/me/library/pins/l.b")
        try await expectSent(.movePin(id: "l.b", after: nil), "POST", "/v1/me/library/pins/l.b", ["after": "top"])
        // Detrás de otro se dice con su sitio, no con su identificador.
        try await expectSent(.movePin(id: "l.b", after: positions.data[0]), "POST", "/v1/me/library/pins/l.b", ["after": "00000000-0000-4000-8000-000000000001"])
        #expect(APIRequest.libraryPinPositions.cacheKey == "/v1/me/library/pins?limit=25&meta=libraryPin")
    }

    @Test(arguments: [#"{"errors":[{"status":"400","code":"40000"}]}"#, #"{"errors":[{"status":"40000"}]}"#, #"{"errors":[{"status":40000}]}"#])
    func siNoCabenMasFijadosLoDiceUnErrorPropio(body: String) async throws {
        let server = StubServer { _, _ in .init(status: 400, body: Data(body.utf8)) }
        let client = client(server)
        await #expect(throws: PinLimitReached.self) { try await client.send(.pin(id: "l.b")) }
        // El mismo código en otra petición es solo una petición mal hecha.
        await #expect(throws: MusicAPIError.self) { try await client.send(.movePin(id: "l.b", after: nil)) }
        await #expect(throws: MusicAPIError.self) { try await client.send(.unpin(id: "l.b")) }
        await #expect(throws: MusicAPIError.self) { try await client.send(.createPlaylist(name: "x")) }
        #expect(server.received.count == 4)
    }

    @Test func otroFalloAlFijarNoEsElTope() async throws {
        let server = StubServer { _, _ in .init(status: 500, body: Data(#"{"errors":[{"status":"500","code":"50001"}]}"#.utf8)) }
        await #expect(throws: MusicAPIError.self) { try await client(server).send(.pin(id: "l.b")) }
    }

    @Test func playlists() async throws {
        try await expectSent(
            .createPlaylist(name: "Para correr", tracks: [.init(id: "11", type: .songs), .init(id: "i.a", type: .librarySongs)]),
            "POST", "/v1/me/library/playlists",
            body: #"{"attributes":{"isPublic":false,"name":"Para correr"},"relationships":{"tracks":{"data":[{"id":"11","type":"songs"},{"id":"i.a","type":"library-songs"}]}}}"#
        )
        try await expectSent(
            .createPlaylist(name: "Vacía", description: "Con descripción"), "POST", "/v1/me/library/playlists",
            body: #"{"attributes":{"description":"Con descripción","isPublic":false,"name":"Vacía"}}"#
        )
        try await expectSent(.renamePlaylist(id: "p.c", name: "Otro \"nombre\""), "PATCH", "/v1/me/library/playlists/p.c", body: #"{"attributes":{"name":"Otro \"nombre\""}}"#)
        try await expectSent(
            .addTracks(toPlaylist: "p.c", [.init(id: "11", type: .songs), .init(id: "i.v", type: .libraryMusicVideos)]),
            "POST", "/v1/me/library/playlists/p.c/tracks", ["representation": "resources"],
            body: #"{"data":[{"id":"11","type":"songs"},{"id":"i.v","type":"library-music-videos"}]}"#
        )
        try await expectSent(
            .replaceTracks(ofPlaylist: "p.c", [.init(id: "i.b", type: .librarySongs), .init(id: "i.a", type: .librarySongs)]),
            "PUT", "/v1/me/library/playlists/p.c/tracks",
            body: #"{"data":[{"id":"i.b","type":"library-songs"},{"id":"i.a","type":"library-songs"}]}"#
        )
        try await expectSent(
            .removeTrack(fromPlaylist: "p.c", .init(id: "i.a", type: .librarySongs)),
            "DELETE", "/v1/me/library/playlists/p.c/tracks", ["ids[library-songs]": "i.a", "mode": "all"]
        )
    }

    @Test func carpetas() async throws {
        let parent = #"{"data":[{"id":"p.f","type":"library-playlist-folders"}]}"#
        try await expectSent(.createPlaylistFolder(name: "Viajes"), "POST", "/v1/me/library/playlist-folders", body: #"{"attributes":{"name":"Viajes"}}"#)
        try await expectSent(
            .createPlaylistFolder(name: "Viajes", inFolder: "p.f"), "POST", "/v1/me/library/playlist-folders",
            body: #"{"attributes":{"name":"Viajes"},"relationships":{"parent":\#(parent)}}"#
        )
        try await expectSent(
            .createPlaylist(name: "Mar", inFolder: "p.f"), "POST", "/v1/me/library/playlists",
            body: #"{"attributes":{"isPublic":false,"name":"Mar"},"relationships":{"parent":\#(parent)}}"#
        )
        try await expectSent(
            .createPlaylist(name: "Mar", tracks: [.init(id: "11", type: .songs)], inFolder: "p.f"), "POST", "/v1/me/library/playlists",
            body: #"{"attributes":{"isPublic":false,"name":"Mar"},"relationships":{"parent":\#(parent),"tracks":{"data":[{"id":"11","type":"songs"}]}}}"#
        )
        try await expectSent(.movePlaylist(id: "p.c", toFolder: "p.f"), "PUT", "/v1/me/library/playlists/p.c/parent", body: parent)
        try await expectSent(
            .movePlaylist(id: "p.c", toFolder: PlaylistFolder.rootID), "PUT", "/v1/me/library/playlists/p.c/parent",
            body: #"{"data":[{"id":"p.playlistsroot","type":"library-playlist-folders"}]}"#
        )
        try await expectSent(.moveFolder(id: "p.h", toFolder: "p.f"), "PUT", "/v1/me/library/playlist-folders/p.h/parent", body: parent)
        try await expectSent(.renameFolder(id: "p.f", name: "Mar"), "PATCH", "/v1/me/library/playlist-folders/p.f", body: #"{"attributes":{"name":"Mar"}}"#)
        try await expectSent(.removeFolder(id: "p.f"), "DELETE", "/v1/me/library/playlist-folders/p.f")
        let created = try APIWriteRequest.createPlaylistFolder(name: "x").decode(Data(#"{"data":[{"id":"p.f","type":"library-playlist-folders","attributes":{"name":"x","canEdit":false}}]}"#.utf8))
        #expect(created.data.map(\.id) == ["p.f"] && created.data.first?.name == "x")
    }

    @Test func laConsultaDeLoRecienAñadidoLlevaElTokenDeUsuario() async throws {
        let server = StubServer { _, _ in .init(body: Data(#"{"data":[{"id":"l.z","type":"library-albums"}]}"#.utf8)) }
        let answer = try await client(server).fetch(.libraryCounterpart(.albums, catalogID: "33"))
        #expect(answer.data == [ResourceReference(id: "l.z", type: "library-albums")])
        #expect(server.received.first?.url?.path == "/v1/catalog/es/albums/33/library")
        #expect(server.received.first?.value(forHTTPHeaderField: "Music-User-Token") == "user-0")
    }

    @Test func unVideoRecienAñadidoSeBuscaPorSuIdDeCatalogo() {
        let request = APIRequest.libraryCounterpart(.musicVideos, catalogID: "44")
        #expect(request.path.hasSuffix("/music-videos/44/library") && request.requiresUserToken)
    }

    @Test func conLasEscriturasApagadasNoSaleNada() async throws {
        let server = StubServer { _, _ in .init() }
        let client = client(server, allowsWrites: false)
        await #expect(throws: LibraryWritesDisabled.self) { try await client.send(.addToLibrary(.songs, catalogIDs: ["1"])) }
        await #expect(throws: LibraryWritesDisabled.self) { try await client.send(.removeFromLibrary(.songs, id: "i.a")) }
        await #expect(throws: LibraryWritesDisabled.self) { try await client.send(.createPlaylist(name: "x")) }
        await #expect(throws: LibraryWritesDisabled.self) { try await client.send(.suggestLess(.songs, id: "1")) }
        await #expect(throws: LibraryWritesDisabled.self) { try await client.send(.removeRating(.songs, id: "1")) }
        await #expect(throws: LibraryWritesDisabled.self) { try await client.send(.pin(id: "l.b")) }
        await #expect(throws: LibraryWritesDisabled.self) { try await client.send(.unpin(id: "l.b")) }
        await #expect(throws: LibraryWritesDisabled.self) { try await client.send(.createPlaylistFolder(name: "x")) }
        await #expect(throws: LibraryWritesDisabled.self) { try await client.send(.movePlaylist(id: "p.c", toFolder: "p.f")) }
        #expect(server.received.isEmpty)
    }

    @Test func apagadasEsElValorPorDefecto() {
        #expect(!MusicAPIClient(developerTokens: FakeDeveloperTokens(), userTokens: nil).allowsWrites)
    }

    /// Ante un fallo del que no se sabe si Apple llegó a aplicarla, no se repite.
    @Test(arguments: [500, 502, 503])
    func unErrorDelServidorNoSeReintenta(status: Int) async throws {
        let server = StubServer { _, _ in .init(status: status) }
        await #expect(throws: MusicAPIError.self) { try await client(server).send(.addTracks(toPlaylist: "p.c", [.init(id: "1", type: .songs)])) }
        #expect(server.received.count == 1)
    }

    @Test func unaConexionCortadaNoSeReintenta() async throws {
        let server = StubServer { _, _ in .init(failure: .networkConnectionLost) }
        await #expect(throws: MusicAPIError.self) { try await client(server).send(.createPlaylist(name: "x")) }
        #expect(server.received.count == 1)
    }

    /// Un 429 o un token caducado significan que no se ha aplicado.
    @Test func un429YUnTokenCaducadoSiSeReintentan() async throws {
        let limited = StubServer { _, previous in previous == 0 ? .init(status: 429) : .init(status: 204, body: Data()) }
        try await client(limited).send(.removeFromLibrary(.songs, id: "i.a"))
        #expect(limited.received.count == 2)
        #expect(limited.received.allSatisfy { $0.httpMethod == "DELETE" })

        let expired = StubServer { _, previous in previous == 0 ? .init(status: 403) : .init(status: 204, body: Data()) }
        let tokens = FakeUserTokens()
        try await client(expired, userTokens: tokens).send(.renamePlaylist(id: "p.c", name: "n"))
        #expect(await tokens.renewals == 1)
        #expect(expired.received.map { body(of: $0) } == [#"{"attributes":{"name":"n"}}"#, #"{"attributes":{"name":"n"}}"#])
    }

    @Test func laRespuestaDeCrearTraeElIdentificador() async throws {
        let server = StubServer { _, _ in .init(status: 201, body: Data(#"{"data":[{"id":"p.nueva","type":"library-playlists","attributes":{"name":"x","canEdit":true}}]}"#.utf8)) }
        let request = APIWriteRequest.createPlaylist(name: "x")
        let page = try request.decode(try await client(server).send(request))
        #expect(page.data.first?.id == "p.nueva")
    }
}
