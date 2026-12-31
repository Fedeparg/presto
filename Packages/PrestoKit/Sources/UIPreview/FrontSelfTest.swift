import AppKit
import PrestoUI

/// Lo que solo se puede probar con la app delante: menús abiertos, la pantalla completa de macOS,
/// atajos, foco y el paso real a segundo plano. Le quita el foco a quien use el Mac: solo con
/// `PRESTO_SELFTEST_FRONT=1 PRESTO_SELFTEST_ONLY=front`.
@MainActor
enum FrontSelfTest {
    private static var player: PreviewPlayer { .shared }
    private static var model: PlayerBarModel { PreviewPlayer.shared.model }
    private static var window: NSWindow { SelfTest.window }
    private static var table: NSTableView? { SelfTest.tables.last }

    /// Teclas que nadie ha querido: el sistema pita por cada una.
    private static var beeps = 0
    private static var openMenu: NSMenu?

    static func run() async {
        guard NSApp.isActive, window.isKeyWindow else { return SelfTest.check("la app está delante", false) }
        print("\nCon la app delante:")
        listenForBeeps()
        for (name, isOpen) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
                nonisolated(unsafe) let menu = note.object as? NSMenu
                MainActor.assumeIsolated { openMenu = isOpen ? menu : nil }
            }
        }
        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(900)
        SelfTest.click(x: 693, y: 304)
        await SelfTest.pause(600)
        for step in [shortcuts, queueRows, escapeOutsideFullScreen, songMenu, systemFullScreen, background] {
            // Si otra app se ha puesto delante, lo que sigue no probaría nada.
            for _ in 0..<5 where !(NSApp.isActive && window.isKeyWindow) {
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
                await SelfTest.pause(400)
            }
            SelfTest.check("la app sigue delante", NSApp.isActive && window.isKeyWindow)
            await step()
        }
    }

    private static func listenForBeeps() {
        let selector = #selector(NSResponder.noResponder(for:))
        guard let method = class_getInstanceMethod(NSResponder.self, selector) else { return }
        let block: @convention(block) (AnyObject, Selector) -> Void = { _, event in
            if event == #selector(NSResponder.keyDown(with:)) { MainActor.assumeIsolated { beeps += 1 } }
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    private static func escape() async {
        SelfTest.type("\u{1B}", code: 53)
        await SelfTest.pause(350)
    }

    // MARK: Atajos y cola

    private static func shortcuts() async {
        // El menú «Controles» sabe de la ventana por `focusedSceneValue`.
        func isReady() -> Bool { PlayerSelfTest.controlsMenu.first?.isEnabled == true }
        let start = Date.now
        while !isReady(), Date.now.timeIntervalSince(start) < 4 { await SelfTest.pause(50) }
        SelfTest.check("el menú «Controles» está activo (tras \(Int(Date.now.timeIntervalSince(start) * 1000)) ms; foco en \(window.firstResponder.map { "\(type(of: $0))".prefix(40) } ?? "-"))", isReady())
        let song = model.nowPlaying?.id
        SelfTest.type(" ", code: 49)
        await SelfTest.pause(250)
        let paused = model.nowPlaying?.isPlaying == false
        SelfTest.type(" ", code: 49)
        await SelfTest.pause(250)
        SelfTest.check("Espacio pausa y reanuda", paused && model.nowPlaying?.isPlaying == true)
        SelfTest.type(String(UnicodeScalar(NSRightArrowFunctionKey)!), code: 124, modifiers: [.command, .numericPad, .function])
        await SelfTest.pause(500)
        SelfTest.check("⌘→ pasa a la siguiente", model.nowPlaying?.id != song)
        let volume = model.volume ?? 0
        SelfTest.type(String(UnicodeScalar(NSDownArrowFunctionKey)!), code: 125, modifiers: [.command, .numericPad, .function])
        await SelfTest.pause(200)
        SelfTest.check("⌘↓ baja el volumen", (model.volume ?? 0) < volume)
    }

    private static func queueRows() async {
        player.fillQueue(40)
        UIAutomation.toggleQueue()
        await SelfTest.pause(700)
        guard let table else { return SelfTest.check("se encuentra la lista de la cola", false) }
        let first = model.queue.history.isEmpty ? 0 : model.queue.history.count + 1
        func point(_ position: Int) -> CGPoint {
            let frame = table.convert(table.rect(ofRow: first + position), to: nil)
            return CGPoint(x: frame.minX + 110, y: window.contentView!.bounds.height - frame.midY)
        }
        SelfTest.click(x: point(2).x, y: point(2).y)
        await SelfTest.pause(300)
        SelfTest.check("un clic elige esa fila de la cola (\(table.selectedRow - first))", table.selectedRow == first + 2)
        SelfTest.shot("cola-fila-elegida")
        SelfTest.type(String(UnicodeScalar(NSDownArrowFunctionKey)!), code: 125, modifiers: [.numericPad, .function])
        await SelfTest.pause(250)
        SelfTest.check("la flecha baja a la siguiente (\(table.selectedRow - first))", table.selectedRow == first + 3)
        guard let removed = model.queue.upcoming.dropFirst(3).first?.id else { return SelfTest.check("hay una cuarta en la cola (\(model.queue.upcoming.count) pendientes)", false) }
        SelfTest.type("\u{7F}", code: 51)
        await SelfTest.pause(400)
        SelfTest.check("Suprimir la quita", !model.queue.upcoming.contains { $0.id == removed })
        await reorder(from: point(1), to: point(4))
        guard let chosen = model.queue.upcoming.dropFirst().first?.id else { return SelfTest.check("hay una segunda en la cola (\(model.queue.upcoming.count) pendientes)", false) }
        SelfTest.click(x: point(1).x, y: point(1).y)
        SelfTest.click(x: point(1).x, y: point(1).y, count: 2)
        await SelfTest.pause(500)
        SelfTest.check("doble clic en una fila de la cola la reproduce", model.nowPlaying?.id == chosen)
        if UIAutomation.isQueueVisible { UIAutomation.toggleQueue() }
        await SelfTest.pause(500)
    }

    /// El arrastre del sistema sigue al ratón de verdad, que aquí se lleva al destino. El botón no se
    /// puede pulsar de verdad sin permiso, así que puede que el sistema lo dé por soltado antes.
    private static func reorder(from start: CGPoint, to end: CGPoint) async {
        let before = model.queue.upcoming.map(\.id), mouse = CGEvent(source: nil)?.location
        func warp(_ point: CGPoint) {
            let place = window.convertPoint(toScreen: CGPoint(x: point.x, y: window.contentView!.bounds.height - point.y))
            CGWarpMouseCursorPosition(CGPoint(x: place.x, y: NSScreen.screens[0].frame.height - place.y))
        }
        warp(start)
        await SelfTest.pause(100)
        SelfTest.mouse(.leftMouseDown, start.x, start.y)
        for step in 1...20 {
            let part = CGFloat(step) / 20, point = CGPoint(x: start.x + 3 * part, y: start.y + (end.y + 10 - start.y) * part)
            warp(point)
            SelfTest.mouse(.leftMouseDragged, point.x, point.y)
            await SelfTest.pause(25)
        }
        SelfTest.shot("cola-arrastrando")
        SelfTest.mouse(.leftMouseUp, end.x, end.y + 10)
        await SelfTest.pause(700)
        if let mouse { CGWarpMouseCursorPosition(mouse) }
        let after = model.queue.upcoming.map(\.id)
        print("  arrastrar una fila de la cola: \(after == before ? "no ha movido nada (puede ser el botón, que no es de verdad)" : "de 1 a \(before.dropFirst().first.flatMap(after.firstIndex) ?? -1)"); registro: \(player.log.last ?? "-")")
        SelfTest.shot("cola-tras-arrastrar")
    }

    // MARK: Escape

    private static func escapeOutsideFullScreen() async {
        beeps = 0
        SelfTest.type("\u{F704}", code: 122)
        await SelfTest.pause(300)
        SelfTest.check("(control) una tecla que nadie quiere sí pita", beeps > 0)
        beeps = 0
        for _ in 0..<3 { await escape() }
        SelfTest.check("Escape sin nada abierto no pita (\(beeps)) ni cambia nada", beeps == 0 && !window.styleMask.contains(.fullScreen) && window.isVisible)
    }

    private static func songMenu() async {
        UIAutomation.toggleQueue()
        await SelfTest.pause(700)
        SelfTest.click(x: 988 - 135, y: 780)
        await SelfTest.pause(900)
        let items = openMenu?.items ?? []
        print("  menú «…» de la cápsula: \(items.map { $0.isSeparatorItem ? "—" : "\($0.title)\($0.isEnabled ? "" : " (inactiva)")" })")
        SelfTest.check("el «…» de la cápsula abre su menú", items.count >= 2 && items.prefix(2).allSatisfy(\.isEnabled))
        screen("menu-capsula")
        await escape()
        SelfTest.check("con el menú abierto, Escape cierra solo el menú", openMenu == nil && UIAutomation.isQueueVisible)
        await escape()
        SelfTest.check("y otra vez, la cola", !UIAutomation.isQueueVisible)
        SelfTest.click(x: 988, y: 780)
        await SelfTest.pause(900)
        if let menu = openMenu, let index = menu.items.firstIndex(where: { ["Go to Artist", "Ir al artista"].contains($0.title) }) {
            menu.performActionForItem(at: index)
            menu.cancelTrackingWithoutAnimation()
        }
        await SelfTest.pause(900)
        SelfTest.check("«Ir al artista» lleva a su página (\(UIAutomation.currentRoute?.name ?? "-"))", UIAutomation.currentRoute == .artist(id: "7", library: false))
        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(700)
    }

    private static func systemFullScreen() async {
        func isFull() -> Bool { window.styleMask.contains(.fullScreen) }
        window.toggleFullScreen(nil)
        await SelfTest.pause(2500)
        guard isFull() else { return SelfTest.check("la ventana entra en pantalla completa", false) }
        UIAutomation.toggleQueue()
        await SelfTest.pause(700)
        screen("pantalla-completa-cola")
        beeps = 0
        await escape()
        SelfTest.check("en pantalla completa, Escape cierra antes la cola", !UIAutomation.isQueueVisible && isFull())
        await SelfTest.pause(400)
        await escape()
        await SelfTest.pause(2500)
        SelfTest.check("y sin nada que cerrar saca a la ventana de la pantalla completa (\(beeps) pitidos)", !isFull() && beeps == 0)
        if isFull() {
            window.toggleFullScreen(nil)
            await SelfTest.pause(2500)
        }
        await escape()
        SelfTest.check("de vuelta en su ventana, Escape no pita", beeps == 0 && !isFull())
    }

    // MARK: Segundo plano de verdad

    private static func background() async {
        UIAutomation.isAppActive = nil
        // Una canción del álbum que se ve: sus barras están en la fila.
        SelfTest.click(x: 693, y: 304)
        await SelfTest.pause(900)
        if model.nowPlaying?.isPlaying != true { model.actions.togglePlayPause?() }
        await SelfTest.pause(1500)
        let bars = PlayerSelfTest.equalizerBars
        func has(_ key: String) -> Bool { !bars.isEmpty && bars.allSatisfy { $0.animation(forKey: key) != nil } }
        SelfTest.check("delante y sonando, las barras se mueven (\(bars.count))", has("dance"))
        // Otra app se pone delante, y al cerrarse vuelve esta: la ruta es la de `PRESTO_OTHER_APP`.
        guard let path = ProcessInfo.processInfo.environment["PRESTO_OTHER_APP"] else { return print("  (sin PRESTO_OTHER_APP: sin probar el paso a segundo plano)") }
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        let other = try? await NSWorkspace.shared.openApplication(at: URL(filePath: path), configuration: options)
        await untilActive(false)
        await burst("real-frenado", waits: false) {}
        await SelfTest.pause(200)
        SelfTest.check("al dejar de estar delante acaban quietas (activa: \(NSApp.isActive))", !NSApp.isActive && bars.allSatisfy { ($0.animationKeys() ?? []).isEmpty })
        other?.terminate()
        await untilActive(true)
        await burst("real-arranque", waits: false) {}
        SelfTest.check("y al volver se mueven (activa: \(NSApp.isActive), con el teclado: \(window.isKeyWindow))", has("dance"))
        await burst("real-pausa") { model.actions.togglePlayPause?() }
        await burst("real-reanudar") { model.actions.togglePlayPause?() }
        window.miniaturize(nil)
        await SelfTest.pause(1500)
        SelfTest.check("con la ventana minimizada no queda ninguna animación", bars.allSatisfy { ($0.animationKeys() ?? []).isEmpty })
        window.deminiaturize(nil)
        await SelfTest.pause(1500)
        SelfTest.check("y al recuperarla se mueven (activa: \(NSApp.isActive), con el teclado: \(window.isKeyWindow), a la vista: \(UIAutomation.isWindowVisible))", has("dance"))
    }

    private static func untilActive(_ isActive: Bool) async {
        for _ in 0..<300 where NSApp.isActive != isActive { await SelfTest.pause(10) }
    }

    /// Una captura cada 40 ms, aproximadamente, durante segundo y medio.
    private static func burst(_ name: String, waits: Bool = true, _ change: () -> Void) async {
        if waits { await SelfTest.pause(1500) }
        SelfTest.shot("\(name)-00")
        change()
        let start = CACurrentMediaTime()
        for index in 1...36 {
            let wait = start + Double(index) * 0.04 - CACurrentMediaTime()
            if wait > 0 { await SelfTest.pause(Int(wait * 1000)) }
            SelfTest.shot("\(name)-\(String(format: "%02d", index))-\(Int((CACurrentMediaTime() - start) * 1000))")
        }
    }

    /// Con la ventana del menú, que es otra.
    private static func screen(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PRESTO_SELFTEST_SHOTS"] else { return }
        SelfTest.shot(name)
        for (index, other) in NSApp.windows.enumerated() where other !== window && other.isVisible {
            try? WindowSnapshot.png(of: other).write(to: URL(filePath: folder).appending(path: "\(name)-ventana\(index).png"))
        }
    }
}
