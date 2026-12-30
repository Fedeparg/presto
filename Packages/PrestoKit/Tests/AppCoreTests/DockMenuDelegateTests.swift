import AppKit
import PrestoUI
import Testing
@testable import AppCore

@MainActor
@Suite("Menú del Dock de la app")
struct DockMenuDelegateTests {
    /// Se pide como lo pide el sistema: por el protocolo del delegado. Sin ese método, el icono se queda sin él.
    @Test func elDelegadoDaElMenúDeLoQueSuena() throws {
        let delegate = PrestoAppDelegate()
        delegate.dockPlayer = { PlayerBarModel(nowPlaying: NowPlaying(id: "entry", title: "Faro", artist: "Ana", isPlaying: true)) }
        let system: any NSApplicationDelegate = delegate
        let menu = try #require(system.applicationDockMenu?(NSApplication.shared))
        #expect(menu.items.contains { $0.title == "Faro" })
    }
}
