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

    /// Lo que ofrece el clic derecho en un punto, contado desde arriba a la izquierda, sin enseñarlo.
    /// Vacío si no hay menú.
    func menu(x: CGFloat, y: CGFloat) -> [String] {
        guard let content = window.contentView, let event = NSEvent.mouseEvent(
            with: .rightMouseDown, location: CGPoint(x: x, y: content.bounds.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ) else { return [] }
        var view = content.hitTest(event.locationInWindow)
        while let current = view {
            if let menu = current.menu(for: event) {
                menu.update()
                // Lo que no lleva símbolo se nota: todas las órdenes tienen el suyo.
                return menu.items.filter { !$0.isSeparatorItem }.map { ($0.image == nil ? "(sin símbolo) " : "") + $0.title }
            }
            view = current.superview
        }
        return []
    }

    /// Los menús distintos que salen al recorrer la vista de arriba abajo por esa columna.
    func menus(x: CGFloat) -> [[String]] {
        stride(from: 4, to: window.frame.height, by: 6).reduce(into: []) { found, y in
            let menu = menu(x: x, y: y)
            if !menu.isEmpty, found.last != menu { found.append(menu) }
        }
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

        /// VoiceOver ofrece abrir su menú contextual.
        var opensMenu: Bool { (object as AnyObject).isAccessibilitySelectorAllowed?(#selector(NSAccessibilityProtocol.accessibilityPerformShowMenu)) == true }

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
final class RecordingSource: PageSource, SearchSource {
    var canEditLibrary: Bool {
        get { editing.isOn }
        set { editing.isOn = newValue }
    }
    /// Como el de Ajustes, sin guardar nada.
    let editing = SwitchSetting(key: SwitchSetting.libraryEditingKey, defaults: .temporary())
    var favorites: FavoriteMarks? = FavoriteMarks()
    var menu: LibraryMenuState? = LibraryMenuState(membership: .canAdd, isFavorite: false)
    var known = MusicLinks()
    let libraryRevision: LibraryRevision? = LibraryRevision()
    private(set) var orders: [(command: LibraryCommand, target: LibraryTarget)] = []
    private(set) var asked: [MediaCard] = []
    private(set) var played: [MediaCard] = []

    /// La misma para cualquier ruta.
    var page: PageContent?
    func cachedState(for route: Route) -> PageState? { page.map { PageState(content: $0) } }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    /// Una por cada fila que aparece.
    private(set) var askedTracks: [String] = []
    func loadFavorite(of track: TrackRow, at index: Int, in route: Route) { askedTracks.append(track.id) }
    var sidebar = SidebarContents()
    func cachedSidebar() -> SidebarContents { sidebar }
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
    func play(_ card: MediaCard) { played.append(card) }
    private(set) var linked: [LibraryTarget] = []
    func links(of target: LibraryTarget) -> MusicLinks {
        linked.append(target)
        return known
    }
    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? { menu }
    func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) { orders.append((command, target)) }

    var foundInLibrary = LibrarySearchContent()
    var suggested: [SearchSuggestion] = []
    func searchLibrary(_ text: String, limitPerKind: Int) -> LibrarySearchContent { foundInLibrary }
    func suggestions(for text: String) async throws -> [SearchSuggestion] { suggested }
    func results(for text: String) -> Route? { nil }
    func loadFavorite(of card: MediaCard, at index: Int, among cards: [MediaCard]) { asked.append(card) }
}
