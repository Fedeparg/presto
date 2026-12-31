import AppKit
import SwiftUI

/// Captura de ventana sin interacción: la app arranca, espera a que la página esté
/// pintada, guarda un PNG y termina. Sirve para revisar la interfaz sin tocar el ratón.
///
/// Variables de entorno:
/// - `PRESTO_SNAPSHOT`: ruta del PNG. Sin ella no hay captura.
/// - `PRESTO_ROUTE`: pantalla, con los nombres de `Route.name` (`home`, `album:123`…).
/// - `PRESTO_APPEARANCE`: `dark` o `light`. Sin ella, la del sistema.
/// - `PRESTO_SNAPSHOT_PHASE`: `skeleton` para capturar el esqueleto de carga en vez del contenido.
/// - `PRESTO_SNAPSHOT_SIZE`: tamaño de la ventana en puntos, p. ej. `1326x826`.
/// - `PRESTO_FLAT_GLASS`: `1` para pintar el cristal liso, si la pantalla está bloqueada.
/// - `PRESTO_DEBUG_PANEL`: `1` para abrir el panel de rendimiento.
/// - `PRESTO_PAGE_SORT` (`artist`, `-artist`…), `PRESTO_PAGE_FIND` (lo que se busca en ella) y
///   `PRESTO_PAGE_SELECT` (la fila que se elige, desde 0): la lista de la página.
/// - `PRESTO_ACTIVE`: `1` para pintarla como la ventana activa.
/// - `PRESTO_PLAYER_PANEL`: `queue` para abrir el panel de la cola; `lyrics`, el de la
///   letra; `lyrics-full`, la letra a pantalla completa; `volume`, el deslizador de volumen.
public struct SnapshotRequest: Sendable {
    public enum Phase: String, Sendable { case skeleton, content }
    public enum PlayerPanel: String, Sendable { case queue, volume, lyrics, lyricsFullScreen = "lyrics-full" }

    public var file: URL
    public var route: Route?
    public var isDark: Bool?
    public var phase: Phase
    public var windowSize: CGSize
    public var showsDebugPanel: Bool
    public var playerPanel: PlayerPanel?
    public var pageSort: String?
    public var pageFind: String?
    public var pageSelection: Int?
    public var isActive = false

    public init(file: URL, route: Route? = nil, isDark: Bool? = nil, phase: Phase = .content, windowSize: CGSize = CGSize(width: 1326, height: 826), showsDebugPanel: Bool = false, playerPanel: PlayerPanel? = nil) {
        self.file = file
        self.route = route
        self.isDark = isDark
        self.phase = phase
        self.windowSize = windowSize
        self.showsDebugPanel = showsDebugPanel
        self.playerPanel = playerPanel
    }

    /// `nil` si no se ha pedido ninguna captura.
    public init?(environment: [String: String] = ProcessInfo.processInfo.environment) {
#if PRESTO_PUBLICA
        return nil
#else
        guard let path = environment["PRESTO_SNAPSHOT"], !path.isEmpty else { return nil }
        self.init(file: URL(filePath: path))
        route = environment["PRESTO_ROUTE"].flatMap(Route.init(name:))
        isDark = switch environment["PRESTO_APPEARANCE"] {
        case "dark": true
        case "light": false
        default: nil
        }
        phase = environment["PRESTO_SNAPSHOT_PHASE"].flatMap(Phase.init(rawValue:)) ?? .content
        showsDebugPanel = environment["PRESTO_DEBUG_PANEL"] == "1"
        playerPanel = environment["PRESTO_PLAYER_PANEL"].flatMap(PlayerPanel.init(rawValue:))
        pageSort = environment["PRESTO_PAGE_SORT"]
        pageFind = environment["PRESTO_PAGE_FIND"]
        pageSelection = environment["PRESTO_PAGE_SELECT"].flatMap(Int.init)
        isActive = environment["PRESTO_ACTIVE"] == "1"
        if let parts = environment["PRESTO_SNAPSHOT_SIZE"]?.split(separator: "x").compactMap({ Double($0) }), parts.count == 2, parts.allSatisfy({ $0 > 0 }) {
            windowSize = CGSize(width: parts[0], height: parts[1])
        }
#endif
    }
}

@MainActor
public enum WindowSnapshot {
    public enum Failure: Error { case noWindow, cannotDraw, cannotEncode }

    /// Hace la captura pedida y termina la app: código 0 si se ha guardado, 1 si no.
    /// Hay que llamarla cuando la app ya ha arrancado.
    public static func run(_ request: SnapshotRequest) async -> Never {
#if PRESTO_PUBLICA
        // En la de publicación no hay capturas: ni se piden ni queda código que las haga.
        exit(1)
#else
        do {
            if let isDark = request.isDark { NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua) }
            let window = try await mainWindow()
            // Para que el tamaño de la captura no quede guardado como el de la ventana.
            window.setFrameAutosaveName("")
            window.setContentSize(request.windowSize)
            let settled: Bool = switch request.phase {
            case .skeleton: await PaintMonitor.shared.waitUntilSettled(.skeleton, quiet: .milliseconds(150), timeout: .seconds(5))
            case .content: await PaintMonitor.shared.waitUntilSettled(.content, quiet: .milliseconds(600), timeout: .seconds(15))
            }
            switch request.playerPanel {
            case .queue: UIAutomation.toggleQueue()
            case .volume: UIAutomation.toggleVolume()
            case .lyrics: UIAutomation.toggleLyrics()
            case .lyricsFullScreen: UIAutomation.toggleLyricsFullScreen()
            case nil: break
            }
            if request.isActive { UIAutomation.isAppActive = true }
            if let sort = request.pageSort { UIAutomation.sortPage(sort) }
            if let text = request.pageFind { UIAutomation.findInPage(text) }
            while UIAutomation.isListingPage { try await Task.sleep(for: .milliseconds(10)) }
            if let row = request.pageSelection { UIAutomation.selectRow(row) }
            // Las carátulas del panel, o de las filas que salen, también tienen que llegar.
            if request.playerPanel != nil || request.pageSort != nil || request.pageFind != nil || request.pageSelection != nil {
                PaintMonitor.shared.painted(.content)
                _ = await PaintMonitor.shared.waitUntilSettled(.content, quiet: .milliseconds(600), timeout: .seconds(10))
            }
            if !settled { log("se ha agotado el plazo; se captura lo que haya") }
            // El panel tarda una vuelta en leer la memoria.
            if request.showsDebugPanel { try await Task.sleep(for: .milliseconds(1300)) }
            try png(of: window).write(to: request.file)
            exit(0)
        } catch {
            log("captura fallida: \(error)")
            exit(1)
        }
#endif
    }

    /// Imagen de la ventana entera, con su barra de título, a la escala de su pantalla.
    ///
    /// Primero se le pide al compositor del sistema, que es quien dibuja el cristal y los
    /// desenfoques. Una app puede leer así sus propias ventanas sin permiso de grabación de
    /// pantalla. Si no la da (pantalla bloqueada o dormida), la dibuja la propia app, sin
    /// esos efectos.
    public static func png(of window: NSWindow) throws -> Data {
#if PRESTO_PUBLICA
        throw Failure.cannotDraw
#else
        let bitmap: NSBitmapImageRep
        if let image = composedImage(of: window) {
            bitmap = NSBitmapImageRep(cgImage: image)
        } else {
            log("el compositor no ha dado la imagen; sin efecto de cristal")
            bitmap = try drawnImage(of: window)
        }
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw Failure.cannotEncode }
        return data
#endif
    }

    /// La ventana dibujada por la propia app. AppKit se deja lo que va dentro de un
    /// `NSGlassEffectView` (la barra lateral), así que eso se dibuja aparte sobre un color liso.
    private static func drawnImage(of window: NSWindow) throws -> NSBitmapImageRep {
        guard let root = window.contentView?.superview ?? window.contentView else { throw Failure.noWindow }
        root.layoutSubtreeIfNeeded()
        let bitmap = try drawing(of: root)
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw Failure.cannotDraw }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context

        func paint(_ view: NSView) throws {
            guard !view.bounds.isEmpty else { return }
            try drawing(of: view).draw(in: frame(of: view, in: root), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        }
        for glass in descendants(of: root, as: NSGlassEffectView.self) {
            guard let content = glass.contentView else { continue }
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                let area = frame(of: glass, in: root)
                NSColor.windowBackgroundColor.setFill()
                area.fill()
                NSColor.quaternarySystemFill.setFill()
                area.fill(using: .sourceOver)
                for table in descendants(of: glass, as: NSTableView.self) {
                    for row in table.selectedRowIndexes {
                        guard let view = table.rowView(atRow: row, makeIfNecessary: false) else { continue }
                        NSColor.secondarySystemFill.setFill()
                        NSBezierPath(roundedRect: frame(of: view, in: root).insetBy(dx: 10, dy: 0), xRadius: 8, yRadius: 8).fill()
                    }
                }
            }
            try paint(content)
            // Las listas tampoco se dibujan con su contenedor: hay que ir celda a celda.
            for table in descendants(of: glass, as: NSTableView.self) {
                let rows = table.rows(in: table.visibleRect)
                for row in rows.lowerBound..<rows.upperBound {
                    for cell in table.rowView(atRow: row, makeIfNecessary: false)?.subviews ?? [] where !(cell is NSVisualEffectView) { try paint(cell) }
                }
            }
        }
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            if let button = window.standardWindowButton(kind) { try paint(button) }
        }
        return bitmap
    }

    private static func drawing(of view: NSView) throws -> NSBitmapImageRep {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure.cannotDraw }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    /// Marco de una vista en la imagen, con el origen abajo a la izquierda.
    private static func frame(of view: NSView, in root: NSView) -> CGRect {
        var frame = root.convert(view.bounds, from: view)
        if root.isFlipped { frame.origin.y = root.bounds.height - frame.maxY }
        return frame
    }

    private static func descendants<View: NSView>(of view: NSView, as type: View.Type) -> [View] {
        view.subviews.flatMap { child in ((child as? View).map { [$0] } ?? []) + descendants(of: child, as: type) }
    }

    /// `CGWindowListCreateImage` sigue en el sistema, pero el SDK ya no la declara: su
    /// sustituta, ScreenCaptureKit, exige el permiso de grabación hasta para lo propio.
    private static func composedImage(of window: NSWindow) -> CGImage? {
        guard let image = composedImage(number: window.windowNumber, options: [.boundsIgnoreFraming, .bestResolution]), image.width > 1, !isEmpty(image) else { return nil }
        return image
    }

    /// Una ventana propia a un píxel por punto. Vale desde cualquier hilo: para ráfagas.
    public nonisolated static func quickImage(windowNumber: Int) -> CGImage? {
#if PRESTO_PUBLICA
        nil
#else
        composedImage(number: windowNumber, options: [.boundsIgnoreFraming, .nominalResolution])
#endif
    }

    private nonisolated static func composedImage(number: Int, options quality: CGWindowImageOption) -> CGImage? {
        typealias CreateImage = @convention(c) (CGRect, UInt32, CGWindowID, UInt32) -> Unmanaged<CGImage>?
        let anyLibrary = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard number > 0, let symbol = dlsym(anyLibrary, "CGWindowListCreateImage") else { return nil }
        let createImage = unsafeBitCast(symbol, to: CreateImage.self)
        let options = CGWindowListOption.optionIncludingWindow.rawValue
        return createImage(.null, options, CGWindowID(number), quality.rawValue)?.takeRetainedValue()
    }

    /// Con la pantalla bloqueada o dormida el compositor devuelve una imagen transparente.
    private static func isEmpty(_ image: CGImage) -> Bool {
        var pixels = [UInt8](repeating: 0, count: 16 * 16 * 4)
        return pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return true }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
            return stride(from: 3, to: buffer.count, by: 4).allSatisfy { buffer[$0] == 0 }
        }
    }

    private static func mainWindow() async throws -> NSWindow {
        // Con la pantalla bloqueada la ventana puede tardar mucho más de lo normal en crearse.
        for _ in 0..<800 {
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil && $0.styleMask.contains(.titled) && !($0 is NSPanel) }) { return window }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw Failure.noWindow
    }

    private static func log(_ message: String) {
        FileHandle.standardError.write(Data("Captura: \(message)\n".utf8))
    }
}
