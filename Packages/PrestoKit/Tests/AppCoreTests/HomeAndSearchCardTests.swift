import Foundation
import MusicAPI
import PrestoUI
import Testing
@testable import AppCore

/// Antetítulos de Inicio, fichas de Buscar y lo que ofrece el menú de un artista.
@Suite struct HomeAndSearchCardTests {
    private func recommendations(display: String, decorations: [String] = []) throws -> [Recommendation] {
        let json = """
        {"data": [{"id": "r", "type": "personal-recommendation", "attributes": {"title": {"stringForDisplay": "Para ti"}, "display": {"kind": "\(display)", "decorations": \(decorations)}, "hasSeeAll": false}, "relationships": {"contents": {"data": [
            {"id": "pl.pm-1", "type": "playlists", "attributes": {"name": "Mix", "playlistType": "personal-mix"}, "meta": {"reason": {"stringForDisplay": "Porque sí"}}},
            {"id": "pl.2", "type": "playlists", "attributes": {"name": "Lista de Apple", "playlistType": "editorial"}},
            {"id": "ra.u-3", "type": "stations", "attributes": {"name": "Emisora de Ana", "kind": "user", "playParams": {"id": "ra.u-3", "kind": "radioStation"}}},
            {"id": "ra.4", "type": "stations", "attributes": {"name": "Marta y similares", "kind": "artistSeeded", "playParams": {"id": "ra.4", "kind": "radioStation"}}},
            {"id": "5", "type": "albums", "attributes": {"name": "Azotea", "artistName": "Ana"}}
        ]}}}]}
        """
        return try MusicAPIDecoder.decode(Page<Recommendation>.self, from: Data(json.utf8)).data
    }

    private func home() throws -> [Shelf] {
        let rows = try MusicAPIDecoder.decode(Page<Recommendation>.self, from: try fixture("me-home")).data
        guard case .shelves(_, let shelves) = DisplayMapper.home(rows, title: "Inicio") else { return [] }
        return shelves
    }

    @Test func homeKeepsTheOrderOfAppleAndSkipsWhatPrestoCannotOpen() throws {
        let shelves = try home()
        // Sin «Concerts»: lo único que trae sin ubicación es un enlace a la web para elegirla.
        #expect(shelves.map(\.title) == ["Top Picks for You", "Recently Played", "Playlists Made for You", "Exclusive DJ Mix", "Replay: Your Top Music"])
        #expect(shelves.map(\.style) == [.largeCards, .cards, .largeCards, .largeCards, .largeCards])
        #expect(shelves.map { $0.seeAll != nil } == [false, true, false, false, false])
        // Del Replay, sus playlists y el enlace que lleva a una sala; su web, no.
        #expect(shelves[4].items.map(\.title) == ["Replay 2026", "Fiesta"])
        #expect(shelves[4].items[1].route == ShelfSource.room(id: "6800001").route(title: "Fiesta"))
        #expect(shelves.flatMap(\.items).allSatisfy { $0.route != nil || $0.playable != nil })
    }

    @Test func theLargeCardsSayWhyTheyAreThereWithTheWordsOfApple() throws {
        let shelves = try home()
        #expect(shelves[0].items.map(\.badge) == ["We Recommend", "Mood for You", "Made for You", "New Release", "Featuring Kobo Lane", "Trending"])
        // «Playlists Made for You» ya lo dice en su título, y Apple no pide el motivo.
        #expect(shelves[2].items.allSatisfy { $0.badge == nil })
        #expect(shelves[3].items.map(\.badge) == [nil])
    }

    @Test func personalMixesShowTheirArtistsInsteadOfTheirName() throws {
        let shelves = try home()
        #expect(shelves[0].items.map(\.showsTitle) == [true, true, false, true, true, true])
        #expect(shelves[0].items.map(\.subtitle) == [
            "DJ sets, live from the studio.", "Music to stay in the zone.", "Night Tram, Kobo Lane and more", "Ana Ruiz", nil, "The tracks that made our year.",
        ])
        // El nombre sigue en la tarjeta, para VoiceOver y la ayuda.
        #expect(shelves[0].items[2].title == "Heavy Rotation")
        // También las listas de éxitos y los Replay.
        #expect(shelves[2].items.map(\.showsTitle) == [false, false])
        #expect(shelves[4].items[0].showsTitle == false && shelves[4].items[0].subtitle == "Ana Ruiz, Kobo Lane and more")
    }

    /// As in Music: the small cards of Home never move, and the large ones only with their vertical video.
    @Test func onHomeOnlyTheLargeCardsCanMove() throws {
        let shelves = try home()
        let small = shelves.filter { $0.style == .cards }.flatMap(\.items), large = shelves.filter { $0.style == .largeCards }.flatMap(\.items)
        #expect(!small.isEmpty && small.allSatisfy { $0.motion == nil })
        let moving = large.compactMap(\.motion)
        #expect(moving.allSatisfy { $0.needsTallVideo })
        #expect(moving.contains { $0.kind == .playlist } && moving.contains { $0.kind == .station })
    }

    @Test func whatIsOnAirSaysWhen() throws {
        let live = try #require(try home().first?.items.first)
        let during = try #require(APIDate.timestamp("2026-06-15T12:00:00Z")), after = try #require(APIDate.timestamp("2026-06-15T18:00:01Z")), before = try #require(APIDate.timestamp("2026-06-15T07:59:59Z"))
        #expect(live.isLive(at: during) && !live.isLive(at: after) && !live.isLive(at: before))
        #expect(live.playable == .station(id: "ra.900", isLive: true))
        #expect(live.artwork?.urlTemplate.contains("fin-tall") == true && live.artwork?.height == 2240)
        // Una emisora que está siempre en antena no lo anuncia.
        #expect(try home()[1].items.allSatisfy { !$0.isLive(at: during) })
    }

    @Test func theExclusiveMixBringsItsOwnImageAndSentence() throws {
        let card = try #require(try home()[3].items.first)
        #expect(card.title == "Año nuevo (DJ Mix)" && card.showsTitle && card.isExplicit)
        #expect(card.subtitle == "A colossal mix.")
        #expect(card.artwork?.urlTemplate.contains("mix-tall") == true)
        #expect(card.route == .album(id: "102", library: false))
    }

    @Test func aRecentStationIsNotMistakenForAnArtist() throws {
        #expect(try home()[1].items.map(\.subtitle) == ["Night Tram", Strings.text("card.radioStation"), "Apple Music"])
    }

    /// Lo que guardó una versión anterior no trae ni motivos ni artistas: no se inventan, y se queda el nombre.
    @Test func anOldAnswerStillOpens() throws {
        guard case .shelves(_, let shelves) = DisplayMapper.home(try recommendations(display: "MusicNotesHeroShelf"), title: "Inicio") else { return #expect(Bool(false)) }
        #expect(shelves[0].style == .largeCards && shelves[0].items.count == 5)
        #expect(shelves[0].items.allSatisfy { $0.badge == nil && $0.showsTitle && !$0.title.isEmpty })
    }

    /// Una tarjeta que no hace nada al pulsarla no sale. Lo de la biblioteca sí: es del usuario.
    @Test func whatLeadsNowhereIsNotPainted() throws {
        func card(_ type: String, _ attributes: [String: Any]) throws -> MediaCard? {
            DisplayMapper.card(try Sample.decode(Resource.self, ["id": "1", "type": type, "attributes": attributes] as [String: Any]))
        }
        let video: [String: Any] = ["id": "1", "kind": "musicVideo"], station: [String: Any] = ["id": "1", "kind": "radioStation"]
        let room: [String: Any] = ["url": "https://music.apple.com/WebObjects/MZStore.woa/wa/viewMultiRoom?fcId=68"]
        #expect(try card("music-videos", ["name": "Faro", "playParams": video])?.shape == .wide)
        #expect(try card("music-videos", ["name": "Faro"]) == nil)
        #expect(try card("uploaded-videos", ["name": "Faro", "playParams": video]) == nil)
        #expect(try card("library-music-videos", ["name": "Faro"]) != nil)
        #expect(try card("stations", ["name": "Faro", "playParams": station]) != nil)
        #expect(try card("stations", ["name": "Faro"]) == nil)
        // Un directo de vídeo, lo diga donde lo diga.
        #expect(try card("stations", ["name": "Faro", "mediaKind": "video", "playParams": station]) == nil)
        #expect(try card("stations", ["name": "Faro", "playParams": station.merging(["mediaType": 1]) { $1 }]) == nil)
        #expect(try card("editorial-items", ["plainEditorialNotes": ["name": "Fiesta"], "link": room]) != nil)
        #expect(try card("editorial-items", ["link": room]) == nil)
    }

    /// Apple manda el motivo también donde no quiere que se enseñe: lo dice la fila.
    @Test func theReasonIsShownOnlyWhereAppleAsksForIt() throws {
        func badges(_ decorations: [String]) throws -> [String?] {
            guard case .shelves(_, let shelves) = DisplayMapper.home(try recommendations(display: "MusicNotesHeroShelf", decorations: decorations), title: "") else { return [] }
            return shelves[0].items.map(\.badge)
        }
        #expect(try badges(["explanation"]) == ["Porque sí", nil, nil, nil, nil])
        #expect(try badges([]).allSatisfy { $0 == nil })
    }

    @Test func theOrdinaryOnesDoNot() throws {
        guard case .shelves(_, let shelves) = DisplayMapper.home(try recommendations(display: "MusicCoverShelf"), title: "Inicio") else { return #expect(Bool(false)) }
        #expect(shelves[0].items.count == 5 && shelves[0].items.allSatisfy { $0.badge == nil })
    }
}
