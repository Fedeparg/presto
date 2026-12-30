import AppKit
import SwiftUI
@testable import PrestoUI

/// Una vista de verdad en una ventana que no se enseña, con lo que VoiceOver leería de ella.
@MainActor
final class Mounted {
    private let window: NSWindow

    init(_ view: some View, size: CGSize = CGSize(width: 900, height: 600)) {
        _ = NSApplication.shared
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        // SwiftUI no monta el árbol de accesibilidad hasta que alguien lo pide.
        NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber, with: "AXEnhancedUserInterface")
        window.contentView = NSHostingView(rootView: view)
    }

    func settle(_ rounds: Int = 5) async {
        for _ in 0..<rounds {
            window.contentView?.layoutSubtreeIfNeeded()
            _ = elements
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func close() { window.contentView = nil }

    var elements: [Element] {
        var found: [Element] = []
        func visit(_ element: Element, _ depth: Int) {
            guard depth < 60 else { return }
            found.append(element)
            for child in element.children { visit(child, depth + 1) }
        }
        if let view = window.contentView { visit(Element(object: view), 0) }
        return found
    }

    func element(_ label: String) -> Element? { elements.first { $0.label == label } }

    @MainActor
    struct Element {
        let object: NSObject

        var role: String { string("accessibilityRole") }
        /// Los menús llevan el nombre en el título.
        var label: String {
            let label = string("accessibilityLabel")
            return label.isEmpty ? (read("accessibilityTitle") as? NSAttributedString)?.string ?? string("accessibilityTitle") : label
        }
        var isEnabled: Bool { (object.value(forKey: "accessibilityEnabled") as? NSNumber)?.boolValue ?? false }
        var actions: [NSAccessibilityCustomAction] { read("accessibilityCustomActions") as? [NSAccessibilityCustomAction] ?? [] }
        var children: [Element] { (read("accessibilityChildren") as? [NSObject] ?? []).map(Element.init) }

        func press() { object.perform(#selector(NSAccessibilityProtocol.accessibilityPerformPress)) }

        /// Hace lo que ofrece con ese nombre. Devuelve si lo ofrece.
        @discardableResult func perform(_ name: String) -> Bool {
            guard let action = actions.first(where: { $0.name == name }) else { return false }
            if let handler = action.handler { return handler() }
            if let target = action.target, let selector = action.selector { _ = target.perform(selector, with: action) }
            return true
        }

        private func read(_ name: String) -> Any? {
            let selector = NSSelectorFromString(name)
            return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
        }

        private func string(_ name: String) -> String { read(name).map { "\($0)" } ?? "" }
    }
}

/// Una fuente que apunta lo que se le pide y no contesta más que lo que se le ha dicho.
@MainActor
final class RecordingSource: PageSource {
    var canEditLibrary = true
    var favorites: FavoriteMarks? = FavoriteMarks()
    var menu: LibraryMenuState? = LibraryMenuState(membership: .canAdd, isFavorite: false)
    var known = MusicLinks()
    let libraryRevision: LibraryRevision? = LibraryRevision()
    private(set) var orders: [(command: LibraryCommand, target: LibraryTarget)] = []
    private(set) var asked: [MediaCard] = []
    private(set) var played: [MediaCard] = []

    func cachedState(for route: Route) -> PageState? { nil }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
    func play(_ card: MediaCard) { played.append(card) }
    func links(of target: LibraryTarget) -> MusicLinks { known }
    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? { menu }
    func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) { orders.append((command, target)) }
    func loadFavorite(of card: MediaCard, at index: Int, among cards: [MediaCard]) { asked.append(card) }
}
