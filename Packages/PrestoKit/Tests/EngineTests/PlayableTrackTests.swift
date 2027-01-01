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
        #expect(PlayerError(NSError(domain: PlayerError.playerDomain, code: 1), title: "X") == .notPlayable(title: "X"))
        #expect(!PlayerError.isInterruption(NSError(domain: PlayerError.playerDomain, code: 6)))
        #expect(PlayerError(PlayerError.noSubscription, title: "X") == .noSubscription)
    }

    /// Los dos con el código 6. El segundo es el que da el sistema con la cuenta sonando en otro dispositivo: no se repite.
    @Test func elCodigo6SonDosFallos() {
        func error(_ text: String?) -> PlayerError {
            PlayerError(NSError(domain: PlayerError.playerDomain, code: 6, userInfo: text.map { [NSDebugDescriptionErrorKey: $0] } ?? [:]), title: "X")
        }
        #expect(error("Prepare queue failed with unexpected start item") == .notPrepared(title: "X"))
        #expect(error("Prepare queue failed with unexpected start item").isTransient)
        for text in ["Failed to prepare to play", nil] { #expect(error(text) == .notLoaded(title: "X") && !error(text).isTransient) }
    }

    /// Si Apple lo cuenta, viene dentro de otros errores.
    @Test func laCausaSeBuscaDentroDelError() {
        func wrapped(_ domain: String, _ code: Int) -> PlayerError {
            let inner = NSError(domain: "MPCError", code: 54, userInfo: [NSUnderlyingErrorKey: NSError(domain: domain, code: code)])
            return PlayerError(NSError(domain: PlayerError.playerDomain, code: 6, userInfo: [NSUnderlyingErrorKey: inner]), title: "X")
        }
        #expect(wrapped("ICStoreServerError", 3062) == .deviceLimit && !wrapped("ICStoreServerError", 3062).isTransient)
        #expect(wrapped(NSURLErrorDomain, NSURLErrorNotConnectedToInternet) == .offline)
        #expect(wrapped(NSURLErrorDomain, NSURLErrorBadServerResponse) == .notLoaded(title: "X"))
    }

    @Test @MainActor func volumenSinObjetoInternoNoHaceNada() {
        let control = RelativeVolumeControl(className: "ClaseQueNoExiste")
        #expect(!control.isAvailable)
        control.set(0.5)
    }
}
