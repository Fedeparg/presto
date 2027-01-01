import Foundation
import Testing
@testable import Store

@Suite("Cambios locales de carpetas, orden y fijados")
struct LibraryFolderEditTests {
    /// El árbol en una línea: «Viajes(Mar Norte()) Suelta».
    private func tree(_ library: LibraryStore) throws -> String {
        func text(_ nodes: [LibraryPlaylistNode]) -> String {
            nodes.map { node in
                guard case .folder(_, let name, let children) = node else { return node.name }
                return "\(name)(\(text(children)))"
            }.joined(separator: " ")
        }
        return try text(library.playlistTree())
    }

    private static let placement: [LibraryPlaylistPlacement] = [
        .folder(id: "f.1", name: "Viajes", children: [.playlist(id: "p.1"), .folder(id: "f.2", name: "Norte", children: [])]), .playlist(id: "p.2"),
    ]

    private func seeded() async throws -> LocalStore {
        let store = LocalStore.inMemory()
        try await store.library.write { t in
            try t.save([LibraryPlaylistRecord(id: "p.1", name: "Mar", canEdit: true), LibraryPlaylistRecord(id: "p.2", name: "Suelta", canEdit: true)])
            try t.arrangePlaylists(Self.placement)
        }
        return store
    }

    @Test func moverVaAlFinalDeLaCarpeta() async throws {
        let store = try await seeded(), library = store.library
        #expect(try tree(library) == "Viajes(Mar Norte()) Suelta")
        _ = try library.applyEdit(.movePlaylist(id: "p.2", folder: "f.1"))
        #expect(try tree(library) == "Viajes(Mar Norte() Suelta)")
        _ = try library.applyEdit(.movePlaylist(id: "p.1", folder: nil))
        #expect(try tree(library) == "Viajes(Norte() Suelta) Mar")
        _ = try library.applyEdit(.moveFolder(id: "f.2", folder: nil))
        #expect(try tree(library) == "Viajes(Suelta) Mar Norte()")
        // Donde ya estaba no se mueve.
        _ = try library.applyEdit(.movePlaylist(id: "p.1", folder: nil))
        #expect(try tree(library) == "Viajes(Suelta) Mar Norte()")
    }

    /// Sacaría de la barra lateral todo lo que lleva dentro.
    @Test func unaCarpetaNoCabeDentroDeSíMisma() async throws {
        let store = try await seeded(), library = store.library
        _ = try library.applyEdit(.moveFolder(id: "f.1", folder: "f.2"))
        _ = try library.applyEdit(.moveFolder(id: "f.1", folder: "f.1"))
        #expect(try tree(library) == "Viajes(Mar Norte()) Suelta")
    }

    @Test func soloSeBorraUnaCarpetaVacía() async throws {
        let store = try await seeded(), library = store.library
        _ = try library.applyEdit(.removeFolder(id: "f.1"))
        #expect(try tree(library) == "Viajes(Mar Norte()) Suelta")
        _ = try library.applyEdit(.removeFolder(id: "f.2"))
        #expect(try tree(library) == "Viajes(Mar) Suelta")
    }

    /// Apple tarda hasta 17 s en enseñar el cambio: lo que mande mientras no lo deshace, ni antes ni después de aceptarlo.
    @Test func laSincronizaciónNoDevuelveNadaASuSitio() async throws {
        let store = try await seeded(), library = store.library
        let moved = try library.applyEdit(.movePlaylist(id: "p.2", folder: "f.1")), renamed = try library.applyEdit(.renameFolder(id: "f.1", name: "Mundo"))
        let expected = "Mundo(Mar Norte() Suelta)"
        for _ in 0..<2 {
            try await library.write { _ = try $0.arrangePlaylists(Self.placement) }
            #expect(try tree(library) == expected)
            try await library.settleEdits(confirmed: [moved, renamed])
        }
        // Rechazado, vuelve a donde lo tiene Apple.
        let rejected = try library.applyEdit(.movePlaylist(id: "p.1", folder: nil))
        try library.revertEdits([rejected])
        #expect(try tree(library) == expected)
    }

    /// Lo que se ha metido en una carpeta antes de saber su identificador sigue dentro cuando llega.
    @Test func laCarpetaReciénCreadaCambiaDeIdentificadorConLoQueLlevaDentro() async throws {
        let store = try await seeded(), library = store.library
        _ = try library.applyEdit(.addFolder(id: "local.a", name: "Nueva", parent: nil))
        _ = try library.applyEdit(.movePlaylist(id: "p.2", folder: "local.a"))
        _ = try library.applyEdit(.moveFolder(id: "f.2", folder: "local.a"))
        try await library.renameEditedPlaylist(from: "local.a", to: "p.real")
        #expect(try tree(library) == "Viajes(Mar) Nueva(Suelta Norte())")
        #expect(library.canonicalPlaylistID("local.a") == "p.real")
        #expect(try library.playlistTree().map(\.id) == ["f.1", "p.real"])
    }

    // MARK: - Orden de las canciones

    private func playlist(_ ids: [String]) async throws -> LocalStore {
        let store = LocalStore.inMemory()
        try await store.library.write { t in
            try t.save([LibraryPlaylistRecord(id: "p.1", name: "Mía", canEdit: true)])
            try t.replaceTracks(ofPlaylist: "p.1", with: ids.map { song($0, $0, inLibrary: false) })
        }
        return store
    }

    private func tracks(_ library: LibraryStore) throws -> [String] { try library.tracks(ofPlaylist: "p.1").map(\.song.id) }

    @Test func lasCancionesCambianDeOrdenYVuelven() async throws {
        let store = try await playlist(["i.1", "i.2", "i.1", "i.3"]), library = store.library
        let token = try library.applyEdit(.orderTracks(playlist: "p.1", ["i.3", "i.1", "i.1", "i.2"]))
        #expect(try tracks(library) == ["i.3", "i.1", "i.1", "i.2"])
        #expect(try library.tracks(ofPlaylist: "p.1").map(\.position) == [0, 1, 2, 3])
        // Si la app se cierra ahora, hay que volver a leerla.
        #expect(try library.playlistSyncState(id: "p.1")?.needsTracks == true)
        try library.revertEdits([token])
        #expect(try tracks(library) == ["i.1", "i.2", "i.1", "i.3"])
        #expect(try library.playlistSyncState(id: "p.1")?.needsTracks == false)
    }

    /// El orden es sobre lo que hubiera: si la sincronización trae otras canciones, ni se pierden ni se inventan.
    @Test func ordenarNoQuitaNiAñadeCanciones() async throws {
        let store = try await playlist(["i.1", "i.2", "i.3"]), library = store.library
        _ = try library.applyEdit(.orderTracks(playlist: "p.1", ["i.3", "i.2", "i.1"]))
        try await library.write { t in try t.replaceTracks(ofPlaylist: "p.1", with: ["i.1", "i.3", "i.9"].map { song($0, $0, inLibrary: false) }) }
        #expect(try tracks(library) == ["i.3", "i.1", "i.9"])
    }

    /// Han puesto otro orden en otro dispositivo: el de aquí deja de imponerse, menos si aún está por confirmar.
    @Test func elOrdenConfirmadoSePuedeOlvidar() async throws {
        let store = try await playlist(["i.1", "i.2", "i.3"]), library = store.library
        let first = try library.applyEdit(.orderTracks(playlist: "p.1", ["i.3", "i.2", "i.1"]))
        #expect(try await !library.forgetConfirmedOrders(ofPlaylist: "p.1"))
        try await library.confirmEdit(first)
        #expect(try await !library.forgetConfirmedOrders(ofPlaylist: "p.2") && tracks(library) == ["i.3", "i.2", "i.1"])
        let name = try library.applyEdit(.renamePlaylist(id: "p.1", name: "Otra"))
        try await library.confirmEdit(name)
        #expect(try await library.forgetConfirmedOrders(ofPlaylist: "p.1"))
        #expect(try tracks(library) == ["i.1", "i.2", "i.3"] && library.playlist(id: "p.1")?.name == "Otra")
        _ = try library.applyEdit(.orderTracks(playlist: "p.1", ["i.2", "i.1", "i.3"]))
        #expect(try await !library.forgetConfirmedOrders(ofPlaylist: "p.1") && tracks(library) == ["i.2", "i.1", "i.3"])
    }

    // MARK: - Fijados

    private struct Pin: Equatable { var id: String }

    private func pins(_ library: LibraryStore, over apple: [String]) -> [String] {
        library.withPinEdits(apple.map(Pin.init), id: \.id) { Pin(id: $0.id) }.map(\.id)
    }

    private func record(_ id: String) -> LibraryPinRecord { LibraryPinRecord(id: id, kind: .album, title: id) }

    @Test func losFijadosSeCambianEncimaDeLaListaDeApple() async throws {
        let library = LocalStore.inMemory().library
        _ = try library.applyEdit(.pin(record("c")))
        #expect(pins(library, over: ["a", "b"]) == ["a", "b", "c"])
        _ = try library.applyEdit(.movePin(id: "c", after: nil))
        #expect(pins(library, over: ["a", "b"]) == ["c", "a", "b"])
        _ = try library.applyEdit(.movePin(id: "c", after: "a"))
        #expect(pins(library, over: ["a", "b"]) == ["a", "c", "b"])
        let unpinned = try library.applyEdit(.unpin(id: "a"))
        #expect(pins(library, over: ["a", "b"]) == ["c", "b"])
        // Cuando Apple ya lo trae, no cambia nada.
        #expect(pins(library, over: ["c", "b"]) == ["c", "b"])
        try library.revertEdits([unpinned])
        #expect(pins(library, over: ["a", "b"]) == ["a", "c", "b"])
    }

    /// Lo aceptado se impone hasta que llega una lista pedida después; a partir de ahí manda Apple.
    @Test func conUnaListaNuevaDeAppleSeOlvidaLoConfirmado() async throws {
        let library = LocalStore.inMemory().library
        let now = Date(timeIntervalSince1970: 1000)
        let old = try library.applyEdit(.pin(record("c")))
        try await library.confirmEdit(old, at: now)
        _ = try library.applyEdit(.unpin(id: "a"))
        library.forgetPinEdits(confirmedBefore: now)
        #expect(pins(library, over: ["a"]) == ["c"])
        library.forgetPinEdits(confirmedBefore: now.addingTimeInterval(1))
        // Lo que está a medias sigue puesto.
        #expect(pins(library, over: ["a", "b"]) == ["b"])
        #expect(library.pendingEditCount == 1)
    }
}
