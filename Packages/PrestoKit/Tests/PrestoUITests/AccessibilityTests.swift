import AppKit
import PreferencesTestSupport
import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
struct ReduceMotionTests {
    @Test func scrollingJumpsInsteadOfMoving() {
        #expect(Motion.scroll(reduceMotion: true) == nil)
        #expect(Motion.scroll(reduceMotion: false) != nil)
    }

    @Test func noticesOnlyFade() {
        #expect(Motion.noticeEdge(reduceMotion: true) == nil)
        #expect(Motion.noticeEdge(reduceMotion: false) == .top && Motion.noticeEdge(.bottom, reduceMotion: false) == .bottom)
    }

    /// No hay forma de preguntarle a una vista ya montada qué transición lleva, así que se mira el código: el
    /// efecto del sistema no puede ponerse sin mirar antes «Reducir movimiento».
    @Test func symbolsAreNeverReplacedUnconditionally() throws {
        #expect(try files(with: ".contentTransition(.symbolEffect").isEmpty)
    }

    /// Lo mismo con las filas de la cola, que se desplazan al quitar, mover o vaciar.
    @Test func thePlayerNeverMovesThingsUnconditionally() throws {
        #expect(try files(with: "withAnimation(PlayerMotion.moving(").contains("QueuePanel.swift"))
        for animation in ["panel", "song", "control"] { #expect(try files(with: "withAnimation(PlayerMotion.\(animation))").isEmpty) }
        #expect(PlayerMotion.moving(.smooth, reduceMotion: true) == nil && PlayerMotion.moving(.smooth, reduceMotion: false) != nil)
    }

    private func files(with text: String) throws -> [String] {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/PrestoUI").standardizedFileURL
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(files.count > 50)
        return try files.filter { try String(contentsOf: $0, encoding: .utf8).contains(text) }.map(\.lastPathComponent)
    }

    @Test func whatChangesPlaceJumps() {
        #expect(Motion.shift(reduceMotion: true) == nil && Motion.shift(reduceMotion: false) != nil)
    }
}

@MainActor
struct MenuCommandTests {
    @Test func seekingGoesWhereTheArrowPoints() {
        #expect(SeekCommand.forward.seconds == 10 && SeekCommand.forward.key == .rightArrow && SeekCommand.forward.title == .seekForward)
        #expect(SeekCommand.backward.seconds == -10 && SeekCommand.backward.key == .leftArrow && SeekCommand.backward.title == .seekBackward)
    }

    /// Lo que hace la orden, no solo los segundos que dice.
    @Test func seekingMovesThePlayer() {
        let player = PlayerBarModel()
        var target: Double?
        player.actions.seek = { target = $0 }
        player.nowPlaying = NowPlaying(id: "1", title: "A", artist: "B", isPlaying: false, position: 50, duration: 100)
        SeekCommand.forward.perform(on: player)
        #expect(target == 0.6)
        player.nowPlaying = NowPlaying(id: "2", title: "A", artist: "B", isPlaying: false, position: 50, duration: 100)
        SeekCommand.backward.perform(on: player)
        #expect(target == 0.4)
    }

    @Test func volumeExtremes() {
        #expect(VolumeExtreme.maximum.volume == 1 && VolumeExtreme.maximum.key == .upArrow)
        #expect(VolumeExtreme.minimum.volume == 0 && VolumeExtreme.minimum.key == .downArrow)
        // Mientras se escribe, ⇧⌘↑ selecciona texto.
        #expect(PlayerKeyGuard.isPlayerShortcut(keyCode: 126, modifiers: [.command, .shift]))
    }

    @Test func sectionsHaveTheShortcutsOfMusic() {
        #expect(SectionCommand.appleMusic.map(\.route) == [.home, .browse, .radio])
        #expect(SectionCommand.library.map(\.route) == [.recentlyAdded, .libraryArtists, .libraryAlbums, .librarySongs, .libraryMusicVideos])
        #expect(SectionCommand.appleMusic.map(\.number) == [1, 2, 3])
        // Videoclips es el 7: en Música, el 5 y el 6 son Géneros y Compositores.
        #expect(SectionCommand.library.map(\.number) == [1, 2, 3, 4, 7])
    }
}

extension MountedTests {
    /// Lo que oiría alguien con VoiceOver, con la vista de verdad montada fuera de la pantalla. De una en una con las
    /// demás que montan vistas: lo que se anuncia en cualquiera se oye en todas.
    @MainActor struct AnnouncementTests {
        private final class Source: PageSource, SearchSource {
            func cachedState(for route: Route) -> PageState? { PageState(content: .shelves(title: "Buscar", [])) }
            func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
            func prefetch(_ route: Route) {}
            func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
            func play(_ track: TrackRow, in route: Route) {}
            func searchLibrary(_ text: String, limitPerKind: Int) -> LibrarySearchContent {
                guard text == "la" else { return LibrarySearchContent() }
                return LibrarySearchContent(songs: [TrackRow(id: "1", title: "Lagartija", artist: "Nadie")])
            }
            func suggestions(for text: String) async throws -> [SearchSuggestion] { [] }
            func results(for text: String) -> Route? { nil }
        }

        @Test func searchSaysWhatIsSelectedAndWhenThereIsNothing() async {
            let source = Source()
            let root = RootModel(source: source, initialRoute: .search, search: source, isDebugPanelVisible: false, defaults: .temporary())
            root.search.setScope(.library)
            root.search.scopeAnnounced()
            let page = SearchPage(landing: root.page(for: root.navigation.current), search: root.search).environment(root)
            let texts = await listen(to: page, [
                { root.search.setText("la") },
                { root.search.move(1) },
                { root.search.setText("zzz") },
                { root.search.setText("la") },
                { root.search.setScope(.appleMusic) },
                { root.search.setScope(.library) },
            ])
            let library = SearchScope.library.title.text, catalog = SearchScope.appleMusic.title.text
            // Cuántas hay se dice al dejar de escribir, y aquí depende de lo que tarde cada paso: eso lo mira `SearchPanelTests`.
            #expect(texts.filter { $0 != L10n.searchCount.text("1") } == [
                "Lagartija, \(L10n.infoSong.text) · Nadie", L10n.searchNoResults.text("zzz"),
                "\(catalog). \(L10n.searchNoResults.text("la"))", "\(library). \(L10n.searchCount.text("1"))",
            ])
        }

        @Test func changingItIsAnnounced() async throws {
            let name = ScratchPreferences.name()
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let texts = await listen(to: Text(verbatim: "a").modifier(TextSizing(store: defaults)), [{ defaults.set(150, forKey: TextSize.key) }])
            #expect(texts == [TextSizing.announcement(150)])
            #expect(texts.first?.contains("150") == true)
        }

        /// La principal, el minirreproductor y el vídeo aplican el tamaño cada una por su lado.
        @Test func changingItIsAnnouncedOnceWithSeveralWindows() async throws {
            let name = ScratchPreferences.name()
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let news = TextSizeNews()
            func window() -> some View { Text(verbatim: "a").modifier(TextSizing(store: defaults, news: news)) }
            let others = [NSHostingView(rootView: window()), NSHostingView(rootView: window())]
            func set(_ percent: Int) -> () -> Void {
                { defaults.set(percent, forKey: TextSize.key) }
            }
            let texts = await listen(to: window(), alongside: others, [set(150), set(200), set(150)])
            #expect(texts == [150, 200, 150].map(TextSizing.announcement))
            // Se cambia sin ninguna ventana abierta y se vuelve a abrir una: eso no se dice, y lo siguiente sí.
            set(100)()
            #expect(await listen(to: window(), [set(150)]) == [TextSizing.announcement(150)])
        }
    }
}

private final class Heard { var texts: [String] = [] }

/// Monta la vista en una ventana que no se enseña y deja que se actualice tras cada paso.
@MainActor
private func listen(to view: some View, alongside others: [NSView] = [], _ steps: [() -> Void]) async -> [String] {
    let heard = Heard(), original = Announcer.post, originalPage = Announcer.postPage
    Announcer.post = { heard.texts.append($0) }
    // Las páginas de las demás pruebas, que van a la vez.
    Announcer.postPage = { _ in }
    defer { (Announcer.post, Announcer.postPage) = (original, originalPage) }
    _ = NSApplication.shared
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 600), styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: view)
    let otherWindows = others.map { other in
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = other
        return window
    }
    for step in [{}] + steps {
        step()
        for _ in 0..<5 {
            for window in [window] + otherWindows { window.contentView?.layoutSubtreeIfNeeded() }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
    for window in [window] + otherWindows { window.contentView = nil }
    return heard.texts
}
