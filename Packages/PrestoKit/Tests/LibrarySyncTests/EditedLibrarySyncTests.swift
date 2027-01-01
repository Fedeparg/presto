import Foundation
import LibraryTestSupport
import Store
import Testing
@testable import LibrarySync

/// Lo que el usuario acaba de cambiar desde Presto, visto por la sincronización que viene detrás.
@Suite struct EditedLibrarySyncTests {
    private typealias Fake = FakeAppleMusic.Content

    private func synced(_ content: Fake = .small()) async throws -> SyncFixture {
        let fixture = SyncFixture(content)
        try await fixture.sync.sync()
        _ = fixture.server.takeRequests()
        return fixture
    }

    /// Lo que Presto sabe de una canción al pulsar «Añadir a la biblioteca»: lo que enseña su fila.
    private func row(of song: FakeAppleMusic.Song) -> LibrarySongRecord {
        let number = "9" + song.id.filter(\.isNumber)
        return LibrarySongRecord(id: "a.\(number)", title: song.title, artist: song.artist, album: song.album, catalogID: number)
    }

    /// La orden entera: se ve en el acto y Apple contesta con el identificador de verdad.
    private func add(_ song: FakeAppleMusic.Song, to fixture: SyncFixture) async throws {
        let record = row(of: song)
        let token = try fixture.library.applyEdit(.addSong(record))
        var real = record
        real.id = song.id
        try await fixture.library.settleEdits(replaced: [token: .addSong(real)])
    }

    /// Las peticiones de listas enteras, sin las comprobaciones de un elemento.
    private func relists(_ fixture: SyncFixture, _ kind: String) -> Int {
        fixture.server.takeRequests().count { $0.hasPrefix("/v1/me/library/\(kind)?") && !$0.contains("limit=1&") }
    }

    // MARK: Lo añadido desde Presto acaba con los datos de Apple

    /// Apple contesta al alta con el identificador, así que la fila ya parece la suya; pero le faltan el
    /// álbum, el artista y todo lo que la fila pulsada no enseñaba.
    @Test(arguments: [false, true])
    func laCancionAñadidaLlegaConSuAlbumYSuArtista(alsoFromOutside: Bool) async throws {
        let fixture = try await synced()
        fixture.server.change { $0.addAlbum(2_000, songs: 1) }
        let song = fixture.server.content.songs[0]
        try await add(song, to: fixture)
        #expect(try fixture.library.song(id: song.id)?.albumID == nil)
        if alsoFromOutside { fixture.server.change { $0.songs.insert(Fake.song(1, album: 3, artist: 3, prefix: "z"), at: 0) } }

        try await fixture.sync.sync()
        let saved = try #require(try fixture.library.song(id: song.id))
        #expect(saved.albumID == "l.a2000" && saved.artistID == "r.2000" && saved.genre == "Pop")
        #expect(try fixture.library.albums().contains { $0.id == "l.a2000" })
        #expect(try fixture.library.albums(ofArtist: "r.2000").map(\.id) == ["l.a2000"])
        // También comprueba el orden por fecha: la recién añadida va arriba, y no al final.
        try fixture.checkMatchesServer()
        // Y con eso queda al día: la siguiente comprobación no pide ninguna lista.
        _ = fixture.server.takeRequests()
        try await fixture.sync.sync()
        #expect(fixture.server.takeRequests().count == 4)
    }

    /// Lo mismo si la app se cierra antes de sincronizar, que es cuando se pierde el diario.
    @Test func laCancionAñadidaTambienLlegaEnteraTrasCerrarLaApp() async throws {
        let fixture = try await synced()
        fixture.server.change { $0.addAlbum(2_000, songs: 1) }
        let song = fixture.server.content.songs[0]
        try await add(song, to: fixture)
        fixture.relaunch()
        try await fixture.sync.sync()
        #expect(try fixture.library.song(id: song.id)?.albumID == "l.a2000")
        try fixture.checkMatchesServer()
    }

    @Test(arguments: [false, true])
    func elAlbumAñadidoLlegaConSuFicha(relaunching: Bool) async throws {
        let fixture = try await synced()
        fixture.server.change { $0.addAlbum(2_000, songs: 3) }
        let album = fixture.server.content.albums[0]
        var record = LibraryAlbumRecord(id: "local.92000", title: album.title, artist: album.artist, dateAdded: Date(), catalogID: "92000")
        let token = try fixture.library.applyEdit(.addAlbum(record, songs: []))
        record.id = album.id
        try await fixture.library.settleEdits(replaced: [token: .addAlbum(record, songs: [])])
        #expect(try fixture.library.album(id: album.id)?.genre == nil)
        if relaunching { fixture.relaunch() }

        try await fixture.sync.sync()
        let saved = try #require(try fixture.library.album(id: album.id))
        #expect(saved.genre == "Pop" && saved.releaseDate == "2020-01-01" && saved.trackCount == 12)
        #expect(try fixture.library.notes(ofAlbum: album.id)?.contains(album.title) == true)
        try fixture.checkMatchesServer()
    }

    // MARK: Las listas de Apple van unos segundos por detrás

    /// Apple ya ha aceptado los cambios, pero sus listas siguen como antes. Releerlas enteras no traería nada.
    @Test func loQueAppleAunNoEnseñaNoProvocaReleerNada() async throws {
        let fixture = try await synced()
        let library = fixture.library
        let song = Fake.song(500, album: 2_000, artist: 2_000, prefix: "n")
        try await add(song, to: fixture)
        let album = LibraryAlbumRecord(id: "l.a3000", title: "Disco", artist: "Artista 1", dateAdded: Date(), catalogID: "93000")
        try await library.confirmEdit(library.applyEdit(.addAlbum(album, songs: [])))
        for id in ["i.s1000000", "i.s1000200"] { try await library.confirmEdit(library.applyEdit(.removeSong(.init(id: id)))) }
        for _ in 0..<2 {
            #expect(try await fixture.sync.sync().changes.isEmpty)
            #expect(fixture.server.takeRequests().count == 4)
        }
        #expect(try library.song(id: song.id) != nil && library.album(id: "l.a3000") != nil)
        #expect(try library.count(of: .songs(.title)) == 249)

        // Cuando por fin se entera, se recoge todo. Lo último que ha hecho el usuario no se pierde.
        fixture.server.change { content in
            content.albums.insert(.init(id: "l.a3000", title: "Disco", artist: "Artista 1", added: 9), at: 0)
            content.songs.removeAll { ["i.s1000000", "i.s1000200"].contains($0.id) }
            var first = song
            first.albumID = "l.a3000"
            first.artistIDs = ["r.1"]
            content.songs.insert(first, at: 0)
        }
        #expect(try await fixture.sync.sync().changes == [.albums, .songs])
        try fixture.checkMatchesServer()
    }

    /// Solo se da por explicado lo que cuadra con esos cambios: una baja hecha en otro sitio se nota.
    @Test func unaBajaDeFueraSeNotaAunqueHayaCambiosRecientes() async throws {
        let fixture = try await synced()
        try await add(Fake.song(500, album: 3, artist: 3, prefix: "n"), to: fixture)
        fixture.server.change { $0.songs.remove(at: 120) }
        try await fixture.sync.sync()
        #expect(relists(fixture, "songs") > 0)
        #expect(try fixture.library.count(of: .songs(.title)) == 250, "249 de Apple y la añadida")
    }

    /// Releer una lista que está igual no obliga a releer también los artistas porque haya algo recién añadido.
    @Test func releerLasCancionesNoArrastraALosArtistas() async throws {
        let fixture = try await synced()
        try await add(Fake.song(500, album: 3, artist: 3, prefix: "n"), to: fixture)
        try await fixture.library.write { try $0.updateSyncState(.songs) { $0.needsRelist = true } }
        try await fixture.sync.sync()
        let requests = fixture.server.takeRequests()
        #expect(requests.contains { $0.contains("library/songs?") && $0.contains("offset=200") })
        #expect(!requests.contains { $0.contains("library/artists?") })
    }
}
