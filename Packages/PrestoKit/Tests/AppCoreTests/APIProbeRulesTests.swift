// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import Foundation
import Testing
@testable import AppCore

/// La sonda de la API escribe en la cuenta de verdad: aquí se comprueba, sin red, que solo puede tocar lo suyo.
struct APIProbeRulesTests {
    private static let before = ProbeSnapshot(
        songs: ["i.suya": "111111"], albums: ["l.suyo"], artists: ["r.suyo": "222222"], videos: ["i.video": "333333"],
        playlists: ["p.suya": "2026-01-01T00:00:00Z", "p.dentro": "2026-01-02T00:00:00Z"],
        tree: ["p.playlistsroot": ["p.suya", "p.carpeta"], "p.carpeta": ["p.dentro"]], pins: ["p.suya", "l.suyo"]
    )

    private static var permit: ProbePermit {
        var permit = ProbePermit(token: "ABC123", outsiders: ["444444"], invented: ["i.inventado"])
        _ = permit.claim("p.mia", before: before)
        _ = permit.claim("p.micarpeta", before: before)
        return permit
    }

    private static func parent(_ id: String) -> [String: Any] { ["data": [["id": id, "type": "library-playlist-folders"]]] }

    @Test func lasLecturasSueltasSoloSalenHaciaLaAPIYSeGuardanEnSuCarpeta() throws {
        func list(_ name: String, _ path: String) throws -> [ProbeReading] {
            try ProbeReading.list(from: Data(#"[{"name":"\#(name)","path":"\#(path)","query":{"name":"listen-now"}}]"#.utf8))
        }
        #expect(try list("portada", "/v1/me/recommendations") == [ProbeReading(name: "portada", path: "/v1/me/recommendations", query: ["name": "listen-now"])])
        for (name, path) in [("../fuera", "/v1/me/recommendations"), ("", "/v1/x"), ("a", "https://example.com/v1/"), ("a", "//example.com"), ("a", "/v1/../otra"), ("a", "/v1/x?y=1")] {
            #expect(throws: ProbeReading.Refused.self, "\(name) \(path)") { try list(name, path) }
        }
    }

    @Test func nadaDeLaCuentaSePuedeApuntarComoDeLaPrueba() {
        var permit = ProbePermit(token: "ABC123")
        for id in ["i.suya", "l.suyo", "r.suyo", "i.video", "p.suya", "p.dentro", "p.carpeta", "p.playlistsroot", ""] {
            let isMine = permit.claim(id, before: Self.before)
            #expect(!isMine, "\(id)")
        }
        #expect(permit.mine.isEmpty)
        let isMine = permit.claim("p.nueva", before: Self.before)
        #expect(isMine && permit.mine == ["p.nueva"])
    }

    @Test func loDeLaPruebaSeCreaSeMueveYSeBorra() {
        let permit = Self.permit, name: [String: Any] = ["name": "Prueba Presto ABC123 carpeta"]
        #expect(permit.refusal("POST", "/v1/me/library/playlist-folders", body: ["attributes": name]) == nil)
        #expect(permit.refusal("POST", "/v1/me/library/playlists", body: ["attributes": name, "relationships": ["parent": Self.parent("p.micarpeta")]]) == nil)
        #expect(permit.refusal("PUT", "/v1/me/library/playlists/p.mia/parent", body: Self.parent("p.micarpeta")) == nil)
        #expect(permit.refusal("PUT", "/v1/me/library/playlists/p.mia/parent", body: Self.parent("p.playlistsroot")) == nil)
        #expect(permit.refusal("PATCH", "/v1/me/library/playlist-folders/p.micarpeta", body: ["attributes": name]) == nil)
        #expect(permit.refusal("DELETE", "/v1/me/library/playlist-folders/p.micarpeta") == nil)
        #expect(permit.refusal("DELETE", "/v1/me/library/music-videos/i.inventado") == nil)
        #expect(permit.refusal("POST", "/v1/me/library/pins/p.mia", query: ["after": "p.suya"]) == nil)
        #expect(permit.refusal("DELETE", "/v1/me/library/pins/p.mia") == nil)
        #expect(permit.refusal("POST", "/v1/me/library", query: ["ids[music-videos]": "444444", "representation": "ids"]) == nil)
        #expect(permit.refusal("PUT", "/v1/me/ratings/songs/444444", body: ["type": "rating", "attributes": ["value": -1]]) == nil)
        for kind in ["songs", "albums", "playlists"] { #expect(permit.refusal("DELETE", "/v1/me/ratings/\(kind)/444444") == nil) }
    }

    @Test func loQueYaEstabaNoSeToca() {
        let permit = Self.permit, name: [String: Any] = ["name": "Prueba Presto ABC123"]
        for path in ["playlists/p.suya", "playlist-folders/p.carpeta", "music-videos/i.video", "pins/p.suya", "pins/l.suyo", "songs/i.suya", "albums/l.suyo", "playlist-folders/p.playlistsroot"] {
            #expect(permit.refusal("DELETE", "/v1/me/library/\(path)") != nil, "\(path)")
        }
        #expect(permit.refusal("PUT", "/v1/me/library/playlists/p.suya/parent", body: Self.parent("p.micarpeta")) != nil)
        #expect(permit.refusal("PUT", "/v1/me/library/playlists/p.mia/parent", body: Self.parent("p.carpeta")) != nil)
        #expect(permit.refusal("PATCH", "/v1/me/library/playlist-folders/p.carpeta", body: ["attributes": name]) != nil)
        #expect(permit.refusal("POST", "/v1/me/library/pins/p.suya", query: ["after": "top"]) != nil)
        for kind in ["songs", "albums", "playlists"] { #expect(permit.refusal("DELETE", "/v1/me/ratings/\(kind)/111111") != nil) }
        #expect(permit.refusal("DELETE", "/v1/me/ratings/artists/444444") != nil)
        #expect(permit.refusal("POST", "/v1/me/library", query: ["ids[music-videos]": "444444,555555", "representation": "ids"]) != nil)
        // Una canción solo se marca con «sugerir menos»: un favorito entraría en su playlist de favoritas.
        #expect(permit.refusal("PUT", "/v1/me/ratings/songs/444444", body: ["type": "rating", "attributes": ["value": 1]]) != nil)
    }

    @Test func nadaFueraDeLoPrevistoSale() {
        let permit = Self.permit
        #expect(permit.refusal("POST", "/v1/me/library/playlists", body: ["attributes": ["name": "Otra"]]) != nil)
        #expect(permit.refusal("POST", "/v1/me/library/playlists", body: ["attributes": ["name": "Prueba Presto ABC123"], "relationships": ["tracks": ["data": []]]]) != nil)
        #expect(ProbePermit().refusal("POST", "/v1/me/library/playlists", body: ["attributes": ["name": "Prueba Presto "]]) != nil)
        #expect(permit.refusal("DELETE", "/v1/me/library/playlists/p.mia/../p.suya") != nil)
        #expect(permit.refusal("DELETE", "/v1/me/library/playlists/p.mia", query: ["ids": "p.suya"]) != nil)
        #expect(permit.refusal("POST", "/v1/me/favorites", query: ["ids[songs]": "444444"]) != nil)
        #expect(permit.refusal("DELETE", "/v1/catalog/es/songs/444444") != nil)
    }

    @Test func laComparaciónVeLoQueSobraLoQueFaltaYElOrden() {
        let before = Self.before
        #expect(before.differences(to: before).isEmpty)
        #expect(before.counts == .init(songs: 1, albums: 1, artists: 1, videos: 1, playlists: 2, folders: 1, pins: 2))
        var now = before
        now.pins.reverse()
        #expect(before.differences(to: now) == ["fijados: otro orden"])
        now = before
        now.videos["i.otro"] = ""
        now.artists = [:]
        #expect(before.differences(to: now) == ["artistas: faltan 1", "vídeos: 1 de más"])
        now = before
        now.tree["p.carpeta"] = []
        now.tree["p.playlistsroot"] = ["p.suya", "p.carpeta", "p.dentro"]
        #expect(Set(before.differences(to: now)) == ["raíz de playlists: otro contenido", "una carpeta: otro contenido"])
        now = before
        now.playlists["p.suya"] = "2026-12-31T00:00:00Z"
        #expect(before.differences(to: now) == ["playlists con otra fecha de cambio: 1"])
    }

    /// Lo que se escribe en el informe son claves y tipos, no lo que dice la respuesta.
    @Test func laFormaDeUnaRespuestaNoCopiaLoQueTrae() throws {
        let body = #"""
        {"data":[{"id":"p.AbC123","type":"library-playlists","href":"/v1/me/library/playlists/p.AbC123","attributes":{"name":"Secreta","canEdit":true,"dateAdded":"2026-01-01T00:00:00Z","trackCount":12,"artwork":{"url":"https://ejemplo.invalid/a.jpg"}}},
        {"id":"1234567","type":"songs","attributes":{"name":"Otra","canEdit":false,"genreNames":[]}}],"next":null}
        """#
        let lines = JSONShape.lines(try JSONSerialization.jsonObject(with: Data(body.utf8)))
        #expect(lines == [
            "data[].attributes.artwork.url: URL", "data[].attributes.canEdit: no | sí", "data[].attributes.dateAdded: fecha",
            "data[].attributes.genreNames[]: lista vacía", "data[].attributes.name: texto", "data[].attributes.trackCount: número",
            "data[].href: ruta", "data[].id: id numérico | id p.…", "data[].type: «library-playlists» | «songs»", "next: null",
        ])
        #expect(JSONShape.anonymous("after=0F8FAD5B-D9CB-469F-A165-70867728950E") == "after={uuid}")
        #expect(JSONShape.anonymous("/v1/me/library/playlists/p.AbC123/parent ra.1234567 p.playlistsroot 1234567") == "/v1/me/library/playlists/p.{id}/parent ra.{id} p.playlistsroot {id}")
    }
}
#endif
