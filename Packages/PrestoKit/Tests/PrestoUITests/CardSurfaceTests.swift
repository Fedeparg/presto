import AppKit
import PreferencesTestSupport
import SwiftUI
import Testing
@testable import PrestoUI

extension MountedTests {
    /// Las dos capas de una tarjeta: lo que se ve, desde el primer momento, y lo que se pulsa, que al desplazarse llega después.
    @MainActor
    @Suite("Capas de una tarjeta", .serialized)
    struct CardSurfaceTests {
        /// Una página que se mueve o no, a mano.
        @MainActor private final class Page {
            var isMoving = false
            private var resume: [CheckedContinuation<Void, Never>] = []
            private(set) var queue: CardQueue!

            init(isMoving: Bool = false) {
                self.isMoving = isMoving
                queue = CardQueue(isMoving: { [unowned self] in self.isMoving }, stop: { [unowned self] in
                    if self.isMoving { await withCheckedContinuation { self.resume.append($0) } }
                })
            }

            func stop() {
                isMoving = false
                resume.forEach { $0.resume() }
                resume = []
            }
        }

        private static let album = MediaCard(id: "1", title: "Azotea", subtitle: "Ana", route: .album(id: "1", library: false))

        private func mount(_ card: MediaCard = album, on page: Page) -> (mounted: Mounted, root: RootModel) {
            let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            let view = CardSurface(card: card, spoken: card.spoken, queue: page.queue) { Color.red } buttons: { CardCornerButtons(card: card, size: CGSize(width: 200, height: 200)) }
            return (Mounted(view.environment(root).allowsWindowActivationEvents(true), size: CGSize(width: 200, height: 200), isAccessible: true), root)
        }

        private func click(_ mounted: Mounted, _ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: CGPoint(x: 100, y: 100), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: mounted.window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }

        // MARK: La cola

        @Test("Con la página quieta nadie espera")
        func quiet() {
            let page = Page(), ticket = CardQueue.Ticket()
            var done = 0
            #expect(page.queue.isFree)
            page.queue.add(ticket) { done += 1 }
            #expect(done == 1 && page.queue.count == 0)
        }

        @Test("En marcha se espera, y al pararse van pasando de fila en fila; la que se ha ido no pasa")
        func moving() async {
            let page = Page(isMoving: true), tickets = (0..<15).map { _ in CardQueue.Ticket() }
            var done: [Int] = [], left: [Int] = []
            for (index, ticket) in tickets.enumerated() {
                page.queue.add(ticket) {
                    done.append(index)
                    left.append(page.queue.count)
                }
            }
            page.queue.remove(tickets[3])
            try? await Task.sleep(for: .milliseconds(50))
            #expect(done.isEmpty && page.queue.count == 14 && !page.queue.isFree)
            page.stop()
            #expect(await eventually { done.count == 14 })
            #expect(done == (0..<15).filter { $0 != 3 })
            #expect(Set(left) == [8, 2, 0], "de seis en seis")
            // Y después sigue sirviendo.
            page.isMoving = true
            page.queue.add(tickets[3]) { done.append(3) }
            #expect(page.queue.count == 1)
            page.stop()
            #expect(await eventually { done.last == 3 })
        }

        @Test("Al volver a moverse, las que quedan siguen esperando")
        func movingAgain() async {
            let page = Page(isMoving: true)
            var done = 0
            for _ in 0..<40 { page.queue.add(CardQueue.Ticket()) { done += 1 } }
            page.stop()
            #expect(await eventually { done > 0 })
            page.isMoving = true
            try? await Task.sleep(for: .milliseconds(60))
            let now = done
            try? await Task.sleep(for: .milliseconds(60))
            #expect(done == now && done < 40)
            page.stop()
            #expect(await eventually { done == 40 })
        }

        // MARK: La tarjeta

        @Test("La que entra al desplazarse se ve ya, y se puede pulsar al pararse la página")
        func entersWhileScrolling() async throws {
            let page = Page(isMoving: true), (mounted, _) = mount(on: page)
            defer { mounted.close() }
            await mounted.settle()
            #expect(try mounted.pixels().allSatisfy { $0.red > 0.8 && $0.blue < 0.4 })
            #expect(page.queue.count == 1 && !mounted.elements.contains { $0.role == "AXButton" })
            page.stop()
            #expect(await mounted.until { mounted.elements.contains { $0.role == "AXButton" && $0.label == "Azotea, Ana" } })
            #expect(page.queue.count == 0)
            #expect(try mounted.pixels().allSatisfy { $0.red > 0.8 && $0.blue < 0.4 }, "no cambia nada de lo que se ve")
        }

        @Test("Un clic derecho en plena marcha encuentra el menú")
        func rightClickWhileScrolling() async throws {
            let page = Page(isMoving: true), (mounted, _) = mount(on: page)
            defer { mounted.close() }
            await mounted.settle()
            #expect(mounted.menu(x: 100, y: 100).isEmpty)
            page.queue.finish(in: mounted.window)
            #expect(page.queue.count == 0 && page.isMoving)
            #expect(!mounted.menu(x: 100, y: 100).isEmpty, "en la misma vuelta, sin esperar a pintar")
        }

        @Test("Cualquier cosa que no sea desplazarse completa las que esperan, antes de llegar a su ventana", arguments: [NSEvent.EventType.leftMouseDown, .rightMouseDown, .mouseMoved])
        func everythingElseFinishes(_ type: NSEvent.EventType) async throws {
            let page = Page(isMoving: true), (mounted, _) = mount(on: page)
            defer { mounted.close() }
            await mounted.settle()
            #expect(page.queue.count == 1)
            NSApp.sendEvent(try click(mounted, type))
            #expect(page.queue.count == 0 && page.isMoving)
        }

        @Test("Un clic en plena marcha abre la tarjeta")
        func clickWhileScrolling() async throws {
            let page = Page(isMoving: true), (mounted, root) = mount(on: page)
            defer { mounted.close() }
            mounted.orderUnseen()
            await mounted.settle()
            // Como si el clic fuera lo que las completa: llega a la ventana en la misma vuelta.
            page.queue.finish(in: mounted.window)
            mounted.window.sendEvent(try click(mounted, .leftMouseDown))
            mounted.window.sendEvent(try click(mounted, .leftMouseUp))
            #expect(await mounted.until { root.navigation.current.route == .album(id: "1", library: false) })
        }

        @Test("Si al pararse el ratón está encima, salen sus botones sin moverlo")
        func theMouseWasAlreadyThere() async {
            let page = Page(isMoving: true), (mounted, _) = mount(on: page)
            defer { mounted.close() }
            await mounted.settle()
            mounted.point(at: CGPoint(x: 100, y: 100))
            page.stop()
            func buttons() -> Int { mounted.window.contentView?.subviews.count { $0.frame.width == CardButtonMetrics.side } ?? 0 }
            #expect(await mounted.until { page.queue.count == 0 })
            #expect(await mounted.until { buttons() == 2 })
        }

        // MARK: VoiceOver

        /// Lo que decía el botón cuando los textos iban dentro.
        @Test(arguments: [
            MediaCard(id: "1", title: "Azotea", subtitle: "Ana", route: .album(id: "1", library: false)),
            MediaCard(id: "1", title: "Azotea", route: .album(id: "1", library: false)),
            MediaCard(id: "1", title: "Azotea", subtitle: "Ana", isExplicit: true, route: .album(id: "1", library: false)),
            MediaCard(id: "1", title: "Azotea", subtitle: "Ana"),
        ])
        func seLeeComoUnBotónConSusTextos(_ card: MediaCard) async throws {
            let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            func read(_ view: some View) async -> [String] {
                let mounted = Mounted(view.environment(root), size: CGSize(width: 200, height: 260), isAccessible: true)
                defer { mounted.close() }
                await mounted.settle()
                return mounted.elements.filter { !$0.label.isEmpty || !$0.value.isEmpty || $0.role == "AXButton" }.map { "\($0.role) \($0.label) \($0.value) \($0.hint) \($0.actions.map(\.name))" }
            }
            let inside = await read(
                CardLink(card: card) {
                    VStack {
                        HStack { Text(verbatim: card.title); if card.isExplicit { ExplicitBadge() } }
                        if let subtitle = card.subtitle { Text(verbatim: subtitle) }
                    }
                    .contentShape(Rectangle())
                }
                .modifier(CardButtons(card: card, artworkSize: CGSize(width: 200, height: 200))).modifier(LibraryCardMenu(card: card)).modifier(CardHelp(card: card))
            )
            let apart = await read(MediaCardView(card: card, side: 200))
            #expect(inside.count == 1)
            #expect(apart == inside)
        }
    }
}
