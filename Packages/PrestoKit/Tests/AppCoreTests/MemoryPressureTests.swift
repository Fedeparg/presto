@testable import AppCore
import LibraryTestSupport
import PrestoUI
import Store
import Testing

@MainActor
@Suite struct MemoryPressureTests {
    private final class Log {
        var actions: [String] = []
    }

    private func relief(_ log: Log) -> MemoryRelief {
        MemoryRelief(
            releaseAnimatedArtwork: { log.actions.append("animada") },
            purgeArtwork: { log.actions.append("carátulas") },
            releaseIdlePages: { log.actions.append("páginas") },
            releaseDatabaseCaches: { log.actions.append("base") }
        )
    }

    private func makeSource(_ music: FakeAppleMusic, store: LocalStore) -> LivePageSource {
        let access = makeAccess(music.server, store: store)
        return LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
    }

    @Test func aWarningReleasesWhatIsCheapToReadAgain() {
        let log = Log()
        relief(log).relieve(.warning)
        #expect(log.actions == ["animada", "carátulas", "páginas"])
    }

    @Test func aCriticalWarningAlsoReleasesTheDatabaseCaches() {
        let log = Log()
        relief(log).relieve(.critical)
        #expect(log.actions == ["animada", "carátulas", "páginas", "base"])
    }

    @Test func idlePagesAreReleasedAndComeBackFromDisk() async throws {
        let music = FakeAppleMusic()
        let store = LocalStore.inMemory()
        try store.state.set(testContext, for: .apiContext)
        let source = makeSource(music, store: store)
        for index in 0..<5 { _ = source.cachedState(for: .shelf(id: "s\(index)", title: "Fila \(index)")) }
        #expect(source.loadedRouteCount == 5)
        #expect(source.releaseIdlePages() == 5)
        #expect(source.loadedRouteCount == 0)
        // Se puede volver a pedir sin más.
        #expect(source.cachedState(for: .shelf(id: "s0", title: "Fila 0")) != nil)
        #expect(source.loadedRouteCount == 1)
    }

    @Test func thePageBeingWatchedIsKept() async throws {
        let music = FakeAppleMusic()
        let store = LocalStore.inMemory()
        try store.state.set(testContext, for: .apiContext)
        let source = makeSource(music, store: store)
        _ = source.cachedState(for: .shelf(id: "otra", title: "Otra"))
        // Alguien mira Inicio: su página tiene que seguir montada.
        let watching = Task { for await _ in source.states(for: .home) {} }
        try await Task.sleep(for: .milliseconds(100))
        #expect(source.loadedRouteCount == 2)
        #expect(source.releaseIdlePages() == 1)
        #expect(source.loadedRouteCount == 1)
        watching.cancel()
    }

    @Test func theSystemEventBecomesALevel() {
        #expect(MemoryRelief.Level(.warning) == .warning)
        #expect(MemoryRelief.Level(.critical) == .critical)
        #expect(MemoryRelief.Level([.warning, .critical]) == .critical)
    }

    @Test func theWatcherCanBeCreatedAndReleased() {
        let log = Log()
        var watcher: MemoryPressureWatcher? = MemoryPressureWatcher(relief: relief(log))
        #expect(watcher != nil)
        watcher = nil
        #expect(log.actions.isEmpty)
    }
}
