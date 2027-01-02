import AppKit
import SwiftUI
@testable import PrestoUI

/// Una vista de verdad en una ventana que no se enseña, con lo que VoiceOver leería de ella.
@MainActor
final class Mounted {
    let window: NSWindow
    private var isAccessible: Bool

    /// Cuántas la necesitan ahora mismo: las pruebas van a la vez y el interruptor es de todo el proceso.
    private static var accessibleCount = 0 {
        didSet {
            guard (accessibleCount > 0) != (oldValue > 0) else { return }
            NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: (accessibleCount > 0) as NSNumber, with: "AXEnhancedUserInterface")
        }
    }

    /// Al coger el foco un campo de texto, el sistema abre su ventana de rellenar contraseñas, que lleva otro proceso.
    /// Sin una app en marcha que lo atienda, a veces cierra las pruebas. Solo se apaga en este proceso.
    private static let withoutAutofill: Void = UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicsEnabled": false])

    /// Con el puntero escondido, que es como lo deja el sistema al teclear en cualquier app hasta que se mueve el ratón,
    /// SwiftUI no atiende a ningún ratón, tampoco al de mentira: estas pruebas fallaban según lo que estuviera haciendo
    /// quien usa el Mac. Aquí se le dice siempre que se ve. Solo en este proceso; el puntero de verdad no se toca.
    private static let withVisiblePointer: Void = {
        guard let method = class_getClassMethod(NSCursor.self, NSSelectorFromString("_isHidden")) else { return }
        let isHidden: @convention(block) (AnyObject) -> Bool = { _ in false }
        method_setImplementation(method, imp_implementationWithBlock(isHidden))
    }()

    /// The tests are seen as the Mac is, which may change by itself in the evening. With `PRESTO_TEST_APPEARANCE=light` or `dark` they can be run in
    /// both without waiting for it. Only in this process.
    private static let withChosenAppearance: Void = {
        switch ProcessInfo.processInfo.environment["PRESTO_TEST_APPEARANCE"] {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
    }()

    /// - Parameter isAccessible: hace falta para mirar `elements`. SwiftUI no prepara lo que lee VoiceOver hasta que
    ///   se pide, y frena a las demás pruebas: solo se enciende donde se mira.
    init(_ view: some View, size: CGSize = CGSize(width: 900, height: 600), styleMask: NSWindow.StyleMask = .borderless, isAccessible: Bool = false, isKey: Bool = false) {
        _ = NSApplication.shared
        _ = Self.withoutAutofill
        _ = Self.withVisiblePointer
        _ = Self.withChosenAppearance
        // Que el tabulador llegue también a los botones, lo tenga puesto el Mac o no.
        if isKey { UserDefaults.standard.register(defaults: ["AppleKeyboardUIMode": 3]) }
        self.isAccessible = isAccessible
        if isAccessible { Self.accessibleCount += 1 }
        window = (isKey ? KeyWindow.self : NSWindow.self).init(contentRect: CGRect(origin: .zero, size: size), styleMask: styleMask, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
    }

    func settle(_ rounds: Int = 5) async {
        for _ in 0..<rounds {
            window.contentView?.layoutSubtreeIfNeeded()
            _ = elements
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Deja que se actualice hasta que se cumpla. Devuelve si se ha cumplido.
    func until(_ condition: () -> Bool) async -> Bool {
        await eventually {
            window.contentView?.layoutSubtreeIfNeeded()
            return condition()
        }
    }

    func close() {
        window.contentView = nil
        if isAccessible { Self.accessibleCount -= 1 }
        isAccessible = false
    }

    func views<View: NSView>(_ type: View.Type) -> [View] {
        func all(_ view: NSView) -> [View] { ((view as? View).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return window.contentView.map(all) ?? []
    }

    /// What is behind what is painted, as in a window. Where nothing is painted the picture is transparent black, and black text on it, which
    /// is what there is in light mode, could not be told apart: the tests passed at night and failed by day.
    var backdrop: NSColor {
        var color = NSColor.white
        window.effectiveAppearance.performAsCurrentDrawingAppearance { color = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) ?? .white }
        return color
    }

    /// Lo que se pinta, sin el cristal: uno de cada nueve puntos, que mirarlos todos tarda segundos.
    func pixels() throws -> [HexColor] {
        guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.featureUnsupported) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let background = backdrop
        return stride(from: 0, to: bitmap.pixelsHigh, by: 3).flatMap { y in
            stride(from: 0, to: bitmap.pixelsWide, by: 3).compactMap { x in
                bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB).map { HexColor($0, over: background) }
            }
        }
    }

    var elements: [Element] { window.contentView.map(elements) ?? [] }

    func elements(in view: NSView) -> [Element] {
        var found: [Element] = []
        func visit(_ element: Element, _ depth: Int) {
            guard depth < 60 else { return }
            found.append(element)
            for child in element.children { visit(child, depth + 1) }
        }
        visit(Element(object: view), 0)
        return found
    }

    /// El ratón de mentira entra o sale de lo que haya en un punto, contado desde arriba a la izquierda. El aviso se le
    /// da a cada vista que sigue al ratón, que es lo que haría el sistema con el de verdad.
    func mouse(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat) {
        guard let content = window.contentView else { return }
        let location = CGPoint(x: x, y: content.bounds.height - y)
        func tell(_ view: NSView) {
            for area in view.trackingAreas where area.owner === view && view.bounds.contains(view.convert(location, from: nil)) {
                guard let event = NSEvent.enterExitEvent(
                    with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil
                ) else { continue }
                if type == .mouseEntered { view.mouseEntered(with: event) } else { view.mouseExited(with: event) }
            }
            view.subviews.forEach(tell)
        }
        tell(content)
    }

    /// Una tecla para lo que tenga el foco.
    func key(_ characters: String, code: UInt16) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) { window.sendEvent(event) }
        }
    }

    /// Una ventana que dice tener el teclado, sin enseñarse.
    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var canBecomeKey: Bool { true }
    }

    /// Lo que ofrece el clic derecho en un punto, contado desde arriba a la izquierda, sin enseñarlo.
    /// Vacío si no hay menú.
    func menu(x: CGFloat, y: CGFloat) -> [String] {
        // Qué lleva icono y dónde hay separadores lo mira `MenuOrderTests`.
        menuItems(x: x, y: y).map(\.title)
    }

    func menuItems(x: CGFloat, y: CGFloat) -> [NSMenuItem] {
        guard let content = window.contentView, let event = NSEvent.mouseEvent(
            with: .rightMouseDown, location: CGPoint(x: x, y: content.bounds.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ) else { return [] }
        var view = content.hitTest(event.locationInWindow)
        while let current = view {
            if let menu = current.menu(for: event) {
                menu.update()
                return menu.items.filter { !$0.isSeparatorItem }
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

    /// Pone el ratón de mentira en un punto de la ventana, contado desde abajo a la izquierda. Devuelve a cuántas zonas
    /// se les ha dicho: el sistema no lo hace con una ventana que no se ve.
    @discardableResult func point(at location: CGPoint) -> Int { tell(window.contentView?.superview ?? window.contentView, location) { $0.visibleRect.contains($0.convert(location, from: nil)) } }

    /// Lo mismo, encima de todo lo que hay en la barra de herramientas.
    func pointAtToolbar() -> Int {
        (window.toolbar?.items ?? []).compactMap(\.view).reduce(0) { told, view in told + tell(view, view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)) { _ in true } }
    }

    private func tell(_ view: NSView?, _ location: CGPoint, where isUnder: (NSView) -> Bool) -> Int {
        guard let view else { return 0 }
        var told = 0
        for area in view.trackingAreas where area.owner === view && isUnder(view) {
            guard let enter = NSEvent.enterExitEvent(
                with: .mouseEntered, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil
            ), let move = NSEvent.mouseEvent(
                with: .mouseMoved, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 0, pressure: 0
            ) else { continue }
            view.mouseEntered(with: enter)
            view.mouseMoved(with: move)
            told += 1
        }
        return view.subviews.reduce(told) { $0 + tell($1, location, where: isUnder) }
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
        /// Lo que se dice del valor, si no es el propio valor.
        var value: String { (read("accessibilityValueDescription") as? String).flatMap { $0.isEmpty ? nil : $0 } ?? string("accessibilityValue") }
        /// La pista de VoiceOver.
        var hint: String { string("accessibilityHelp") }
        /// En la pantalla.
        var frame: CGRect { (object.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue ?? .zero }
        var isEnabled: Bool { (object.value(forKey: "accessibilityEnabled") as? NSNumber)?.boolValue ?? false }
        /// Tiene el foco del teclado. No todos los objetos lo saben decir.
        var isFocused: Bool { object.responds(to: NSSelectorFromString("isAccessibilityFocused")) && (object.value(forKey: "accessibilityFocused") as? NSNumber)?.boolValue == true }
        var actions: [NSAccessibilityCustomAction] { read("accessibilityCustomActions") as? [NSAccessibilityCustomAction] ?? [] }
        var children: [Element] { (read("accessibilityChildren") as? [NSObject] ?? []).map(Element.init) }

        /// VoiceOver ofrece abrir su menú contextual.
        var opensMenu: Bool { (object as AnyObject).isAccessibilitySelectorAllowed?(#selector(NSAccessibilityProtocol.accessibilityPerformShowMenu)) == true }

        func increment() { object.perform(#selector(NSAccessibilityProtocol.accessibilityPerformIncrement)) }
        func decrement() { object.perform(#selector(NSAccessibilityProtocol.accessibilityPerformDecrement)) }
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

extension NSWindow {
    /// La enseña de verdad, que es cuando el sistema la coloca y reparte el foco, sin que se vea ni estorbe al ratón: transparente
    /// y detrás de las demás.
    func orderInvisibly() {
        alphaValue = 0
        ignoresMouseEvents = true
        orderBack(nil)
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
    private(set) var stations: [MusicLinks.StationSeed] = []
    func createStation(from seed: MusicLinks.StationSeed, of target: LibraryTarget) { stations.append(seed) }

    /// La misma para cualquier ruta.
    var page: PageContent?
    var recents: RecentSearches?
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
    /// Las canciones que se han dejado listas al pasar el ratón.
    private(set) var prepared: [String] = []
    func prepare(_ track: TrackRow, in route: Route) { prepared.append(track.id) }
    func play(_ card: MediaCard) { played.append(card) }
    private(set) var shuffled: [MediaCard] = []
    func shuffle(_ card: MediaCard) { shuffled.append(card) }
    private(set) var linked: [LibraryTarget] = []
    func links(of target: LibraryTarget) -> MusicLinks {
        linked.append(target)
        return known
    }
    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? { menu }
    func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) { orders.append((command, target)) }
    private(set) var organized: [SidebarCommand] = []
    func organizeSidebar(_ command: SidebarCommand) { organized.append(command) }
    /// Quienes siguen los avisos. Para mandarles uno a todos, `tell`.
    private(set) var listeners: [AsyncStream<LibraryNotice>.Continuation] = []
    func libraryNotices() -> AsyncStream<LibraryNotice> {
        let (stream, continuation) = AsyncStream<LibraryNotice>.makeStream()
        listeners.append(continuation)
        return stream
    }
    func tell(_ notice: LibraryNotice) { listeners.forEach { $0.yield(notice) } }

    var foundInLibrary = LibrarySearchContent()
    var suggested: [SearchSuggestion] = []
    func searchLibrary(_ text: String, limitPerKind: Int) -> LibrarySearchContent { foundInLibrary }
    func suggestions(for text: String) async throws -> [SearchSuggestion] { suggested }
    /// Con ella, Intro en Buscar abre los resultados del catálogo.
    var resultsRoute: Route?
    func results(for text: String) -> Route? { resultsRoute }
    func loadFavorite(of card: MediaCard, at index: Int, among cards: [MediaCard]) { asked.append(card) }
}

extension HexColor {
    /// A point of a picture, as it is seen. Both colors, in sRGB.
    init(_ color: NSColor, over background: NSColor) {
        let alpha = color.alphaComponent
        func seen(_ part: KeyPath<NSColor, CGFloat>) -> CGFloat { color[keyPath: part] * alpha + background[keyPath: part] * (1 - alpha) }
        self.init(red: seen(\.redComponent), green: seen(\.greenComponent), blue: seen(\.blueComponent))
    }
}
