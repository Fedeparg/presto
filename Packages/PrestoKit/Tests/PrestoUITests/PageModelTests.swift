import Foundation
import Testing
@testable import PrestoUI

@MainActor
private final class FakeSource: PageSource {
    var cached: PageState?
    private(set) var subscriptions = 0
    private(set) var cancellations = 0
    private(set) var reloads: [Route] = []
    private(set) var continuation: AsyncStream<PageState>.Continuation?

    func cachedState(for route: Route) -> PageState? { cached }
    func states(for route: Route) -> AsyncStream<PageState> {
        subscriptions += 1
        return AsyncStream { continuation in
            self.continuation = continuation
            continuation.onTermination = { reason in
                if case .cancelled = reason { Task { @MainActor in self.cancellations += 1 } }
            }
        }
    }
    func prefetch(_ route: Route) {}
    func reload(_ route: Route) { reloads.append(route) }
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
}

private func tracks(_ ids: [String]) -> PageContent {
    .tracks(title: "Songs", ids.map { TrackRow(id: $0, title: $0, artist: "A") })
}

/// Espera a que se cumpla una condición que depende de otras tareas.
@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@MainActor
struct PageModelTests {
    @Test func paintsTheCacheImmediately() {
        let source = FakeSource()
        source.cached = PageState(content: tracks(["a"]), isRefreshing: true)
        #expect(PageModel(route: .librarySongs, source: source).state.content == tracks(["a"]))
    }

    @Test func withoutCacheItWaitsAsRefreshing() {
        let page = PageModel(route: .librarySongs, source: FakeSource())
        #expect(page.state.content == nil)
        #expect(page.state.isRefreshing)
    }

    @Test func followsTheSourceAndCancelsWhenLeaving() async {
        let source = FakeSource()
        let page = PageModel(route: .librarySongs, source: source)
        page.activate(paint: nil)
        source.continuation?.yield(PageState(content: tracks(["a", "b"])))
        #expect(await eventually { page.state.content == tracks(["a", "b"]) })
        page.deactivate()
        #expect(await eventually { source.cancellations == 1 })
        // Lo que ya se había pintado sigue ahí para volver atrás.
        #expect(page.state.content == tracks(["a", "b"]))
        page.activate(paint: nil)
        #expect(source.subscriptions == 2)
        page.deactivate()
    }

    @Test func reloadingAsksTheSourceAndKeepsTheContent() async {
        let source = FakeSource()
        source.cached = PageState(content: tracks(["a"]))
        let root = RootModel(source: source, initialRoute: .librarySongs, isDebugPanelVisible: false)
        root.start()
        root.reloadPage()
        #expect(source.reloads == [.librarySongs])
        let page = root.page(for: root.navigation.current)
        #expect(page.state.content == tracks(["a"]))
        source.continuation?.yield(PageState(content: tracks(["b"])))
        #expect(await eventually { page.state.content == tracks(["b"]) })
        root.stop()
    }

    @Test func releasedContentComesBackFromTheCache() {
        let source = FakeSource()
        source.cached = PageState(content: tracks(["a"]))
        let page = PageModel(route: .librarySongs, source: source)
        page.scrollOffset = 400
        page.releaseContent()
        #expect(page.state.content == nil)
        page.activate(paint: nil)
        #expect(page.state.content == tracks(["a"]))
        #expect(page.scrollOffset == 400)
        page.deactivate()
    }

    /// Lo elegido se guarda por posiciones: sin su lista, al volver serían otras canciones.
    @Test func lasElegidasDeUnaPáginaSoltadaSiguenSiendoLasMismas() {
        let source = FakeSource(), page = PageModel(route: .librarySongs, source: source)
        page.say = { _ in }
        func chosen() -> [String] { page.selection.tracks(in: page.state.content?.tracks ?? []).map(\.id) }
        page.apply(PageState(content: tracks(["a", "b", "c", "d"])))
        page.click(1)
        page.click(2, .extend)
        page.releaseContent()
        source.cached = PageState(content: tracks(["nueva", "a", "b", "c", "d"]))
        page.activate(paint: nil)
        #expect(chosen() == ["b", "c"])
        page.deactivate()

        // Sin nada en la caché llega después, y a trozos: las elegidas pueden no venir en el primero.
        page.releaseContent()
        source.cached = nil
        page.activate(paint: nil)
        page.apply(PageState(content: tracks(["nueva", "a", "b"]), isRefreshing: true))
        #expect(chosen() == ["b"])
        page.apply(PageState(content: tracks(["nueva", "a", "b", "c", "d"])))
        #expect(chosen() == ["b", "c"])
        page.deactivate()

        // Lo que se elija mientras llega manda.
        page.releaseContent()
        page.activate(paint: nil)
        page.apply(PageState(content: tracks(["a", "b"]), isRefreshing: true))
        page.click(0)
        page.apply(PageState(content: tracks(["a", "b", "c", "d"])))
        #expect(chosen() == ["a"])
        page.deactivate()
    }

    @Test func selectionFollowsTheTrack() {
        let page = PageModel(route: .librarySongs, source: FakeSource())
        page.apply(PageState(content: tracks(["a", "b", "c"])))
        page.click(1)
        page.apply(PageState(content: tracks(["nueva", "a", "b", "c"])))
        #expect(page.selectedTrack == 2)
        page.apply(PageState(content: tracks(["a", "c"])))
        #expect(page.selectedTrack == nil)
    }

    @Test func sameContentDoesNotChangeTheVersion() {
        let page = PageModel(route: .librarySongs, source: FakeSource())
        page.apply(PageState(content: tracks(["a"]), isRefreshing: true))
        let version = page.contentVersion
        page.apply(PageState(content: tracks(["a"]), isRefreshing: false))
        #expect(page.contentVersion == version)
        #expect(!page.state.isRefreshing)
    }
}

@MainActor
@Suite(.serialized)
struct RootModelTests {
    @Test func automationFollowsTheSamePathAsTheUser() {
        let source = FakeSource()
        source.cached = PageState(content: tracks(["a"]))
        let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false)
        root.start()
        #expect(source.subscriptions == 1)
        UIAutomation.open(.album(id: "1", library: false))
        #expect(root.navigation.current.route == .album(id: "1", library: false))
        #expect(source.subscriptions == 2)
        UIAutomation.goBack()
        #expect(root.navigation.current.route == .home)
        UIAutomation.goForward()
        #expect(root.navigation.current.route == .album(id: "1", library: false))
        UIAutomation.select(section: .radio)
        #expect(root.navigation.entries.map(\.route) == [.radio])
        root.stop()
    }

    @Test func goingBackReusesThePage() {
        let root = RootModel(source: FakeSource(), initialRoute: .home, isDebugPanelVisible: false)
        root.start()
        let home = root.page(for: root.navigation.current)
        root.open(.radio)
        root.goBack()
        #expect(root.page(for: root.navigation.current) === home)
        root.stop()
    }

    @Test func automationDoesNotKeepClosedWindowsAlive() {
        weak var closed: RootModel?
        do {
            let root = RootModel(source: FakeSource(), initialRoute: .home, isDebugPanelVisible: false)
            root.start()
            root.stop()
            closed = root
        }
        #expect(closed == nil)
        UIAutomation.goBack()
    }
}

struct PageStateMergeTests {
    @Test func errorsKeepTheVisibleContent() {
        let merged = PageState(content: tracks(["a"]), isRefreshing: true).merged(with: PageState(errorMessage: "sin red"))
        #expect(merged == PageState(content: tracks(["a"]), isRefreshing: false, errorMessage: "sin red"))
        #expect(PageErrorFix.musicPrivacy.address?.query() == "Privacy_Media" && PageErrorFix.prestoSettings.address == nil && PageErrorFix.musicApp.address?.scheme == "music")
    }

    /// El botón que lleva a donde se arregla no se pierde por seguir enseñando lo que había.
    @Test func theFixComesWithTheError() {
        let merged = PageState(content: tracks(["a"])).merged(with: PageState(errorMessage: "sin permiso", errorFix: .musicPrivacy))
        #expect(merged == PageState(content: tracks(["a"]), errorMessage: "sin permiso", errorFix: .musicPrivacy))
    }

    @Test func partialReloadsDoNotShrinkTheList() {
        let full = PageState(content: tracks(["a", "b", "c"]))
        #expect(full.merged(with: PageState(content: tracks(["a"]), isRefreshing: true, isPartial: true)) == PageState(content: full.content, isRefreshing: true))
    }

    /// Se quita una canción mientras se recarga con ⌘R: la lista está entera, y se ve en el acto.
    @Test func removingSomethingDuringAReloadIsShown() {
        let shorter = PageState(content: tracks(["a", "c"]), isRefreshing: true)
        #expect(PageState(content: tracks(["a", "b", "c"]), isRefreshing: true).merged(with: shorter) == shorter)
    }

    @Test func aFinishedReloadCanShrinkTheList() {
        let full = PageState(content: tracks(["a", "b", "c"]))
        let final = PageState(content: tracks(["a"]))
        #expect(full.merged(with: final) == final)
    }

    @Test func growingPartialReloadsAreShown() {
        let partial = PageState(content: tracks(["a", "b"]), isRefreshing: true, isPartial: true)
        #expect(PageState(content: tracks(["a"]), isRefreshing: true).merged(with: partial) == partial)
    }
}
