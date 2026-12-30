import Foundation
import MusicAPI
import PrestoUI
import Testing
@testable import AppCore

/// Qué se destaca bajo la foto de un artista.
@Suite struct ArtistHighlightsTests {
    /// Mediodía del 30 de diciembre de 2026.
    private let now = Date(timeIntervalSince1970: 1_798_632_000)

    private func highlights(_ views: [String: Any]) throws -> ArtistHighlights? {
        let json: [String: Any] = ["id": "1", "type": "artists", "attributes": ["name": "Ana"], "views": views]
        return DisplayMapper.highlights(try Sample.decode(Artist.self, json), now: now)
    }

    private func view(_ title: String, _ data: [[String: Any]], next: String? = nil) -> [String: Any] {
        var view: [String: Any] = ["attributes": ["title": title], "data": data]
        view["next"] = next
        return view
    }

    private func album(_ id: String, date: String, songs: Int = 16) -> [String: Any] {
        ["id": id, "type": "albums", "attributes": ["name": "Disco \(id)", "artistName": "Ana", "releaseDate": date, "trackCount": songs]]
    }

    private func song(_ id: String, album: String? = "Lover", date: String? = "2019-08-23") -> [String: Any] {
        var attributes: [String: Any] = ["name": "Canción \(id)", "artistName": "Ana", "playParams": ["id": id, "kind": "song"]]
        attributes["albumName"] = album
        attributes["releaseDate"] = date
        return ["id": id, "type": "songs", "attributes": attributes]
    }

    @Test func theLatestReleaseSaysWhenAndHowManySongs() throws {
        let release = try #require(try highlights(["latest-release": view("Último lanzamiento", [album("5", date: "2026-09-24")])])?.release)
        #expect(release.heading == "Último lanzamiento")
        #expect(release.card.title == "Disco 5" && release.card.route == .album(id: "5", library: false))
        #expect(release.date?.contains("2026") == true && release.date?.contains("24") == true)
        #expect(release.detail == Strings.count("count.songs", 16))
    }

    /// Lo que Apple elige para el artista va antes que lo último que ha sacado.
    @Test func whatAppleFeaturesGoesFirst() throws {
        let playlist: [String: Any] = ["id": "pl.1", "type": "playlists", "attributes": ["name": "Ana: imprescindibles", "curatorName": "Apple Music Pop", "description": ["short": "Lo <b>mejor</b>.", "standard": "Largo"]]]
        let release = try #require(try highlights(["featured-release": view("Playlist destacada", [playlist]), "latest-release": view("Último lanzamiento", [album("5", date: "2026-09-24")])])?.release)
        #expect(release.heading == "Playlist destacada" && release.card.route == .playlist(id: "pl.1", library: false))
        #expect(release.detail == "Lo mejor." && release.date == nil)
        // La vista puede llegar vacía.
        #expect(try highlights(["featured-release": view("Playlist destacada", []), "latest-release": view("Último lanzamiento", [album("5", date: "2026-09-24")])])?.release?.card.id == "5")
    }

    @Test(arguments: [("2026-12-31", true), ("2026-12-30", false), ("2026", false)])
    func anAnnouncedAlbumIsUpcoming(date: String, isUpcoming: Bool) throws {
        let release = try #require(try highlights(["latest-release": view("Último lanzamiento", [album("5", date: date)])])?.release)
        #expect(release.heading == (isUpcoming ? Strings.text("artist.upcomingRelease") : "Último lanzamiento"))
    }

    @Test func eachSongSaysItsAlbumAndYear() throws {
        let songs = [song("1"), song("2", date: nil), song("3", album: nil), song("4", album: nil, date: nil)]
        let highlights = try #require(try highlights(["top-songs": view("Top canciones", songs, next: "/v1/catalog/es/artists/1/view/top-songs?offset=24")]))
        #expect(highlights.release == nil && highlights.title == "Top canciones")
        #expect(highlights.songs.map(\.id) == ["1", "2", "3", "4"])
        #expect(highlights.details == ["Lover · 2019", "Lover", "2019", ""])
        #expect(highlights.seeAll == .shelf(id: "artist:top-songs:1", title: "Top canciones"))
        #expect(try self.highlights(["top-songs": view("Top canciones", songs)])?.seeAll == nil)
    }

    @Test func withNeitherThereIsNoBlock() throws {
        #expect(try highlights([:]) == nil)
        #expect(try highlights(["top-songs": view("Top canciones", []), "latest-release": view("Último lanzamiento", [])]) == nil)
    }

    /// Tras una de ellas suenan las demás.
    @Test func theTopSongsAreTheQueue() throws {
        let songs = (1...5).map { song("\($0)") }
        let artist = try Sample.decode(Artist.self, ["id": "1", "type": "artists", "attributes": ["name": "Ana"], "views": ["top-songs": view("Top canciones", songs)]])
        let content = DisplayMapper.artist(artist)
        let rows = PlayableMapper.rows(in: content).rows
        try #require(rows.map(\.id) == ["1", "2", "3", "4", "5"])
        let queue = PlayableMapper.queue(startingAt: rows[2], in: content)
        #expect(queue.tracks.count == 5 && queue.start == 2)
        #expect(content.shelves.isEmpty)
    }
}
