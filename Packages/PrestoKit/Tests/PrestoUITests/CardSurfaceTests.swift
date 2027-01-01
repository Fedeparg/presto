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
        private static let album = MediaCard(id: "1", title: "Azotea", subtitle: "Ana", route: .album(id: "1", library: false))

        private func mount(_ card: MediaCard = album, hands: CardHands) -> (mounted: Mounted, root: RootModel) {
            let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            let view = CardSurface(card: card, spoken: card.spoken, hands: hands) { Color.red } buttons: { CardCornerButtons(card: card, size: CGSize(width: 200, height: 200)) }
            return (Mounted(view.environment(root).allowsWindowActivationEvents(true), size: CGSize(width: 200, height: 200), isAccessible: true), root)
        }

        private func click(_ mounted: Mounted, _ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: CGPoint(x: 100, y: 100), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: mounted.window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }

        private func key(_ code: UInt16) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: code))
        }

        // MARK: Quién espera

        @Test("Con VoiceOver o Control por botón ninguna espera")
        func assisted() {
            let hands = CardHands { true }
            var done = 0
            #expect(hands.areNeeded)
            hands.add(CardHands.Ticket()) { done += 1 }
            #expect(done == 1 && hands.count == 0)
        }

        @Test("Un clic completa solo la que tiene el ratón encima")
        func clickFinishesOne() throws {
            let hands = CardHands { false }, tickets = (0..<3).map { _ in CardHands.Ticket() }, (mounted, _) = mount(hands: CardHands { true })
            defer { mounted.close() }
            var done: [Int] = []
            for (index, ticket) in tickets.enumerated() { hands.add(ticket) { done.append(index) } }
            hands.prepare(for: try click(mounted, .leftMouseDown))
            #expect(done.isEmpty, "el ratón no está en ninguna")
            hands.point(at: tickets[0], leaving: tickets[0])
            // Al pasar de una a otra, la nueva puede avisar antes que la que se deja.
            hands.point(at: tickets[1], leaving: tickets[1])
            hands.point(at: nil, leaving: tickets[0])
            hands.prepare(for: try click(mounted, .leftMouseDown))
            #expect(done == [1])
            hands.point(at: nil, leaving: tickets[1])
            hands.prepare(for: try click(mounted, .leftMouseDown))
            #expect(done == [1])
            tickets.forEach(hands.remove)
            #expect(hands.count == 0)
        }

        @Test("El tabulador las completa todas, y desde entonces nacen completas; las demás teclas, no")
        func tabFinishesAll() throws {
            UserDefaults.standard.register(defaults: ["AppleKeyboardUIMode": 3])
            try #require(NSApplication.shared.isFullKeyboardAccessEnabled)
            let hands = CardHands { false }, tickets = (0..<3).map { _ in CardHands.Ticket() }
            var done = 0
            for ticket in tickets { hands.add(ticket) { [hands] in done += 1; hands.remove(ticket) } }
            hands.prepare(for: try key(49))
            #expect(done == 0 && !hands.areNeeded)
            hands.prepare(for: try key(48))
            #expect(done == 3 && hands.areNeeded && hands.count == 0)
        }

        // MARK: La tarjeta

        @Test("Sin ratón encima ya se lee, se pulsa con VoiceOver y tiene su menú, y completarla no cambia lo que se ve ni lo que se lee")
        func atRest() async throws {
            let hands = CardHands { false }, (mounted, root) = mount(hands: hands)
            defer { mounted.close() }
            await mounted.settle()
            func read() -> [String] { mounted.elements.filter { $0.role == "AXButton" }.map { "\($0.label) \($0.value) \($0.hint) \($0.actions.map(\.name))" } }
            let before = read(), menu = mounted.menu(x: 100, y: 100)
            #expect(before.count == 1 && !menu.isEmpty && hands.count == 1)
            #expect(try mounted.pixels().allSatisfy { $0.red > 0.8 && $0.blue < 0.4 })
            mounted.point(at: CGPoint(x: 100, y: 100))
            hands.prepare(for: try click(mounted, .leftMouseDown))
            #expect(hands.count == 0)
            mounted.mouse(.mouseExited, x: 100, y: 100)
            await mounted.settle()
            #expect(read() == before)
            #expect(mounted.menu(x: 100, y: 100) == menu)
            #expect(root.navigation.current.route == .home)
        }

        @Test("VoiceOver la abre sin que esté completa")
        func pressedAtRest() async throws {
            let hands = CardHands { false }, (mounted, root) = mount(hands: hands)
            defer { mounted.close() }
            #expect(await mounted.until { mounted.elements.contains { $0.role == "AXButton" } })
            let button = try #require(mounted.elements.first { $0.role == "AXButton" })
            _ = button.object.perform(#selector(NSAccessibilityProtocol.accessibilityPerformPress))
            #expect(await mounted.until { root.navigation.current.route == .album(id: "1", library: false) })
        }

        @Test("Un clic antes de que esté completa la abre")
        func clickAtOnce() async throws {
            let hands = CardHands { false }, (mounted, root) = mount(hands: hands)
            defer { mounted.close() }
            mounted.orderUnseen()
            await mounted.settle()
            // La página sigue en marcha: el ratón encima no la completa.
            MotionSettings.shared.scrolled(at: .now + .seconds(3600))
            mounted.point(at: CGPoint(x: 100, y: 100))
            MotionSettings.shared.scrolled()
            #expect(hands.count == 1)
            let down = try click(mounted, .leftMouseDown)
            hands.prepare(for: down)
            #expect(hands.count == 0)
            mounted.window.sendEvent(down)
            mounted.window.sendEvent(try click(mounted, .leftMouseUp))
            #expect(await mounted.until { root.navigation.current.route == .album(id: "1", library: false) })
        }

        @Test("Al parar el ratón encima salen sus botones")
        func hovering() async {
            let hands = CardHands { false }, (mounted, _) = mount(hands: hands)
            defer { mounted.close() }
            await mounted.settle()
            mounted.point(at: CGPoint(x: 100, y: 100))
            func buttons() -> Int { mounted.window.contentView?.subviews.count { $0.frame.width == CardButtonMetrics.side } ?? 0 }
            #expect(await mounted.until { hands.count == 0 && buttons() == 2 })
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
