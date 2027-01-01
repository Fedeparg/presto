import AppKit
import PrestoUI

/// Parte de la prueba automática dedicada a arrastrar a la cola. `PRESTO_SELFTEST_ONLY=queue-drag`.
///
/// Pulsa y mueve como un ratón, dentro de su ventana, y el arrastre se coge justo cuando AppKit iba a dárselo al
/// sistema: no sale nada en la pantalla ni se toca el cursor de quien use el Mac. Después se le lleva a la lista por los
/// mismos métodos con los que avisa el sistema.
@MainActor
enum QueueDragSelfTest {
    private static var model: PlayerBarModel { PreviewPlayer.shared.model }
    private static func check(_ name: String, _ passed: Bool) { SelfTest.check(name, passed) }

    static func run() async {
        print("\nArrastrar a la cola:")
        guard DragCatcher.install() else { return check("se pueden coger los arrastres sin que lleguen al sistema", false) }
        defer { DragCatcher.uninstall() }
        UIAutomation.open(.album(id: "3", library: false))
        PreviewPlayer.shared.fillQueue(8)
        await SelfTest.pause(900)
        if !UIAutomation.isQueueVisible { UIAutomation.toggleQueue() }
        await SelfTest.pause(900)
        await songs()
        await reordering()
        await cards()
        await emptyQueue()
        if UIAutomation.isQueueVisible { UIAutomation.toggleQueue() }
        await SelfTest.pause(500)
    }

    // MARK: Dónde está cada cosa, contado desde arriba

    private static var table: NSTableView? { SelfTest.tables.last }

    /// Un punto de una fila de «a continuación»: 0 es su borde de arriba y 1, el de abajo.
    private static func queueRow(_ index: Int, _ part: CGFloat) -> CGPoint {
        guard let table else { return .zero }
        let row = model.queue.history.isEmpty ? index : model.queue.history.count + 1 + index
        guard row < table.numberOfRows else { return .zero }
        let frame = table.convert(table.rect(ofRow: row), to: nil)
        return CGPoint(x: frame.midX, y: SelfTest.window.contentView!.bounds.height - frame.maxY + frame.height * part)
    }

    /// La primera fila a la vista.
    private static var topRow: Int? {
        table.flatMap { table in table.enclosingScrollView.map { table.row(at: CGPoint(x: 100, y: $0.contentView.bounds.minY + $0.contentInsets.top + 25)) } }
    }

    private static func song(_ number: Int) -> CGPoint { CGPoint(x: 460, y: 372 + CGFloat(number - 1) * 46) }

    // MARK: Cada cosa

    private static func songs() async {
        let before = model.queue.upcoming, playing = model.nowPlaying?.id
        let one = await drag(from: song(2), to: queueRow(2, 0.1), shot: "arrastrar-cola")
        check("una canción entra donde se suelta (\(titles()))", one == .copy && model.queue.upcoming.count == 9 && Array(model.queue.upcoming[0..<2]) == Array(before[0..<2]) && Array(model.queue.upcoming[3...]) == Array(before[2...]))
        check("y arriba sigue lo siguiente, no el historial (fila \(topRow ?? -1))", !model.queue.history.isEmpty && topRow == model.queue.history.count + 1)
        check("sin elegirla ni cambiar lo que suena", UIAutomation.selectedRows.isEmpty && model.nowPlaying?.id == playing)

        for (number, modifiers) in [(3, NSEvent.ModifierFlags()), (5, .command), (6, .command)] {
            SelfTest.click(x: song(number).x, y: song(number).y, modifiers: modifiers)
            await SelfTest.pause(150)
        }
        let selected = UIAutomation.selectedRows, chosen = PreviewData.albumPage("3").tracks
        let several = await drag(from: song(5), to: queueRow(0, 0.1), shot: "arrastrar-cola-varias")
        let expected = [2, 4, 5].compactMap { chosen.indices.contains($0) ? chosen[$0].title : nil }
        check("con una de varias elegidas van todas, en su orden, delante de la primera (\(titles()))", several == .copy && selected.count == 3 && model.queue.upcoming.prefix(3).map(\.title) == expected && model.queue.upcoming.count == 12)
        check("y siguen elegidas", UIAutomation.selectedRows == selected)
        let again = await drag(from: song(5), to: queueRow(11, 0.9))
        check("lo mismo se puede arrastrar otra vez, y detrás de la última va al final", again == .copy && model.queue.upcoming.suffix(3).map(\.title) == expected && model.queue.upcoming.count == 15)
        check("a otra app no se le ofrece nada", DragCatcher.last?.isOfferedOutside == false)
    }

    /// El arrastre lo empieza la propia tabla.
    private static func reordering() async {
        let before = model.queue.upcoming.map(\.id)
        let moved = await drag(from: queueRow(0, 0.5), to: queueRow(3, 0.1), type: "com.apple.SwiftUI.listReorder")
        let after = model.queue.upcoming.map(\.id)
        check("una canción de la cola cambia de sitio (\(moved.map { "\($0.rawValue)" } ?? "sin arrastre"), \(titles()))", after == [before[1], before[2], before[0]] + before[3...])
    }

    private static func cards() async {
        SelfTest.openSection(row: SidebarSelfTest.Row.albums)
        await SelfTest.pause(1500)
        let route = UIAutomation.currentRoute, count = model.queue.upcoming.count, first = model.queue.upcoming[0].id
        let album = await drag(from: CGPoint(x: 340, y: 260), to: queueRow(1, 0.1), shot: "arrastrar-cola-album")
        let added = model.queue.upcoming.count - count
        check("un álbum entra entero, desde su tarjeta y sin abrirlo (\(added) canciones)", album == .copy && added > 1 && model.queue.upcoming[0].id == first && UIAutomation.currentRoute == route)
    }

    private static func emptyQueue() async {
        PreviewPlayer.shared.clear()
        await SelfTest.pause(500)
        check("cola vacía", model.queue == QueueDisplay())
        let album = await drag(from: CGPoint(x: 340, y: 260), to: CGPoint(x: 1190, y: 500))
        check("con la cola vacía se suelta en cualquier parte (\(model.queue.upcoming.count))", album == .copy && !model.queue.upcoming.isEmpty)
    }

    private static func titles() -> [String] { model.queue.upcoming.prefix(5).map(\.title) }

    /// Pulsa, mueve y, si empieza un arrastre, lo suelta en otro sitio. Devuelve lo que se ofrecía a hacer ahí.
    /// `nil`: no ha empezado ninguno.
    private static func drag(from start: CGPoint, to end: CGPoint, type: String = "public.json", shot: String? = nil) async -> NSDragOperation? {
        DragCatcher.last = nil
        DragCatcher.type = .init(type)
        // Lo que se pulsa de una tarjeta se monta con el ratón encima, y de verdad siempre pasa antes de pulsar.
        SelfTest.point(x: start.x, y: start.y)
        await SelfTest.pause(300)
        SelfTest.mouse(.leftMouseDown, start.x, start.y)
        for step in [2.0, 5, 9, 14, 20, 28] {
            SelfTest.mouse(.leftMouseDragged, start.x + step / 4, start.y + step)
            await SelfTest.pause(20)
        }
        SelfTest.mouse(.leftMouseUp, start.x + 7, start.y + 28)
        await SelfTest.pause(200)
        guard let drag = DragCatcher.last else { return nil }
        await outside { drag.begin() }
        let operation = drag.move(to: end)
        await SelfTest.pause(shot == nil ? 150 : 600)
        if let shot { SelfTest.shot(shot) }
        await outside { drag.drop() }
        await SelfTest.pause(200)
        await outside { drag.end() }
        await SelfTest.pause(600)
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
}

extension PageContent {
    fileprivate var tracks: [TrackRow] { if case .detail(_, let tracks, _) = self { tracks } else { [] } }
}

/// Coge los arrastres que la app empezaría y no los deja llegar al sistema. Es de `DragSelfTest`, en
/// `trabajo/fase-9-barra-lateral`; aquí, además, se quita al acabar.
@MainActor
private enum DragCatcher {
    static var last: CaughtDrag?
    /// Lo que se lleva de lo que ha preparado la vista.
    static var type = NSPasteboard.PasteboardType("public.json")
    private static var original: (method: Method, implementation: IMP)?

    /// Todos pasan por este método de AppKit, vengan de una lista, de un botón o de una vista cualquiera.
    static func install() -> Bool {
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
            last = CaughtDrag(offered: board, type: type, source: source as? NSDraggingSource, session: session)
            return session
        }
        original = (method, method_setImplementation(method, imp_implementationWithBlock(block)))
        return true
    }

    static func uninstall() {
        if let original { method_setImplementation(original.method, original.implementation) }
        (original, last) = (nil, nil)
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
    init(offered: NSPasteboard, type: NSPasteboard.PasteboardType, source: (any NSDraggingSource)?, session: NSDraggingSession) {
        (self.source, self.session) = (source, session)
        board = NSPasteboard(name: .init("presto.selftest.\(UUID().uuidString)"))
        super.init()
        board.clearContents()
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
    var draggingSource: Any? { source as? NSTableView }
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
