import Foundation
import GRDB
import Testing
@testable import Store

@Suite("Cambios locales de la biblioteca")
struct LibraryEditTests {
    /// Todas las filas de todas las tablas de la biblioteca.
    private func dump(_ library: LibraryStore) throws -> [String] {
        try library.connection.read { db in
            try ["libraryAlbum", "librarySong", "librarySongExtraArtist", "libraryArtist", "libraryPlaylist", "libraryPlaylistFolder", "libraryPlaylistTrack", "libraryArtwork", "libraryFavorite", "libraryAwaitedAlbum"].flatMap { table in
                try Row.fetchAll(db, sql: "SELECT * FROM \(table) ORDER BY 1, 2").map { "\(table) \($0.description)" }
            }
        }
    }

    private func catalogSong(_ number: String, _ title: String) -> LibrarySongRecord {
        LibrarySongRecord(
            id: "a.\(number)", title: title, artist: "Artista Nuevo", album: "Disco", artwork: LibraryArtwork(urlTemplate: "https://example.com/\(number)/{w}x{h}bb.jpg"),
            durationInMillis: 1000, catalogID: number, playParameters: LibraryPlayParameters(id: number, kind: "song", isLibrary: false, catalogID: number)
        )
    }

    private func seeded() async throws -> LocalStore {
        let store = LocalStore.inMemory()
        try await store.library.write { t in
            try t.save([album("l.1", "Primero")])
            var first = song("i.1", "Uno", albumID: "l.1", track: 1, added: 1)
            first.catalogID = "1"
            first.artistIDs = ["r.1", "r.2"]
            try t.save([first, song("i.2", "Dos", albumID: "l.1", track: 2, added: 0)])
            try t.save([LibraryPlaylistRecord(id: "p.1", name: "Mía", canEdit: true)])
            try t.replaceTracks(ofPlaylist: "p.1", with: [first, song("i.2", "Dos"), song("i.3", "Solo en playlist", inLibrary: false)])
            try t.arrangePlaylists([
                .folder(id: "f.1", name: "Viajes", children: []), .playlist(id: "p.1"), .folder(id: "f.2", name: "Trabajo", children: []),
                .folder(id: "f.3", name: "Vacía", children: []),
            ])
        }
        return store
    }

    private func changes() -> [LibraryLocalChange] {
        [
            .addSong(catalogSong("50", "Nueva")),
            .addSong(catalogSong("9", "Otra")),
            .addAlbum(LibraryAlbumRecord(id: "local.70", title: "Disco", artist: "Artista Nuevo", catalogID: "70"), songs: [catalogSong("71", "Pista")]),
            .addPlaylist(LibraryPlaylistRecord(id: "local.x", name: "Recién creada", canEdit: true), isNew: true),
            .addTracks(playlist: "local.x", [.init(song: catalogSong("50", "Nueva"), copies: 1)]),
            .removeSong(.init(id: "i.1")),
            .removeAlbum(.init(id: "l.1")),
            .removeTrack(playlist: "p.1", .init(id: "i.2")),
            .renamePlaylist(id: "p.1", name: "Otro nombre"),
            .orderTracks(playlist: "p.1", ["i.3", "1"]),
            .addFolder(id: "local.f", name: "Recién hecha", parent: "f.1"),
            .movePlaylist(id: "p.1", folder: "local.f"),
            .renameFolder(id: "f.1", name: "Otra carpeta"),
            .moveFolder(id: "f.2", folder: "f.1"),
            .removeFolder(id: "f.3"),
            .setFavorite(.song, .init(id: "i.2"), true),
            .removePlaylist(.init(id: "p.1")),
        ]
    }

    @Test func cadaCambioSeDeshaceDejandoLasTablasComoEstaban() async throws {
        let store = try await seeded()
        let original = try dump(store.library)
        for change in changes() {
            // `addTracks` sobre una playlist recién creada necesita que exista.
            let before = try dump(store.library)
            let token = try store.library.applyEdit(change)
            try store.library.revertEdits([token])
            #expect(try dump(store.library) == before, "\(change)")
        }
        #expect(try dump(store.library) == original)
    }

    @Test func todosJuntosYDeshechosEnOtroOrden() async throws {
        let store = try await seeded()
        let original = try dump(store.library)
        let tokens = try changes().map { try store.library.applyEdit($0) }
        #expect(try dump(store.library) != original)
        for token in tokens.shuffled() { try store.library.revertEdits([token]) }
        #expect(try dump(store.library) == original)
        #expect(store.library.pendingEditCount == 0)
    }

    /// Lo que contesta Apple a varios, de una vez: unos cambian de identificador, otros caen y otros siguen.
    @Test func variosSeCierranDeUnaVez() async throws {
        let store = try await seeded(), library = store.library
        let added = try library.applyEdit(.addSong(catalogSong("50", "Nueva")))
        let failed = try library.applyEdit(.removeSong(.init(id: "i.1")))
        _ = try library.applyEdit(.setFavorite(.song, .init(id: "i.2"), true))
        var real = catalogSong("50", "Nueva")
        real.id = "i.50"
        try await library.settleEdits(replaced: [added: .addSong(real)], reverted: [failed])
        #expect(try Set(library.songs().map(\.id)) == ["i.1", "i.2", "i.50"])
        #expect(try library.isFavorite(.song, .init(id: "i.2")) && library.pendingEditCount == 1)
    }

    /// La que se ha marcado después de otra que Apple rechaza se queda puesta, aunque salgan a la vez del diario.
    @Test func unaFavoritaAceptadaSobreviveALaRechazadaDeAntes() async throws {
        let store = try await seeded(), library = store.library
        let rejected = try library.applyEdit(.setFavorite(.song, .init(id: "i.2"), true))
        let accepted = try library.applyEdit(.setFavorite(.song, .init(id: "i.2"), true))
        try await library.settleEdits(confirmed: [accepted], reverted: [rejected])
        #expect(try library.isFavorite(.song, .init(id: "i.2")) && library.pendingEditCount == 0)
        // Ya no está en el diario: rehacerlo no se la lleva.
        try library.revertEdits([library.applyEdit(.removeSong(.init(id: "i.1")))])
        #expect(try library.isFavorite(.song, .init(id: "i.2")))
    }

    /// Al vaciarse la biblioteca el diario empieza de cero, pero sus números siguen.
    @Test func loContestadoParaOtraBibliotecaNoTocaEsta() async throws {
        let store = try await seeded(), library = store.library
        let old = try library.applyEdit(.removeSong(.init(id: "i.1")))
        try await library.removeAll()
        #expect(try library.applyEdit(.addSong(catalogSong("50", "Nueva"))) != old)
        try await library.settleEdits(reverted: [old])
        #expect(try library.songs().map(\.id) == ["a.50"])
    }

    @Test func aplicarDosVecesNoDuplica() async throws {
        let store = try await seeded()
        for change in changes().dropLast() {
            _ = try store.library.applyEdit(change)
            let once = try dump(store.library)
            _ = try store.library.applyEdit(change)
            #expect(try dump(store.library) == once, "\(change)")
        }
    }

    @Test func seVenEnLasConsultasYEnLaBusqueda() async throws {
        let store = try await seeded()
        let library = store.library
        _ = try library.applyEdit(.addSong(catalogSong("50", "Zafiro")))
        #expect(try library.songs().map(\.title) == ["Dos", "Uno", "Zafiro"])
        #expect(try library.songs(by: .dateAdded).first?.title == "Zafiro")
        #expect(try library.search("zafi").songs.map(\.id) == ["a.50"])
        let rename = try library.applyEdit(.renamePlaylist(id: "p.1", name: "Árboles"))
        #expect(try library.search("arbol").playlists.map(\.name) == ["Árboles"])
        try library.revertEdits([rename])
        #expect(try library.search("arbol").playlists.isEmpty)
        #expect(try library.search("mía").playlists.map(\.name) == ["Mía"])
    }

    @Test func quitarUnaCancionQueEstaEnUnaPlaylistNoLaSacaDeElla() async throws {
        let store = try await seeded()
        _ = try store.library.applyEdit(.removeSong(.init(id: "i.1")))
        #expect(try store.library.songs().map(\.id) == ["i.2"])
        #expect(try store.library.tracks(ofPlaylist: "p.1").map(\.song.id) == ["i.1", "i.2", "i.3"])
    }

    @Test func quitarUnaPistaRenumera() async throws {
        let store = try await seeded()
        _ = try store.library.applyEdit(.removeTrack(playlist: "p.1", .init(id: "i.1")))
        #expect(try store.library.tracks(ofPlaylist: "p.1").map(\.position) == [0, 1])
        #expect(try store.library.tracks(ofPlaylist: "p.1").map(\.song.id) == ["i.2", "i.3"])
        #expect(try store.library.playlist(id: "p.1")?.trackCount == 2)
    }

    /// Si la app se cierra con el cambio a medias, el diario se pierde: la playlist tiene que
    /// quedar marcada para volver a leer sus pistas.
    @Test func unaPlaylistConPistasCambiadasSeVolveraALeer() async throws {
        let store = try await seeded()
        #expect(try store.library.playlistSyncState(id: "p.1")?.needsTracks == false)
        let token = try store.library.applyEdit(.removeTrack(playlist: "p.1", .init(id: "i.2")))
        #expect(try store.library.playlistSyncState(id: "p.1")?.needsTracks == true)
        try store.library.revertEdits([token])
        #expect(try store.library.playlistSyncState(id: "p.1")?.needsTracks == false)
    }

    @Test func unaEscrituraDeLaSincronizacionNoDeshaceNada() async throws {
        let store = try await seeded()
        let library = store.library
        _ = try library.applyEdit(.removeSong(.init(id: "i.2")))
        _ = try library.applyEdit(.renamePlaylist(id: "p.1", name: "Cambiada"))
        _ = try library.applyEdit(.addSong(catalogSong("50", "Nueva")))
        // El servidor aún no sabe nada y vuelve a mandar lo de antes.
        try await library.write { t in
            try t.save([song("i.2", "Dos", albumID: "l.1", track: 2, added: 0)])
            try t.save([LibraryPlaylistRecord(id: "p.1", name: "Mía", canEdit: true)])
            try t.removeAll(.songs, except: ["i.1", "i.2"])
        }
        #expect(try library.songs().map(\.title) == ["Nueva", "Uno"])
        #expect(try library.playlist(id: "p.1")?.name == "Cambiada")
    }

    @Test func alDeshacerQuedaLoQueDijoLaSincronizacionMientrasTanto() async throws {
        let store = try await seeded()
        let library = store.library
        let token = try library.applyEdit(.renamePlaylist(id: "p.1", name: "Cambiada"))
        try await library.write { try $0.save([LibraryPlaylistRecord(id: "p.1", name: "Desde el teléfono", canEdit: true)]) }
        #expect(try library.playlist(id: "p.1")?.name == "Cambiada")
        try library.revertEdits([token])
        #expect(try library.playlist(id: "p.1")?.name == "Desde el teléfono")
    }

    @Test func cuandoElServidorTraeLoAñadidoNoSaleDosVeces() async throws {
        let store = try await seeded()
        let library = store.library
        let token = try library.applyEdit(.addSong(catalogSong("50", "Nueva")))
        try await library.confirmEdit(token)
        try await library.write { t in
            var real = song("i.50", "Nueva", artist: "Artista Nuevo", added: 9)
            real.catalogID = "50"
            try t.save([real])
        }
        #expect(try library.songs().filter { $0.title == "Nueva" }.map(\.id) == ["i.50"])
    }

    @Test func loConfirmadoDejaDeImponerseAlCabo() async throws {
        let store = try await seeded()
        let library = store.library
        let token = try library.applyEdit(.renamePlaylist(id: "p.1", name: "Cambiada"))
        let favorite = try library.applyEdit(.setFavorite(.song, .init(id: "i.1"), true))
        try await library.confirmEdit(token, at: Date().addingTimeInterval(-LibraryStore.confirmedEditLifetime - 1))
        try await library.confirmEdit(favorite)
        try await library.write { _ in }
        // Se queda como estaba hasta que el servidor diga otra cosa.
        #expect(try library.playlist(id: "p.1")?.name == "Cambiada")
        try await library.write { try $0.save([LibraryPlaylistRecord(id: "p.1", name: "Desde el teléfono", canEdit: true)]) }
        #expect(try library.playlist(id: "p.1")?.name == "Desde el teléfono")
        #expect(try library.isFavorite(.song, .init(id: "i.1")))
    }

    /// Añadir a una playlist una canción de fuera no la mete en la biblioteca, ni a ella ni a su
    /// álbum: eso solo lo dice Apple, al sincronizar las canciones.
    @Test func añadirAUnaPlaylistNoMeteLaCanciónEnLaBiblioteca() async throws {
        let store = try await seeded()
        let library = store.library
        try await library.write { try $0.updateSyncState(.songs) { $0.isComplete = true } }
        try await library.confirmEdit(library.applyEdit(.addTracks(playlist: "p.1", [.init(song: catalogSong("50", "Nueva"), copies: 1)])))
        #expect(try library.tracks(ofPlaylist: "p.1").last?.song.isInLibrary == false)
        #expect(try library.membership(ofSong: .init(id: "a.50", catalogID: "50")) == nil)
        // La sincronización trae el álbum que Apple ha apuntado, y la canción solo dentro de la playlist.
        let synced = song("i.50", "Nueva", albumID: "l.50", inLibrary: false)
        try await library.write { t in
            try t.save([album("l.50", "Disco")])
            try t.replaceTracks(ofPlaylist: "p.1", with: [synced])
        }
        #expect(try library.songs().map(\.id).contains("i.50") == false && library.albums().map(\.id) == ["l.1"])
        #expect(try library.count(of: .albums(.title)) == 1 && library.count(of: .songs(.title)) == 2)
        #expect(try library.membership(ofAlbum: .init(id: "l.50")) == nil && library.membership(ofAlbum: .init(id: "l.1")) != nil)
        try await library.write { try $0.save([song("i.50", "Nueva", albumID: "l.50")]) }
        #expect(try library.count(of: .albums(.title)) == 2 && library.count(of: .songs(.title)) == 3)
    }

    @Test func soloLoSinConfirmarSeDescuentaDeLosRecuentos() async throws {
        let store = try await seeded()
        let library = store.library
        let token = try library.applyEdit(.removeSong(.init(id: "i.2")))
        #expect(try library.count(of: .songs(.title)) == 1)
        #expect(try library.syncState(.songs).storedCount == 2)
        try await library.confirmEdit(token)
        #expect(try library.syncState(.songs).storedCount == 1)
    }

    @Test func unaEscrituraQueFallaNoEstropeaElDiario() async throws {
        let store = try await seeded()
        let library = store.library
        let token = try library.applyEdit(.removeSong(.init(id: "i.2")))
        struct Boom: Error {}
        await #expect(throws: Boom.self) { try await library.write { _ in throw Boom() } }
        #expect(try library.songs().map(\.id) == ["i.1"])
        try library.revertEdits([token])
        #expect(try library.songs().map(\.id) == ["i.2", "i.1"])
    }

    @Test func alCambiarDeCuentaSeOlvidaTodo() async throws {
        let store = try await seeded()
        _ = try store.library.applyEdit(.addSong(catalogSong("50", "Nueva")))
        _ = try store.library.applyEdit(.setFavorite(.album, .init(id: "l.1"), true))
        try await store.library.useAccount("otra")
        try await store.library.write { _ in }
        #expect(try dump(store.library).isEmpty)
        #expect(store.library.pendingEditCount == 0)
    }
}
