import Foundation
import Testing
@testable import MusicAPI

/// Respuestas que Apple no documenta, con la forma que se vio con `Scripts/api-probe.sh` y datos
/// inventados (`docs/API-SIN-DOCUMENTAR.md`).
struct ProbedShapesTests {
    @Test func añadirUnVídeoDevuelveSuIdentificadorDeBiblioteca() throws {
        let added = try MusicAPIDecoder.decode(ResourceReferences.self, from: try fixture("me-library-add-music-video"))
        #expect(added.data == [ResourceReference(id: "i.FAKEVIDEO", type: "library-music-videos")])
    }

    @Test func sugerirMenosNoEsUnFavorito() throws {
        let ratings = try MusicAPIDecoder.decode(Page<Rating>.self, from: try fixture("me-rating-suggest-less")).data
        #expect(ratings.map(\.value) == [-1] && !ratings.contains(where: \.isFavorite))
    }

    @Test func losFijadosSeLeenAunqueTraiganSuSitio() throws {
        let pins = try MusicAPIDecoder.decode(Page<Resource>.self, from: try fixture("me-library-pins")).data
        #expect(pins.map(\.type) == [.libraryPlaylists, .libraryAlbums])
        #expect(pins.map(\.id) == ["p.FAKEPIN1", "l.FAKEPIN2"])
    }

    @Test func laCarpetaCreadaSeLee() throws {
        let created = try MusicAPIDecoder.decode(Page<Resource>.self, from: try fixture("me-library-folder-created")).data
        #expect(created.map(\.type) == [.libraryPlaylistFolders] && created.first?.id == "p.FAKEFOLDER")
    }

    @Test func elErrorDeSitioLlevaElCódigoGeneral() throws {
        let error = try #require(APIErrorDetail(body: try fixture("error-pin-location")))
        #expect(error.code == "50001" && error.detail?.contains("Missing location reference") == true)
    }

    /// Todavía no hay modelo para los créditos: esto fija la forma con la que habrá que escribirlo.
    @Test func losCréditosVienenEnGruposConSusPersonas() throws {
        struct Credits: Decodable {
            struct Group: Decodable {
                struct Attributes: Decodable { let kind, title: String }
                struct Relationships: Decodable {
                    let people: People
                    enum CodingKeys: String, CodingKey { case people = "credit-artists" }
                }
                struct People: Decodable { let data: [Person] }
                struct Person: Decodable {
                    struct Attributes: Decodable { let name: String; let roleNames: [String] }
                    let attributes: Attributes
                }
                let attributes: Attributes
                let relationships: Relationships
            }
            let data: [Group]
        }
        let groups = try JSONDecoder().decode(Credits.self, from: try fixture("catalog-song-credits")).data
        #expect(groups.map(\.attributes.kind) == ["performer", "composer-and-lyrics", "production-and-engineering"])
        #expect(groups.map(\.relationships.people.data.count) == [1, 2, 1])
        #expect(groups.last?.relationships.people.data.first?.attributes.roleNames.count == 2)
    }

    /// Lo que contesta Apple al pedir por su identificador una playlist ya borrada: 200, sin nombre.
    @Test func unaPlaylistBorradaNoTraeNombre() throws {
        let gone = try #require(try MusicAPIDecoder.decode(Page<Playlist>.self, from: try fixture("me-library-deleted-playlist")).data.first)
        #expect(gone.id == "p.FAKEGONE" && gone.name.isEmpty && gone.canEdit != true)
    }

    /// Es como se sabe si sigue ahí: el código de la respuesta es el mismo.
    @Test func loQueNoTraeNombreYaNoEstáEnLaBiblioteca() throws {
        let request = APIRequest.libraryPresence(.playlists, id: "p.FAKEGONE")
        #expect(request.cacheKey == "/v1/me/library/playlists/p.FAKEGONE")
        #expect(try !request.decode(try fixture("me-library-deleted-playlist")).exists)
        let folder = APIRequest.folderPresence(id: "p.FAKEFOLDER")
        #expect(folder.cacheKey == "/v1/me/library/playlist-folders/p.FAKEFOLDER")
        #expect(try folder.decode(try fixture("me-library-folder-created")).exists)
        #expect(try !folder.decode(Data(#"{"data":[]}"#.utf8)).exists)
    }
}
