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
    private func add(_ song: FakeAppleMusic.Song, to fixture: SyncFixture) throws {
        let record = row(of: song)
        let token = try fixture.library.applyEdit(.addSong(record))
        var real = record
        real.id = song.id
        try fixture.library.confirmEdit(token, replacement: .addSong(real))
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
        try add(song, to: fixture)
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
        try add(song, to: fixture)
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
        try fixture.library.confirmEdit(token, replacement: .addAlbum(record, songs: []))
        #expect(try fixture.library.album(id: album.id)?.genre == nil)
        if relaunching { fixture.relaunch() }

        try await fixture.sync.sync()
        let saved = try #require(try fixture.library.album(id: album.id))
        #expect(saved.genre == "Pop" && saved.releaseDate == "2020-01-01" && saved.trackCount == 12)
        #expect(try fixture.library.notes(ofAlbum: album.id)?.contains(album.title) == true)
        try fixture.checkMatchesServer()
    }
}
