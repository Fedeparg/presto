import AppKit
@testable import PrestoUI

/// Un arrastre que no toca el ratón ni la pantalla: se le cuenta a la vista que lo recibiría, como hace el sistema.
/// No prueba que un arrastre de verdad empiece; sí qué pasa al pasar por encima y al soltar.
@MainActor
final class FakeDrag: NSObject, NSDraggingInfo {
    private let board = NSPasteboard(name: .init("presto.tests.\(UUID().uuidString)"))
    private let mounted: Mounted
    private var location = CGPoint.zero
    private var over: NSView?

    init(_ token: DragToken, in mounted: Mounted) throws {
        self.mounted = mounted
        super.init()
        board.clearContents()
        board.setData(try JSONEncoder().encode(token), forType: .init("public.json"))
    }

    /// Lo lleva a un punto, contado desde arriba a la izquierda. Devuelve lo que se ofrece a hacer ahí.
    @discardableResult func move(x: CGFloat, y: CGFloat) async -> NSDragOperation {
        // It starts somewhere else: by the time it gets here, the views already know.
        await mounted.settle(3)
        location = CGPoint(x: x, y: mounted.window.frame.height - y)
        // La de más adentro, como el sistema.
        let new = mounted.views(NSView.self).last { !$0.registeredDraggedTypes.isEmpty && $0.convert($0.bounds.intersection($0.visibleRect), to: nil).contains(location) }
        if new !== over {
            over?.draggingExited(self)
            over = new
            _ = new?.draggingEntered(self)
        }
        let operation = over?.draggingUpdated(self) ?? []
        await mounted.settle(3)
        return operation
    }

    /// Lo suelta donde esté. Si ahí no se admite, no pasa nada.
    func drop() async {
        if over?.draggingUpdated(self) != [], over?.prepareForDragOperation(self) == true, over?.performDragOperation(self) == true { over?.concludeDragOperation(self) } else { over?.draggingExited(self) }
        over = nil
        await mounted.settle()
        board.releaseGlobally()
    }

    var draggingDestinationWindow: NSWindow? { mounted.window }
    let draggingSourceOperationMask: NSDragOperation = [.copy, .move, .delete, .generic]
    var draggingLocation: NSPoint { location }
    var draggedImageLocation: NSPoint { location }
    let draggedImage: NSImage? = nil
    var draggingPasteboard: NSPasteboard { board }
    let draggingSource: Any? = nil
    let draggingSequenceNumber = 1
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
