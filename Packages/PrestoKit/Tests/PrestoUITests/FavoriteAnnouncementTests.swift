import SwiftUI
import Testing
@testable import PrestoUI

extension AnnouncementTests {
    private func root(_ source: RecordingSource) -> RootModel { RootModel(source: source, initialRoute: .search, isDebugPanelVisible: false, defaults: .temporary()) }

    /// Pulsarlo no es que esté hecho: Apple puede no aceptarlo.
    @Test func marcarUnaFavoritaNoDiceNadaHastaQueSeConfirma() async throws {
        let source = RecordingSource(), root = root(source)
        let track = TrackRow(id: "1", title: "Una", artist: "Ana")
        let texts = await listening {
            root.perform(.favorite(true), on: .track(track, route: .search))
            let row = Mounted(Text(verbatim: "Una").modifier(TrackAccessibility(track: track, route: .search, isSelected: false)).environment(root), isAccessible: true)
            await row.settle()
            #expect(row.element("Una, Ana")?.perform(L10n.addToFavorites.text) == true)
            row.close()
        }
        #expect(source.orders.map(\.command) == [.setFavorite(true), .setFavorite(true)])
        #expect(texts.isEmpty)
    }

    /// Lo confirmado ya se ve en la estrella: solo se dice. Un fallo se dice y se enseña, cada vez.
    @Test func loConfirmadoSoloSeDiceYElFalloTambiénSeEnseña() async {
        let editing = LibraryEditingModel()
        let texts = await listening {
            editing.show(.favoriteChanged(true))
            #expect(editing.notice == nil)
            editing.show(.favoriteChanged(false))
            editing.show(LibraryNotice(message: "No se ha podido"))
            #expect(editing.notice?.message == "No se ha podido")
            editing.show(LibraryNotice(message: "No se ha podido"))
        }
        editing.dismissNotice()
        #expect(texts == [L10n.addedToFavorites.text, L10n.removedFromFavorites.text, "No se ha podido", "No se ha podido"])
    }

    /// Lo que no pase por `Announcer` no lo oye ninguna prueba.
    @Test func todoSeAnunciaPorElMismoSitio() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/PrestoUI")
        let files = (FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }
        let speaking = try files.filter { try String(contentsOf: $0, encoding: .utf8).contains("AccessibilityNotification.") }
        #expect(speaking.map(\.lastPathComponent) == ["Announcer.swift"])
    }

    private func listening(_ body: () async -> Void) async -> [String] {
        var heard: [String] = []
        let original = Announcer.post
        Announcer.post = { heard.append($0) }
        defer { Announcer.post = original }
        await body()
        return heard
    }
}
