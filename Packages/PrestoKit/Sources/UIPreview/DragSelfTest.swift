import AppKit
import PrestoUI

/// Parte de la prueba automática dedicada a arrastrar. `PRESTO_SELFTEST_ONLY=drag`.
///
/// Los eventos del ratón van solo a esta ventana, y el arrastre se coge justo cuando AppKit iba a dárselo al sistema:
/// no sale nada en la pantalla ni se toca el cursor de quien use el Mac. Lo que se habría arrastrado se le lleva
/// después a la fila de destino, por los mismos métodos con los que avisa el sistema.
@MainActor
enum DragSelfTest {
    private static func check(_ name: String, _ passed: Bool) { SelfTest.check(name, passed) }

    static func run(source: PreviewSource) async {
        print("\nArrastrar:")
        guard DragCatcher.install() else { return check("se pueden coger los arrastres sin que lleguen al sistema", false) }
        source.changeSidebar(playlists: PreviewData.playlists, pins: PreviewData.sidebarPins)
        UserDefaults.standard.set(true, forKey: "sidebar.pins.expanded")
        await SelfTest.pause(800)
        await tracks(source: source)
        await cards(source: source)
        await sidebar(source: source)
        await order(source: source)
        await menus(source: source)
        UserDefaults.standard.set(false, forKey: "sidebar.pins.expanded")
        source.changeSidebar(playlists: PreviewData.playlists, pins: PreviewData.sidebarPins)
        await SelfTest.pause(800)
    }

    // MARK: Dónde está cada cosa, contado desde arriba

    /// Con los fijados desplegados y las carpetas plegadas.
    private static func sidebarRow(_ row: Int) -> CGPoint {
        guard let table = SelfTest.sidebarTable, row < table.numberOfRows else { return .zero }
        let frame = table.convert(table.rect(ofRow: row), to: nil)
        return CGPoint(x: 120, y: SelfTest.window.contentView!.bounds.height - frame.midY)
    }

    private static func pinRow(_ index: Int) -> CGPoint { sidebarRow(SidebarSelfTest.Row.pins + 1 + index) }
    private static func playlistRow(_ id: String, _ source: PreviewSource) -> CGPoint {
        sidebarRow(SidebarSelfTest.Row.allPlaylists + source.sidebar.pins.count + 1 + (source.sidebar.playlists.firstIndex { $0.id == id } ?? 0))
    }

    /// Pulsa, mueve y, si empieza un arrastre, lo suelta en otro sitio. Devuelve lo que se ofrecía a hacer ahí.
    /// `nil`: no ha empezado ninguno.
    private static func drag(from start: CGPoint, to end: CGPoint, shot: String? = nil) async -> NSDragOperation? {
        DragCatcher.last = nil
        // Lo que se pulsa de una tarjeta se monta con el ratón encima, y de verdad siempre pasa antes de pulsar.
        SelfTest.point(x: start.x, y: start.y)
        await SelfTest.pause(300)
        SelfTest.mouse(.leftMouseDown, start.x, start.y)
        for step in [2.0, 5, 9, 14, 20, 28] {
            SelfTest.mouse(.leftMouseDragged, start.x + step, start.y + step / 4)
            await SelfTest.pause(20)
        }
        SelfTest.mouse(.leftMouseUp, start.x + 28, start.y + 7)
        await SelfTest.pause(200)
        guard let drag = DragCatcher.last else { return nil }
        await outside { drag.begin() }
        let operation = drag.move(to: end)
        await SelfTest.pause(shot == nil ? 150 : 600)
        if let shot { SelfTest.shot(shot) }
        await outside { drag.drop() }
        await SelfTest.pause(200)
        await outside { drag.end() }
        await SelfTest.pause(500)
        return operation
    }

    /// Desde el bucle de eventos y no desde una tarea, como llama el sistema: AppKit da vueltas al bucle mientras
    /// recoge lo soltado, y dentro de una tarea eso cierra la app.
    private static func outside(_ action: @escaping @MainActor () -> Void) async {
        await withCheckedContinuation { done in
            RunLoop.main.perform {
                MainActor.assumeIsolated(action)
                done.resume()
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
    }

    // MARK: Cada cosa

    private static func tracks(source: PreviewSource) async {
        SelfTest.openSection(row: SidebarSelfTest.Row.songs + PreviewData.pins.count)
        await SelfTest.pause(1500)
        func row(_ index: Int) -> CGPoint { CGPoint(x: 420, y: 200 + CGFloat(index) * 46) }
        let target = playlistRow("23", source)
        var before = source.library.commands.count
        let one = await drag(from: row(1), to: target, shot: "arrastrar-cancion")
        check("y a otra app no se le ofrece nada", DragCatcher.last?.isOfferedOutside == false)
        check("una canción se arrastra a una playlist propia (\(source.library.commands.dropFirst(before)))", one == .copy && source.library.commands.dropFirst(before) == [.addToPlaylist(id: "23")])
        for (index, modifiers) in [(1, NSEvent.ModifierFlags()), (3, .command), (4, .command)] {
            SelfTest.click(x: row(index).x, y: row(index).y, modifiers: modifiers)
            await SelfTest.pause(120)
        }
        let selected = UIAutomation.selectedRows
        before = source.library.commands.count
        let several = await drag(from: row(1), to: target)
        // La misma fila de antes, que ya no va sola.
        check("y con ella, todas las elegidas (\(selected.count), \(source.library.commands.count - before) órdenes)", selected.count == 3 && several == .copy && source.library.commands.count == before + 3)
        check("arrastrar no cambia lo elegido", UIAutomation.selectedRows == selected)
        before = source.library.commands.count
        let refused = await drag(from: row(1), to: playlistRow("24", source))
        check("en la de otro no se puede soltar", refused == [] && source.library.commands.count == before)
    }

    private static func cards(source: PreviewSource) async {
        SelfTest.openSection(row: SidebarSelfTest.Row.albums + PreviewData.pins.count)
        await SelfTest.pause(1500)
        let before = source.library.commands.count, route = UIAutomation.currentRoute
        let album = CGPoint(x: 360, y: 260)
        let added = await drag(from: album, to: playlistRow("23", source))
        check("un álbum se arrastra desde su tarjeta, sin abrirlo (\(source.library.commands.dropFirst(before)))", added == .copy && source.library.commands.dropFirst(before) == [.addToPlaylist(id: "23")] && UIAutomation.currentRoute == route)
        let pinned = await drag(from: album, to: sidebarRow(SidebarSelfTest.Row.pins), shot: "arrastrar-a-fijados")
        check("y otra vez, a «Fijados» (\(pinned.map { "\($0.rawValue)" } ?? "sin arrastre"), \(source.sidebar.pins.map(\.title)))", pinned == .copy && source.sidebar.pins.count == PreviewData.pins.count + 1)
    }

    private static func sidebar(source: PreviewSource) async {
        let first = source.sidebar.pins[0].id, last = source.sidebar.pins.count - 1
        let moved = await drag(from: pinRow(0), to: pinRow(2), shot: "arrastrar-fijado")
        check("un fijado ocupa el puesto de otro (\(source.sidebar.pins.map(\.title)))", moved == .move && source.sidebar.pins[2].id == first)
        let out = await drag(from: pinRow(last), to: CGPoint(x: 700, y: 400))
        check("fuera de la barra deja de estar fijado", out == .delete && source.sidebar.pins.count == last)
        let filed = await drag(from: playlistRow("23", source), to: playlistRow("f1", source), shot: "arrastrar-a-carpeta")
        check("una playlist entra en una carpeta", filed == .move && source.sidebar.playlists.first { $0.id == "f1" }?.children.last?.id == "23")
        source.changeSidebar(playlists: PreviewData.playlists, pins: PreviewData.sidebarPins)
        await SelfTest.pause(800)
    }

    /// Lo que hace el ratón, con el menú.
    private static func menus(source: PreviewSource) async {
        func menu(_ point: CGPoint) -> NSMenu? { PagesSelfTest.contextMenu(at: point) }
        func titles(_ point: CGPoint) -> [String] { menu(point).map(PagesSelfTest.outline) ?? [] }
        let pinned = titles(pinRow(1)), full = titles(playlistRow("f1", source)), own = titles(playlistRow("23", source))
        print("    fijado: \(pinned.joined(separator: " | "))\n    carpeta con algo: \(full.joined(separator: " | "))\n    playlist propia: \(own.joined(separator: " | "))")
        let remove = ["Delete Folder", "Eliminar carpeta"]
        check("una carpeta con algo dentro no se puede borrar, y dice por qué", full.contains { line in remove.contains { line.contains($0) } && line.hasSuffix(" (no)") } && menu(playlistRow("f1", source))?.items.contains { !$0.isEnabled && $0.subtitle?.isEmpty == false } == true)
        check("un fijado se quita y se mueve desde su menú", pinned.contains { $0.contains("Unpin") || $0.contains("Desfijar") } && pinned.contains { $0.contains("Up") || $0.contains("Subir") || $0.contains("arriba") })
        check("una playlist propia se traslada a una carpeta desde el suyo", own.contains { $0.contains("Move to Folder") || $0.contains("Trasladar a carpeta") })
    }

    private static func order(source: PreviewSource) async {
        let route = Route.playlist(id: "23", library: true)
        UIAutomation.open(route)
        await SelfTest.pause(1500)
        func titles() -> [String] {
            guard case .detail(_, let tracks, _)? = source.cachedState(for: route)?.content else { return [] }
            return tracks.prefix(5).map(\.id)
        }
        func row(_ index: Int) -> CGPoint { CGPoint(x: 420, y: 395 + CGFloat(index) * 46) }
        let before = titles()
        guard before.count == 5 else { return check("la playlist tiene canciones", false) }
        let moved = await drag(from: row(0), to: CGPoint(x: 420, y: row(2).y + 14), shot: "arrastrar-orden")
        check("una canción cambia de sitio en su playlist (\(titles()))", moved == .move && titles() == [before[1], before[2], before[0], before[3], before[4]])
        UIAutomation.goBack()
        await SelfTest.pause(600)
    }
}

/// Coge los arrastres que la app empezaría y no los deja llegar al sistema.
@MainActor
private enum DragCatcher {
    static var last: CaughtDrag?
    private static var isInstalled = false

    /// Todos pasan por este método de AppKit, vengan de una lista, de un botón o de una vista cualquiera.
    static func install() -> Bool {
        if isInstalled { return true }
        let begin = NSSelectorFromString("beginDraggingSessionWithItems:fromWindow:withClipRect:event:gesture:source:")
        let make = NSSelectorFromString("_initWithPasteboard:draggingItems:clippingRect:source:isTouch:")
        let types = "@88@0:8@16@24{CGRect={CGPoint=dd}{CGSize=dd}}32@64@72@80", makeTypes = "@76@0:8@16@24{CGRect={CGPoint=dd}{CGSize=dd}}32@64B72"
        guard let manager = NSClassFromString("NSCoreDragManager"), let method = class_getInstanceMethod(manager, begin), let initializer = class_getInstanceMethod(NSDraggingSession.self, make),
              method_getTypeEncoding(method).map({ String(cString: $0) }) == types, method_getTypeEncoding(initializer).map({ String(cString: $0) }) == makeTypes else { return false }
        typealias Make = @convention(c) (Unmanaged<AnyObject>, Selector, NSPasteboard, NSArray, CGRect, AnyObject, Bool) -> Unmanaged<AnyObject>
        let makeSession = unsafeBitCast(method_getImplementation(initializer), to: Make.self)
        let block: @MainActor @convention(block) (AnyObject, NSArray, NSWindow?, CGRect, NSEvent?, AnyObject?, AnyObject) -> AnyObject = { _, items, _, clip, _, _, source in
            let board = NSPasteboard(name: .init("presto.selftest.\(UUID().uuidString)"))
            defer { board.releaseGlobally() }
            board.clearContents()
            board.writeObjects(items.compactMap { ($0 as? NSDraggingItem)?.item as? NSPasteboardWriting })
            let empty = (NSDraggingSession.self as AnyObject).perform(NSSelectorFromString("alloc"))!
            let session = makeSession(empty, make, board, items, clip, source, false).takeRetainedValue() as! NSDraggingSession
            last = CaughtDrag(offered: board, source: source as? NSDraggingSource, session: session)
            return session
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
        isInstalled = true
        return true
    }
}

/// Un arrastre cogido, que se lleva a donde haga falta.
@MainActor
private final class CaughtDrag: NSObject, NSDraggingInfo {
    private let board: NSPasteboard
    private let source: (any NSDraggingSource)?
    private let session: NSDraggingSession
    private var location = CGPoint.zero
    private var over: NSView?

    /// Lo que podría hacer con él otra app.
    var isOfferedOutside: Bool { source?.draggingSession(session, sourceOperationMaskFor: .outsideApplication) != [] }
    private var allowed: NSDragOperation { source?.draggingSession(session, sourceOperationMaskFor: .withinApplication) ?? [] }

    /// - Parameter offered: lo que ha preparado la vista. SwiftUI le añade una promesa de archivo, que solo se puede
    ///   recoger en un arrastre del sistema: aquí se pasa el contenido.
    init(offered: NSPasteboard, source: (any NSDraggingSource)?, session: NSDraggingSession) {
        (self.source, self.session) = (source, session)
        board = NSPasteboard(name: .init("presto.selftest.\(UUID().uuidString)"))
        super.init()
        board.clearContents()
        let type = NSPasteboard.PasteboardType("public.json")
        if let data = offered.data(forType: type) { board.setData(data, forType: type) }
    }

    func begin() { source?.draggingSession?(session, willBeginAt: .zero) }

    func move(to point: CGPoint) -> NSDragOperation {
        location = CGPoint(x: point.x, y: SelfTest.window.contentView!.bounds.height - point.y)
        func destinations(in view: NSView) -> [NSView] { (view.registeredDraggedTypes.isEmpty ? [] : [view]) + view.subviews.flatMap(destinations) }
        over = destinations(in: SelfTest.window.contentView!).last { !$0.isHiddenOrHasHiddenAncestor && $0.convert($0.bounds.intersection($0.visibleRect), to: nil).contains(location) }
        _ = over?.draggingEntered(self)
        return over?.draggingUpdated(self) ?? []
    }

    func drop() {
        if over?.draggingUpdated(self) != [], over?.prepareForDragOperation(self) == true, over?.performDragOperation(self) == true { over?.concludeDragOperation(self) } else { over?.draggingExited(self) }
        over = nil
    }

    /// El sistema se lo dice a quien lo empezó.
    func end() {
        source?.draggingSession?(session, endedAt: .zero, operation: [])
        board.releaseGlobally()
    }

    var draggingDestinationWindow: NSWindow? { SelfTest.window }
    var draggingSourceOperationMask: NSDragOperation { allowed }
    var draggingLocation: NSPoint { location }
    var draggedImageLocation: NSPoint { location }
    let draggedImage: NSImage? = nil
    var draggingPasteboard: NSPasteboard { board }
    let draggingSource: Any? = nil
    var draggingSequenceNumber: Int { session.draggingSequenceNumber }
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    let springLoadingHighlight = NSSpringLoadingHighlight.none
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
        var stop: ObjCBool = false
        for (index, item) in (board.pasteboardItems ?? []).enumerated() where !stop.boolValue { block(NSDraggingItem(pasteboardWriter: item), index, &stop) }
    }
}
