import Foundation
import MusicKit
import Testing
@testable import Engine
@testable import EngineTestSupport

@Suite("Pista reproducible")
struct PlayableTrackTests {
    private func json(_ t: PlayableTrack) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: t.resourceJSON()) as? [String: Any])
    }

    @Test func cancionDelCatalogoLaEntiendeMusicKit() throws {
        let song = try JSONDecoder().decode(Song.self, from: track("123").resourceJSON())
        #expect(song.id == "123")
        #expect(song.title == "123")
        #expect(song.artistName == "Artista")
        #expect(song.duration == 200)
        #expect(song.playParameters != nil)
    }

    @Test func cancionDeLaBibliotecaLlevaElIdentificadorDelCatalogo() throws {
        let t = PlayableTrack(id: "i.abc", kind: .librarySong, playParams: .init(id: "i.abc", kind: "song", catalogID: "123", isLibrary: true), title: "T")
        let params = try #require((json(t)["attributes"] as? [String: Any])?["playParams"] as? [String: Any])
        #expect(params["catalogId"] as? String == "123")
        #expect(params["isLibrary"] as? Bool == true)
        #expect(try JSONDecoder().decode(Song.self, from: t.resourceJSON()).playParameters != nil)
    }

    @Test func emisora() throws {
        let t = PlayableTrack(id: "ra.1", kind: .station, playParams: .init(id: "ra.1", kind: "radioStation"), title: "Radio")
        let station = try JSONDecoder().decode(Station.self, from: t.resourceJSON())
        #expect(station.name == "Radio")
        #expect(station.playParameters != nil)
    }

    @Test func sinPlayParamsNoEsReproducible() {
        let t = PlayableTrack(id: "1", kind: .song, playParams: nil, title: "Gris")
        #expect(!t.isPlayable)
        #expect(throws: PlayerError.notPlayable(title: "Gris")) { try t.resourceJSON() }
    }

    @Test func mismaGrabacion() {
        let catalog = track("123")
        let library = PlayableTrack(id: "i.abc", kind: .librarySong, playParams: .init(id: "i.abc", kind: "song", catalogID: "123", isLibrary: true), title: "T")
        let uploaded = PlayableTrack(id: "i.zzz", kind: .librarySong, playParams: .init(id: "i.zzz", kind: "song", isLibrary: true), title: "Mía")
        let otherUpload = PlayableTrack(id: "i.yyy", kind: .librarySong, playParams: .init(id: "i.yyy", kind: "song", isLibrary: true), title: "Otra")
        #expect(catalog.isSameRecording(as: library))
        #expect(library.isSameRecording(as: catalog))
        #expect(uploaded.isSameRecording(as: uploaded))
        #expect(!uploaded.isSameRecording(as: otherUpload))
        #expect(!uploaded.isSameRecording(as: catalog))
    }

    @Test func erroresDelFramework() {
        let interrupted = NSError(domain: PlayerError.playerDomain, code: 2)
        #expect(PlayerError.isInterruption(interrupted))
        #expect(PlayerError(NSError(domain: PlayerError.playerDomain, code: 6), title: "X") == .notPlayable(title: "X"))
        #expect(!PlayerError.isInterruption(NSError(domain: PlayerError.playerDomain, code: 6)))
        #expect(PlayerError(PlayerError.noSubscription, title: "X") == .noSubscription)
    }

    @Test @MainActor func volumenSinObjetoInternoNoHaceNada() {
        let control = RelativeVolumeControl(className: "ClaseQueNoExiste")
        #expect(!control.isAvailable)
        control.set(0.5)
    }
}
