import Foundation
import Testing
@testable import MusicAPI

@Suite struct EditorialVideoTests {
    private func decode(_ type: String, _ videos: String?) throws -> EditorialVideos {
        let attributes = videos.map { #""attributes": {"editorialVideo": \#($0)}"# } ?? #""attributes": {}"#
        let page = try MusicAPIDecoder.decode(Page<EditorialVideos>.self, from: Data(#"{"data":[{"id":"1","type":"\#(type)",\#(attributes)}]}"#.utf8))
        return try #require(page.data.first)
    }

    private func clip(_ name: String) -> String { #"{"video":"https://example.com/\#(name).m3u8","previewFrame":{"url":"https://example.com/{w}x{h}bb.jpg"}}"# }

    @Test func asksOnlyForTheVideos() {
        let request = APIRequest.editorialVideos(.albums, id: "42")
        #expect(request.path == "/v1/catalog/{storefront}/albums/42")
        #expect(request["extend"] == "editorialVideo" && request["fields[albums]"] == "editorialVideo")
        #expect(request["omit[resource]"] == "autos")
        #expect(!request.requiresUserToken)
        #expect(APIRequest.editorialVideos(.artists, id: "7")["fields[artists]"] == "editorialVideo")
    }

    /// La página no los pide: ni engorda ni cambia de clave de caché.
    @Test func pagesDoNotAskForVideos() {
        #expect(!APIRequest.catalogAlbumPage(id: "1").cacheKey.contains("editorialVideo"))
        #expect(!APIRequest.catalogPlaylistPage(id: "pl.1").cacheKey.contains("editorialVideo"))
        #expect(!APIRequest.catalogArtistPage(id: "1").cacheKey.contains("editorialVideo"))
    }

    @Test func eachPageHasItsVideo() throws {
        let album = try decode("albums", "{\"motionSquareVideo1x1\":\(clip("a")),\"motionDetailSquare\":\(clip("b")),\"motionDetailTall\":\(clip("c"))}")
        #expect(album.header?.lastPathComponent == "b.m3u8")
        #expect(try decode("playlists", "{\"motionSquareVideo1x1\":\(clip("a"))}").header?.lastPathComponent == "a.m3u8")
        let artist = try decode("artists", "{\"motionArtistSquare1x1\":\(clip("a")),\"motionArtistWide16x9\":\(clip("b")),\"motionArtistFullscreen16x9\":\(clip("c"))}")
        #expect(artist.header?.lastPathComponent == "c.m3u8")
        #expect(artist.playlists.count == 3)
    }

    @Test func aVerticalVideoIsNotValidForASquareHeader() throws {
        #expect(try decode("albums", "{\"motionTallVideo3x4\":\(clip("a"))}").header == nil)
        #expect(try decode("artists", "{\"motionArtistSquare1x1\":\(clip("a"))}").header == nil)
    }

    @Test func withoutVideosOrWithStrangeOnesThereIsNone() throws {
        #expect(try decode("albums", nil).header == nil)
        #expect(try decode("albums", "{}").header == nil)
        #expect(try decode("albums", "[]").header == nil)
        #expect(try decode("albums", #"{"motionDetailSquare":{"video":"file:///etc/hosts"}}"#).header == nil)
        #expect(try decode("albums", #"{"motionDetailSquare":{"video":""}}"#).header == nil)
    }
}
