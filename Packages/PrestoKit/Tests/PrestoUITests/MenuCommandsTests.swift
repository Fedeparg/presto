import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

private let album = Route.album(id: "70", library: false), otherAlbum = Route.album(id: "71", library: false)

@MainActor
private final class Source: PageSource {
    /// Lo que enseña cada página. La que no esté, todavía no ha llegado.
    var pages: [Route: [TrackRow]] = [
        .librarySongs: ["1", "2", "500"].map { TrackRow(id: $0, title: "Canción \($0)", artist: "Ana") },
        album: ["499", "500"].map { TrackRow(id: $0, title: "Canción \($0)", artist: "Ana") },
        otherAlbum: [TrackRow(id: "9", title: "Otra", artist: "Eva")],
    ]
    /// Las que llegan después de abrirlas.
    var late: [Route: [TrackRow]] = [:]
    var known = MusicLinks(album: album)
    var answer: MusicLinks?
    var canEditLibrary = true
    var state = LibraryMenuState(membership: .canAdd, isFavorite: false, playlists: [])

    func cachedState(for route: Route) -> PageState? { pages[route].map { PageState(content: .tracks(title: "", $0)) } }
    func states(for route: Route) -> AsyncStream<PageState> {
        let tracks = late[route]
        return AsyncStream { continuation in
            if let tracks { continuation.yield(PageState(content: .tracks(title: "", tracks))) }
            continuation.finish()
        }
    }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
    func links(of target: LibraryTarget) -> MusicLinks { known }
    func findLinks(of target: LibraryTarget) async -> MusicLinks? { answer }
    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? { state }
}

private func playing(_ id: String = "500", isLive: Bool = false, repeatMode: NowPlaying.RepeatMode = .off, isPlaying: Bool = true) -> NowPlaying {
    NowPlaying(id: "entry", trackIDs: [id], title: "Faro", artist: "Ana", isPlaying: isPlaying, duration: 200, isLive: isLive, repeatMode: repeatMode)
}

@MainActor
private func player(_ now: NowPlaying?, log: @escaping @MainActor (String) -> Void = { _ in }) -> PlayerBarModel {
    let model = PlayerBarModel(nowPlaying: now)
    model.actions = PlayerBarActions(
        togglePlayPause: { log("play") }, next: { log("next") }, previous: { log("previous") },
        // Como el motor: solo sabe pasar al modo siguiente.
        cycleRepeat: { [unowned model] in
            log("repeat")
            model.nowPlaying?.repeatMode = switch model.nowPlaying?.repeatMode { case .off: .all; case .all: .one; default: .off }
        }
    )
    return model
}

@MainActor
@Suite("Órdenes de los menús")
struct MenuCommandsTests {
    private let source = Source()

    private func root(_ route: Route = .home, _ now: NowPlaying? = playing()) -> RootModel {
        RootModel(source: source, initialRoute: route, player: player(now), isDebugPanelVisible: false)
    }

    private func selected(_ root: RootModel) -> String? { root.selectedTrack?.track.id }
    // MARK: Repetir

    @Test(arguments: RepeatChoice.allCases, RepeatChoice.allCases)
    func seEligeElModoPidiendoLosPasosQueFaltan(_ from: RepeatChoice, _ to: RepeatChoice) {
        var log: [String] = []
        let model = player(playing(repeatMode: from.mode)) { log.append($0) }
        model.setRepeatMode(to.mode)
        #expect(model.nowPlaying?.repeatMode == to.mode)
        let all = RepeatChoice.allCases
        #expect(log.count == (all.firstIndex(of: to)! - all.firstIndex(of: from)! + 3) % 3)
    }

    @Test func enDirectoNoSeCambiaElModo() {
        var log: [String] = []
        player(playing(isLive: true)) { log.append($0) }.setRepeatMode(.one)
        #expect(log.isEmpty)
    }
    // MARK: Navegación

    @Test func conLaLetraAPantallaCompletaNoSeNavega() {
        let root = root()
        root.open(album)
        root.open(otherAlbum)
        root.goBack()
        #expect(root.canNavigate && root.canGoBackFromMenu && root.canGoForwardFromMenu)
        root.toggleLyricsFullScreen()
        #expect(!root.canNavigate && !root.canGoBackFromMenu && !root.canGoForwardFromMenu)
    }
}
