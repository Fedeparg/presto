import SwiftUI
import Testing
@testable import PrestoUI

extension MountedTests.AnnouncementTests {
    private func root(_ source: RecordingSource) -> RootModel { RootModel(source: source, initialRoute: .search, isDebugPanelVisible: false, defaults: .temporary()) }

    /// Pulsarlo no es que esté hecho: Apple puede no aceptarlo.
    @Test func marcarUnaFavoritaNoDiceNadaHastaQueSeConfirma() async throws {
        let source = RecordingSource(), root = root(source)
        let track = TrackRow(id: "1", title: "Una", artist: "Ana")
        let texts = await listening {
            root.perform(.favorite(true), on: .track(track, route: .search))
            let row = Mounted(Text(verbatim: "Una").modifier(TrackAccessibility(track: track, route: .search)).environment(root), isAccessible: true)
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

    /// Lo que tarda se dice una vez y se queda a la vista hasta que acaba. Si entretanto sale otro aviso, ese no se quita.
    @Test func loQueTardaSeVeHastaQueAcaba() async {
        let editing = LibraryEditingModel(), work = LibraryNotice.working("Añadiendo…")
        let texts = await listening {
            editing.show(work)
            #expect(editing.notice == work)
            editing.show(work.ended)
            #expect(editing.notice == nil)
            editing.show(work)
            editing.show(LibraryNotice(message: "No se ha podido"))
            editing.show(work.ended)
            #expect(editing.notice?.message == "No se ha podido")
        }
        editing.dismissNotice()
        #expect(texts == ["Añadiendo…", "Añadiendo…", "No se ha podido"])
    }

    /// Con la ventana cerrada no llega el aviso de que ha acabado: al abrirla no puede seguir ahí el de antes.
    @Test func loQueTardaNoSeQuedaAlCerrarLaVentana() async {
        let editing = LibraryEditingModel()
        let (notices, send) = AsyncStream.makeStream(of: LibraryNotice.self)
        _ = await listening {
            let following = Task { await editing.follow(notices) }
            send.yield(.working("Añadiendo…"))
            #expect(await eventually { editing.notice != nil })
            following.cancel()
            #expect(await eventually { !editing.isFollowing })
        }
        #expect(editing.notice == nil)
    }

    /// La cola se cambia con el cursor quieto: sin decirlo, no se sabe si ha servido de algo.
    @Test func loQueSeHaceConLaColaSeDice() async throws {
        let entries = (1...3).map { QueueEntry(id: "\($0)", title: "Canción \($0)", artist: "Ana") }
        let player = PlayerBarModel()
        player.actions = PlayerBarActions(playEntry: { _ in }, removeEntry: { _ in }, moveEntry: { _, _ in }, clearUpcoming: {})
        player.queue = QueueDisplay(upcoming: entries)
        // Las filas, sueltas: dentro de la lista del sistema no existen hasta que alguien las lee.
        func row(_ index: Int) -> Mounted { Mounted(QueueRow(entry: entries[index], isPast: false, player: player), size: CGSize(width: 300, height: 60), isAccessible: true) }
        let panel = Mounted(QueuePanel(player: player, isVisible: true), size: CGSize(width: 300, height: 500), isAccessible: true)
        let first = row(0), third = row(2)
        defer { for mounted in [panel, first, third] { mounted.close() } }
        for mounted in [panel, first, third] { await mounted.settle(20) }
        let texts = await listening {
            #expect(first.elements.first { $0.label.contains("Canción 1") }?.perform(L10n.moveDown.text) == true)
            await panel.settle(20)
            #expect(third.elements.first { $0.label.contains("Canción 3") }?.perform(L10n.removeFromQueue.text) == true)
            await panel.settle(20)
            panel.element(L10n.clearQueue.text)?.press()
            await panel.settle(20)
        }
        #expect(texts == [L10n.queuePosition.text("2", "3"), L10n.removedFromQueue.text, L10n.queueCleared.text])
        #expect(player.queue.upcoming.isEmpty)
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
