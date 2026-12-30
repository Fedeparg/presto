import Foundation
import MusicAPI
import PrestoUI
import Store
import Testing
@testable import AppCore

/// Secciones de la barra lateral que dependen de la cuenta. Todos los datos son inventados.
@Suite struct SidebarPlaylistMappingTests {
    @Test func eachPlaylistCarriesItsThumbnailIfItHasOne() throws {
        var withArtwork = Sample.playlist("p.1", name: "Con carátula")
        var attributes = withArtwork["attributes"] as! [String: Any]
        attributes["artwork"] = Sample.artwork("p1")
        withArtwork["attributes"] = attributes
        let answers = [
            "p.playlistsroot": Sample.page([withArtwork, Sample.playlist("p.2", name: "Vacía"), Sample.folder("f.1", name: "Carpeta")]),
            "f.1": Sample.page([withArtwork]),
        ]
        let (playlists, _) = try run(SidebarRecipe()) { key in
            answers.first { key.contains($0.key) }.map { Sample.data($0.value) }
        }
        let tree = try #require(playlists)
        #expect(tree.map(\.name) == ["Con carátula", "Vacía", "Carpeta"])
        #expect(tree[0].artwork?.urlTemplate == "https://example.com/p1/{w}x{h}bb.jpg")
        #expect(tree[1].artwork == nil)
        #expect(tree[2].artwork == nil)
        #expect(tree[2].children.first?.artwork == tree[0].artwork)
    }

    /// Mientras la biblioteca local no esté completa, la rejilla sale de la API.
    @Test func allPlaylistsComesFromTheAPIBeforeTheFirstSync() throws {
        let (content, keys) = try run(try #require(Recipes.recipe(for: .libraryPlaylists) as? ListRecipe<Playlist, PageContent>)) { _ in
            Sample.data(Sample.page([Sample.playlist("p.1", name: "Una"), Sample.playlist("p.2", name: "Otra")], total: 2))
        }
        #expect(keys.count == 1 && keys[0].hasPrefix("/v1/me/library/playlists?"))
        #expect(content?.cards.map(\.title) == ["Una", "Otra"])
        #expect(content?.cards.first?.route == .playlist(id: "p.1", library: true))
    }
}
