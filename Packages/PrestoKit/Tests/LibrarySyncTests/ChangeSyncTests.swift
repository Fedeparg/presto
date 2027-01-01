import Foundation
import LibraryTestSupport
import MusicAPI
import Store
import Testing
@testable import LibrarySync

private let offline = MusicAPIError.transport(URLError(.notConnectedToInternet))

/// Sincronizaciones posteriores a la primera, sobre una biblioteca del tamaño real.
@Suite struct ChangeSyncTests {
    /// Biblioteca ya sincronizada y con el contador de peticiones a cero.
    private func synced(_ content: FakeAppleMusic.Content = .realSize) async throws -> SyncFixture {
        let fixture = SyncFixture(content)
        try await fixture.sync.sync()
        _ = fixture.server.takeRequests()
        return fixture
    }

    /// Sincroniza, comprueba que todo coincide y devuelve los cambios y las peticiones, sin `/v1/me/library/`.
    private func update(_ fixture: SyncFixture) async throws -> (changes: Set<LibraryChange>, requests: [String]) {
        let log = EventLog(fixture.sync)
        let summary = try await fixture.sync.sync()
        #expect(!summary.isInitial)
        #expect(try await log.changes() == summary.changes)
        let requests = fixture.server.takeRequests().map { String($0.dropFirst("/v1/me/library/".count)) }
        try fixture.checkMatchesServer()
        return (summary.changes, requests)
    }

    @Test func nothingNewCostsFourRequests() async throws {
        let fixture = try await synced()
        fixture.relaunch()
        let (changes, requests) = try await update(fixture)
        #expect(changes.isEmpty)
        #expect(requests == [
            "albums?limit=1&sort=-dateAdded",
            "playlists?fields[library-playlists]=canEdit,dateAdded,lastModifiedDate,name,playParams&limit=100",
            "playlist-folders/p.playlistsroot/children?limit=100",
            "songs?limit=1&sort=-dateAdded",
        ])
    }

    // MARK: Altas

    @Test func newAlbumIsFetchedAlone() async throws {
        let fixture = try await synced()
        fixture.server.change { $0.addAlbum(2_000, songs: 12) }
        let (changes, requests) = try await update(fixture)
        #expect(changes == [.albums, .songs, .artists])
        // Las cuatro comprobaciones, una página de álbumes, una de canciones y las cinco de artistas.
        #expect(requests.count == 11)
        #expect(try fixture.library.recentlyAddedAlbums(limit: 1).first?.id == "l.a2000")
        #expect(try fixture.library.tracks(ofAlbum: "l.a2000").count == 12)
        #expect(try fixture.library.albums(ofArtist: "r.2000").map(\.id) == ["l.a2000"])
        #expect(try await update(fixture).requests.count == 4)
    }

    @Test func manyNewSongsTakeSeveralPages() async throws {
        let fixture = try await synced()
        fixture.server.change { $0.addAlbum(2_000, songs: 350) }
        let (_, requests) = try await update(fixture)
        #expect(requests.count { $0.hasPrefix("songs?") } == 5)
    }

    /// Con más de mil altas sale mejor leer toda la lista.
    @Test func hugeImportFallsBackToAFullRead() async throws {
        let fixture = try await synced(.small())
        fixture.server.change { $0.addAlbum(2_000, songs: 1_200) }
        _ = try await update(fixture)
        #expect(try await update(fixture).requests.count == 4)
    }

    /// Una canción que solo estaba en una playlist se añade a la biblioteca.
    @Test func playlistSongBecomesLibrarySong() async throws {
        let fixture = try await synced(.small())
        let song = fixture.server.content.playlists[1].tracks[10]
        #expect(try fixture.library.song(id: song.id)?.isInLibrary == false)
        fixture.server.change { $0.songs.insert(song, at: 0) }
        #expect(try await update(fixture).changes == [.songs])
        #expect(try fixture.library.song(id: song.id)?.albumID == "l.a900")
    }

    /// El orden por fecha de los álbumes no es exacto: algo nuevo puede salir detrás de algo conocido.
    @Test func newAlbumBehindAKnownOneIsNotMissed() async throws {
        let fixture = try await synced()
        fixture.server.change {
            $0.albums.insert(.init(id: "l.x1", title: "Uno", artist: "Artista 1", added: 10), at: 0)
            $0.albums.insert(.init(id: "l.x2", title: "Dos", artist: "Artista 1", added: 11), at: 15)
            // Con sus canciones: los álbumes vacíos no salen.
            for (index, album) in ["l.x1", "l.x2"].enumerated() {
                var song = FakeAppleMusic.Content.song(index, album: 0, artist: 1, prefix: "x")
                song.albumID = album
                $0.songs.insert(song, at: 0)
            }
        }
        let (changes, requests) = try await update(fixture)
        #expect(changes.contains(.albums))
        #expect(requests.count { $0.hasPrefix("albums?") } == 2)
    }

    // MARK: Bajas

    @Test func removedAlbumDisappears() async throws {
        let fixture = try await synced()
        fixture.server.change { content in
            content.albums.removeAll { $0.id == "l.a5" }
            content.songs.removeAll { $0.albumID == "l.a5" }
        }
        let inPlaylists = Set(fixture.server.content.playlists.flatMap(\.tracks).map(\.id))
        let removed = FakeAppleMusic.Content.realSize.songs.filter { $0.albumID == "l.a5" }
        let (changes, requests) = try await update(fixture)
        #expect(changes == [.albums, .songs])
        // Cuatro comprobaciones y tres listas enteras: 8 páginas de álbumes, 31 de canciones y 5 de artistas.
        #expect(requests.count == 48)
        for song in removed { #expect(try (fixture.library.song(id: song.id) != nil) == inPlaylists.contains(song.id)) }
        #expect(try await update(fixture).requests.count == 4)
    }

    @Test func newestSongRemoved() async throws {
        let fixture = try await synced()
        fixture.server.change { $0.songs.removeFirst() }
        #expect(try await update(fixture).changes == [.songs])
    }

    /// Una alta y una baja a la vez dejan el mismo total.
    @Test func oneAddedAndOneRemoved() async throws {
        let fixture = try await synced()
        fixture.server.change { content in
            content.songs.remove(at: 1_234)
            content.songs.insert(FakeAppleMusic.Content.song(1, album: 3, artist: 3, prefix: "z"), at: 0)
        }
        _ = try await update(fixture)
        #expect(try await update(fixture).requests.count == 4)
    }

    /// Un fallo al releer la lista no puede borrar lo que falta por leer.
    @Test func failureDuringARereadDeletesNothing() async throws {
        let fixture = try await synced()
        fixture.server.change { $0.songs.removeSubrange(100..<110) }
        fixture.server.intercept { _, index in if index > 20 { throw offline } else { nil } }
        await #expect(throws: MusicAPIError.self) { try await fixture.sync.sync() }
        #expect(try fixture.library.count(of: .songs(.title)) == 3_050)
        fixture.server.intercept(nil)
        fixture.relaunch()
        try await fixture.sync.sync()
        try fixture.checkMatchesServer()
    }

    /// Apple contesta una vez que la biblioteca está vacía.
    @Test func momentarilyEmptyAnswersDoNotWipeTheLibrary() async throws {
        let fixture = try await synced(.small())
        let first = SharedCounts()
        fixture.server.intercept { request, _ in
            // Las dos primeras respuestas de cada lista: la comprobación y el principio de la relectura.
            guard let kind = ["songs?", "albums?", "playlists?"].firstIndex(where: { request.contains("library/" + $0) }) else { return nil }
            first.add(kind)
            return first.values.count { $0 == kind } <= (kind == 2 ? 1 : 2) ? Data(#"{"data":[],"meta":{"total":0}}"#.utf8) : nil
        }
        try await fixture.sync.sync()
        try fixture.checkMatchesServer()
    }

    @Test func emptiedLibraryIsEmptiedHereToo() async throws {
        let fixture = try await synced(.small())
        fixture.server.change { $0 = .init() }
        _ = try await update(fixture)
        #expect(try fixture.library.albums().isEmpty && fixture.library.playlistTree().isEmpty)
    }

    /// Lo que la comprobación barata no puede ver lo arregla una relectura completa.
    @Test func fullModeRefreshesEverything() async throws {
        let fixture = try await synced()
        fixture.server.change {
            $0.songs[2_000].title = "Título corregido"
            $0.playlists[3].tracks.swapAt(200, 300)
            $0.artists[3].name = "Otro nombre"
        }
        #expect(try await fixture.sync.sync().changes.isEmpty)
        let summary = try await fixture.sync.sync(.full)
        #expect(summary.changes == [.songs, .artists, .playlist(id: "p.103")])
        try fixture.checkMatchesServer()
        #expect(try fixture.library.artist(id: "r.3")?.name == "Otro nombre")
    }

    // MARK: Playlists

    @Test func modifiedPlaylistIsReadAlone() async throws {
        let fixture = try await synced()
        fixture.server.change {
            $0.edit(playlist: "p.103", modified: "2026-02-02T00:00:00Z") {
                $0.tracks.remove(at: 5)
                $0.tracks.append($0.tracks[0])
            }
        }
        let (changes, requests) = try await update(fixture)
        #expect(changes == [.playlists, .playlist(id: "p.103")])
        // 420 pistas: la cabecera con las 100 primeras y otras cuatro páginas.
        #expect(requests.count == 4 + 5)
        #expect(try await update(fixture).requests.count == 4)
    }

    @Test func playlistsAppearDisappearAndMove() async throws {
        let fixture = try await synced()
        fixture.server.change { content in
            content.playlists.removeAll { $0.id == "p.105" }
            content.playlists.append(.init(id: "p.900", name: "Nueva", modified: "x", tracks: Array(content.songs[..<20])))
            content.edit(playlist: "p.106", modified: "y") { $0.name = "Con otro nombre" }
        }
        let (changes, requests) = try await update(fixture)
        #expect(changes.isSuperset(of: [.playlists, .playlist(id: "p.900")]))
        #expect(requests.count == 4 + 1 + 3)
        #expect(try fixture.library.playlist(id: "p.900")?.artwork != nil)
        #expect(try fixture.library.search("otro nomb").playlists.map(\.id) == ["p.106"])

        // Mover una playlist a una carpeta solo se ve en la barra lateral.
        fixture.server.change { $0.folders = ["p.playlistsroot": [.folder("f.1", "Carpeta"), .playlist("p.101")], "f.1": [.playlist("p.100")]] }
        let moved = try await update(fixture)
        #expect(moved.changes == [.playlists] && moved.requests.count == 5)
        #expect(outline(try fixture.library.playlistTree()).hasPrefix("f.1(p.100) p.101 "))
        #expect(try await update(fixture).changes.isEmpty)
    }

    @Test func openingAPlaylist() async throws {
        let fixture = try await synced()
        // Igual que la guardada: una petición, aunque sea larga.
        #expect(try await fixture.sync.refreshPlaylist(id: "p.100") == false)
        #expect(fixture.server.takeRequests().count == 1)

        // Apple no ha cambiado la fecha, pero sí el total o las primeras pistas.
        fixture.server.change { $0.edit(playlist: "p.103") { _ = $0.tracks.removeLast() } }
        #expect(try await fixture.sync.refreshPlaylist(id: "p.103"))
        fixture.server.change { $0.edit(playlist: "p.104") { $0.tracks.swapAt(3, 4) } }
        #expect(try await fixture.sync.refreshPlaylist(id: "p.104"))
        try fixture.checkMatchesServer()

        // Un cambio más allá de la primera página, con el mismo total, no se nota sin pedirlo entero.
        fixture.server.change { $0.edit(playlist: "p.104") { $0.tracks.swapAt(300, 301) } }
        try await fixture.sync.refreshPlaylist(id: "p.104")
        #expect(try fixture.library.tracks(ofPlaylist: "p.104").map(\.song.id) != fixture.server.content.playlists[4].tracks.map(\.id))
        #expect(try await fixture.sync.refreshPlaylist(id: "p.104", always: true))
        try fixture.checkMatchesServer()

        await #expect { try await fixture.sync.refreshPlaylist(id: "p.no") } throws: { if case MusicAPIError.http(status: 404, _) = $0 { true } else { false } }
    }

    /// Apple dice que hay más playlists de las que manda: las que faltan pueden ser las que no han llegado.
    @Test func unaListaDePlaylistsCortadaNoBorraNinguna() async throws {
        let fixture = try await synced(.small())
        fixture.server.change {
            $0.playlists.removeAll { $0.id == "p.2" }
            $0.playlistTotalError = 1
        }
        try await fixture.sync.sync()
        #expect(try Set(["p.1", "p.2", "p.3"]).isSubset(of: fixture.library.playlistTree().map(\.id)))
        #expect(try fixture.library.tracks(ofPlaylist: "p.2").count == 230)
        // Entera, sí.
        fixture.server.change { $0.playlistTotalError = 0 }
        #expect(try await update(fixture).changes.contains(.playlists))
        #expect(try fixture.library.playlist(id: "p.2") == nil)
    }

    /// Sin el total no se sabe cuántas páginas pedir: se siguen de una en una.
    @Test func unaPlaylistLargaSinTotalSeLeeEntera() async throws {
        var content = FakeAppleMusic.Content.small()
        content.omitsTrackTotals = true
        let fixture = try await synced(content)
        #expect(try fixture.library.tracks(ofPlaylist: "p.2").count == 230)
        try fixture.checkMatchesServer()
        fixture.server.change { $0.edit(playlist: "p.2", modified: "2") { $0.tracks = Array($0.tracks.prefix(150)) } }
        _ = try await update(fixture)
        #expect(try fixture.library.tracks(ofPlaylist: "p.2").count == 150)
    }

    /// La lista resumida no las trae, y eso no quiere decir que no estén; la cabecera entera, sí.
    @Test func descripcionYCaratulaBorradasEnOtroDispositivo() async throws {
        let fixture = try await synced(.small())
        func details() throws -> [Bool] {
            let saved = try #require(try fixture.library.playlist(id: "p.1"))
            return [saved.description != nil, saved.artwork != nil, saved.curator != nil]
        }
        fixture.server.change { $0.edit(playlist: "p.2", modified: "2") { $0.name = "Otra" } }
        _ = try await update(fixture)
        #expect(try details() == [true, true, true])
        fixture.server.change { $0.edit(playlist: "p.1") { $0.hasDetails = false } }
        // Al abrirla, aunque las pistas sean las mismas.
        #expect(try await fixture.sync.refreshPlaylist(id: "p.1"))
        #expect(try details() == [false, false, false])
        #expect(try await !fixture.sync.refreshPlaylist(id: "p.1"))
        fixture.server.change { $0.edit(playlist: "p.1") { $0.hasDetails = true } }
        #expect(try await fixture.sync.refreshPlaylist(id: "p.1"))
        #expect(try details() == [true, true, true])
        // Y en la comprobación de cada vuelta, si ha cambiado la fecha.
        fixture.server.change { $0.edit(playlist: "p.1", modified: "2") { $0.hasDetails = false } }
        #expect(try await update(fixture).changes == [.playlists, .playlist(id: "p.1")])
        #expect(try details() == [false, false, false])
    }

    /// Su carátula llega sin color: se guarda el de la del catálogo, también en una que se guardó antes sin él.
    @Test func unaPlaylistGuardaElColorDelCatálogo() async throws {
        let fixture = try await synced(.small())
        func saved() throws -> LibraryArtwork? { try fixture.library.playlist(id: "p.1")?.artwork }
        #expect(try saved()?.backgroundHex == "405060" && saved()?.urlTemplate.contains("fija") == true)
        var old = LibraryPlaylistRecord(id: "p.1", name: try #require(try fixture.library.playlist(id: "p.1")).name)
        old.artwork = LibraryArtwork(urlTemplate: "https://example.com/vieja.jpg")
        try await fixture.library.write { [old] in try $0.save([old], isWhole: true) }
        #expect(try saved()?.backgroundHex == nil)
        #expect(try await fixture.sync.refreshPlaylist(id: "p.1"), "la página que la enseña se entera")
        #expect(try saved()?.backgroundHex == "405060")
        #expect(try await !fixture.sync.refreshPlaylist(id: "p.1"), "y solo una vez")
    }

    /// Abrir una playlist no espera a que acabe la lectura inicial, ni aunque aún no se conozca.
    @Test func openingAPlaylistDuringTheInitialRead() async throws {
        let fixture = SyncFixture(.realSize, delay: .milliseconds(3))
        let running = Task { [sync = fixture.sync] in try await sync.sync() }
        while try fixture.library.count(of: .albums(.title)) == 0 { try await Task.sleep(for: .milliseconds(1)) }
        #expect(try await fixture.sync.refreshPlaylist(id: "p.103"))
        #expect(try fixture.library.tracks(ofPlaylist: "p.103").count == 420)
        #expect(try fixture.library.count(of: .songs(.title)) < 3_050)
        _ = try await running.value
        try fixture.checkMatchesServer()
    }

    @Test func playlistEditedWhileItIsRead() async throws {
        let fixture = try await synced()
        fixture.server.intercept { [server = fixture.server] request, _ in
            if request.contains("p.103/tracks"), request.contains("offset=200") { server.change { $0.edit(playlist: "p.103", modified: "z") { $0.tracks.removeSubrange(0..<30) } } }
            return nil
        }
        fixture.server.change { $0.edit(playlist: "p.103") { $0.tracks.swapAt(0, 1) } }
        try await fixture.sync.refreshPlaylist(id: "p.103")
        fixture.server.intercept(nil)
        try await fixture.sync.sync()
        try fixture.checkMatchesServer()
    }

    /// Una playlist borrada entre la lista y sus pistas no estropea el resto.
    @Test func playlistDeletedDuringTheSync() async throws {
        let fixture = SyncFixture(.small())
        fixture.server.intercept { request, _ in if request.contains("playlists/p.1") { throw MusicAPIError.http(status: 404, detail: nil) } else { nil } }
        try await fixture.sync.sync()
        #expect(try fixture.library.playlist(id: "p.1")?.trackCount == nil)
        #expect(try fixture.library.playlist(id: "p.2")?.trackCount == 230)
    }

    /// Una que está en la lista y nunca contesta no deja la biblioteca por leer para siempre. Se sigue
    /// pidiendo, por si vuelve.
    @Test func playlistThatIsListedButNeverFound() async throws {
        let fixture = SyncFixture(.small())
        fixture.server.intercept { request, _ in if request.contains("playlists/p.1") { throw MusicAPIError.http(status: 404, detail: nil) } else { nil } }
        #expect(try await fixture.sync.sync().isInitial)
        for _ in 0..<2 {
            // Al reabrir la app tampoco: queda escrito que ya se han pedido.
            fixture.relaunch()
            _ = fixture.server.takeRequests()
            #expect(try await !fixture.sync.sync().isInitial)
            #expect(fixture.server.takeRequests().contains { $0.contains("playlists/p.1") })
        }
        fixture.server.intercept(nil)
        fixture.clock.advance(by: 86_400)
        try await fixture.sync.sync()
        try fixture.checkMatchesServer()
    }
}
