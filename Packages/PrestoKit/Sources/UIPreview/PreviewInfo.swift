import AppKit
import PrestoUI

/// «Obtener información» con datos de mentira: lo que la fuente de verdad saca de la biblioteca y de la
/// página guardada de un álbum, aquí inventado. Tarda un poco, como una lectura del disco.
extension PreviewSource {
    func completeInfo(_ known: ItemInfo, of target: LibraryTarget) async -> ItemInfo {
        try? await Task.sleep(for: .milliseconds(120))
        var info = known
        let index = Int(String(known.id.filter(\.isNumber).suffix(6))) ?? 0
        let year = 1998 + index % 28
        info.genre = info.genre ?? PreviewData.genres[index % PreviewData.genres.count]
        switch known.kind {
        case .song, .musicVideo:
            info.composer = "Compositora Inventada"
            info.discNumber = info.discNumber ?? 1
            info.trackCount = info.trackCount ?? 14
            info.albumReleaseDate = "\(year)-03-\(10 + index % 18)"
            info.recordLabel = "Discos Inventados"
            info.copyright = "℗ \(year) Discos Inventados"
        case .album:
            info.trackCount = info.trackCount ?? 14
            info.durationMs = info.durationMs ?? 53 * 60_000
            info.releaseDate = info.releaseDate ?? "\(year)-03-\(10 + index % 18)"
            info.recordLabel = "Discos Inventados"
            info.copyright = "℗ \(year) Discos Inventados"
            info.upc = String(format: "00%012d", 602_500_000_000 + index)
            info.audioTraits = index % 3 == 0 ? ["atmos", "lossless", "lossy-stereo", "spatial"] : ["hi-res-lossless", "lossless", "lossy-stereo"]
            info.isSingle = index % 11 == 10
            if case .card(let card) = target, case .album(_, true) = card.route { info.dateAdded = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 86_400) }
        case .playlist:
            info.genre = nil
            info.trackCount = info.trackCount ?? 100
            info.lastModified = Date(timeIntervalSince1970: 1_760_000_000 + Double(index) * 3600)
            if case .card(let card) = target, case .playlist(_, true) = card.route { info.dateAdded = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 86_400) }
        }
        return info
    }

    /// `PRESTO_CREDITS=empty`, `offline` o `loading`, para ver los demás estados. El de sin red se arregla al repetir.
    func credits(of target: LibraryTarget) -> CreditsRequest? {
        guard case .song = links(of: target).station else { return nil }
        var mode = ProcessInfo.processInfo.environment["PRESTO_CREDITS"]
        return {
            try? await Task.sleep(for: mode == "loading" ? .seconds(600) : .milliseconds(400))
            switch mode {
            case "empty": return .found([])
            case "offline":
                mode = nil
                return .failed("No se ha podido conectar con Apple Music.")
            default:
                return .found([
                    CreditSection(id: "1", kind: .performers, people: [.init(name: "Intérprete Inventada", roles: ["Voz"]), .init(name: "Guitarrista Inventado", roles: ["Guitarra", "Coros", "Palmas", "Bajo"])]),
                    CreditSection(id: "2", kind: .writers, people: [.init(name: "Compositora Inventada", roles: ["Composición", "Letra"])]),
                    CreditSection(id: "3", kind: .production, people: [.init(name: "Productora Inventada", roles: ["Producción", "Mezcla"]), .init(name: "Alguien sin papel")]),
                ])
            }
        }
    }
}

/// Captura del panel de información, sobre la página que se pida.
///
///     PRESTO_SNAPSHOT=/tmp/info.png PRESTO_ROUTE=album:3 PRESTO_INFO=track:2 swift run UIPreview
///
/// - `PRESTO_INFO=track:N`: de la fila N de la página, como con ⌘I y esa fila elegida.
/// - `PRESTO_INFO=page`: del álbum o la playlist de la página, como desde su menú «…».
/// - `PRESTO_APPEARANCE`, `PRESTO_SNAPSHOT_SIZE` y el argumento `-textSizePercent 200`, como siempre.
///
/// - `PRESTO_INFO_SCROLL=300`: con el contenido desplazado esos puntos, para ver lo que no cabe.
///
/// Guarda la ventana con la hoja puesta; con `PRESTO_INFO_ONLY=1`, solo la hoja.
@MainActor
enum InfoSnapshot {
    private static let environment = ProcessInfo.processInfo.environment
    static let request = environment["PRESTO_INFO"]
    static let isRequested = request != nil

    static func run(_ snapshot: SnapshotRequest) async -> Never {
        if let isDark = snapshot.isDark { NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua) }
        var main: NSWindow?
        for _ in 0..<400 where main == nil {
            main = NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) }
            try? await Task.sleep(for: .milliseconds(25))
        }
        guard let main else { print("la ventana no se ha abierto"); exit(1) }
        main.setFrameAutosaveName("")
        main.setContentSize(snapshot.windowSize)
        await UIAutomation.pagePainted()
        let isShown: Bool
        if let request, request.hasPrefix("track:"), let index = Int(request.dropFirst("track:".count)) {
            isShown = UIAutomation.showInfo(ofTrackAt: index)
        } else {
            isShown = UIAutomation.showInfoOfPage()
        }
        guard isShown else { print("no hay de qué dar información en \(snapshot.route.map { "\($0)" } ?? "la página")"); exit(1) }
        await UIAutomation.infoCompleted()
        if environment["PRESTO_CREDITS"] != "loading" { await UIAutomation.infoCreditsLoaded() }
        for _ in 0..<120 where main.attachedSheet == nil { try? await Task.sleep(for: .milliseconds(25)) }
        await UIAutomation.waitForArtwork()
        try? await Task.sleep(for: .milliseconds(900))
        guard let sheet = main.attachedSheet else { print("la hoja no se ha abierto: \(UIAutomation.infoRows)"); exit(1) }
        if let points = environment["PRESTO_INFO_SCROLL"].flatMap(Double.init), let content = sheet.contentView, let scroll = scrollView(in: content) {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: scroll.contentView.bounds.minY + points))
            scroll.reflectScrolledClipView(scroll.contentView)
            try? await Task.sleep(for: .milliseconds(400))
        }
        do {
            let panel = try WindowSnapshot.png(of: sheet)
            try (environment["PRESTO_INFO_ONLY"] == "1" ? panel : stacked(panel, of: sheet, over: main)).write(to: snapshot.file)
        } catch {
            print("no se ha podido guardar la captura: \(error)")
            exit(1)
        }
        print("\(snapshot.file.lastPathComponent): hoja de \(Int(sheet.frame.width))×\(Int(sheet.frame.height)); \(UIAutomation.infoRows.joined(separator: " | "))")
        exit(0)
    }

    private static func scrollView(in view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(scrollView).first }

    /// La hoja es otra ventana y no sale en la captura de la que la abre: se pinta encima, en su sitio.
    private static func stacked(_ panel: Data, of sheet: NSWindow, over main: NSWindow) throws -> Data {
        let failure = CocoaError(.fileWriteUnknown)
        guard let base = NSBitmapImageRep(data: try WindowSnapshot.png(of: main)), let top = NSBitmapImageRep(data: panel) else { throw failure }
        let size = main.frame.size
        // En un lienzo nuevo: sobre un PNG recién leído no se puede dibujar.
        guard let canvas = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: base.pixelsWide, pixelsHigh: base.pixelsHigh, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { throw failure }
        canvas.size = size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
        base.draw(in: CGRect(origin: .zero, size: size))
        let place = sheet.frame.offsetBy(dx: -main.frame.minX, dy: -main.frame.minY)
        top.draw(in: place, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        guard let png = canvas.representation(using: .png, properties: [:]) else { throw failure }
        return png
    }
}

/// Parte de la prueba automática dedicada a «Obtener información»: `PRESTO_SELFTEST_ONLY=info`.
@MainActor
enum InfoSelfTest {
    static func run(source: PreviewSource) async {
        print("\nObtener información:")
        let main = SelfTest.window!
        let route = Route.album(id: "3", library: false)
        UIAutomation.open(route)
        await SelfTest.pause(1500)
        guard case .detail(let header, let tracks, _)? = source.cachedState(for: route)?.content, tracks.count > 3 else { return SelfTest.check("hay un álbum con canciones", false) }
        SelfTest.check("el panel no se abre solo", !UIAutomation.isInfoOpen && main.attachedSheet == nil)

        // De una canción, como con ⌘I y su fila elegida.
        SelfTest.check("con una canción elegida, la orden abre el panel", UIAutomation.showInfo(ofTrackAt: 2))
        let first = UIAutomation.infoRows
        SelfTest.check("en el acto, con lo que ya dice la fila (\(first.count) datos)", UIAutomation.infoTitle == tracks[2].title && first.count >= 4)
        await UIAutomation.infoCompleted()
        await waitForSheet(main, isShown: true)
        let song = UIAutomation.infoRows
        await UIAutomation.infoCreditsLoaded()
        await SelfTest.pause(300)
        let credits = UIAutomation.infoCredits
        SelfTest.check("con los créditos de la canción (\(credits.count))", credits.count == 5)
        print("  canción: " + song.joined(separator: " | "))
        SelfTest.check("es una hoja de la ventana", main.attachedSheet != nil)
        SelfTest.check("y se completa con lo guardado (\(first.count) → \(song.count) datos)", song.count > first.count)
        SelfTest.check("ningún dato sale vacío ni como desconocido", !song.contains { $0.hasSuffix(": ") || $0.localizedCaseInsensitiveContains("unknown") || $0.localizedCaseInsensitiveContains("desconocid") })
        if let sheet = main.attachedSheet {
            AccessibleElement.enable()
            _ = AccessibleElement.find(in: sheet) { _ in false }
            await SelfTest.pause(400)
            let read = AccessibleElement.find(in: sheet) { !$0.label.isEmpty && !$0.value.isEmpty }.map { "\($0.label): \($0.value)" }
            // La duración se ve con cifras y se oye con palabras.
            let digits = song.filter { $0.contains(/: \d+:\d\d$/) }
            SelfTest.check("VoiceOver lee cada dato con su nombre (\(read.count) de \(song.count))", song.allSatisfy { read.contains($0) || digits.contains($0) })
            let spoken = digits.first.flatMap { row in read.first { $0.hasPrefix(row.prefix { $0 != ":" } + ": ") } }
            SelfTest.check("y la duración, con palabras (\(spoken ?? "-"))", digits.count == 1 && spoken?.contains(/: \d+ [a-z]/) == true)
            let buttons = AccessibleElement.find(in: sheet) { $0.role == "AXButton" }.map { $0.label.isEmpty ? $0.title : $0.label }
            print("  botones: \(buttons)")
            SelfTest.check("tiene «Copiar enlace» y el botón de cerrar", buttons.count >= 2)
            SelfTest.shot("info-cancion", of: sheet)
            await textSizes(sheet)
        }
        UIAutomation.closeInfo()
        await waitForSheet(main, isShown: false)
        SelfTest.check("se cierra", !UIAutomation.isInfoOpen && main.attachedSheet == nil)

        // Del álbum, como desde el «…» de su cabecera.
        SelfTest.check("la del álbum, desde su cabecera", UIAutomation.showInfoOfPage())
        await UIAutomation.infoCompleted()
        await waitForSheet(main, isShown: true)
        let album = UIAutomation.infoRows
        print("  álbum: " + album.joined(separator: " | "))
        SelfTest.check("lleva el título del álbum (\(UIAutomation.infoTitle ?? "-"))", UIAutomation.infoTitle == header.title)
        SelfTest.check("y más datos que la canción no tiene: sello, código, calidad", album.count >= 8 && album != song)
        if let sheet = main.attachedSheet { SelfTest.shot("info-album", of: sheet) }

        // El clic derecho de una fila la ofrece, con su símbolo, y la última.
        UIAutomation.closeInfo()
        await waitForSheet(main, isShown: false)
        let rows = AccessibleElement.find(in: main) { $0.role == "AXButton" && $0.label.contains(", ") && $0.actions.count > 1 && $0.frame.width > 500 }.sorted { $0.frame.maxY > $1.frame.maxY }
        if let row = rows.dropFirst(2).first {
            let place = CGPoint(x: row.frame.midX - main.frame.minX, y: main.frame.maxY - row.frame.midY)
            let menu = PagesSelfTest.contextMenu(at: place).map(PagesSelfTest.outline) ?? []
            SelfTest.check("el clic derecho de una canción la ofrece, la última y con símbolo (\(menu.last ?? "-"))", menu.last == UIAutomation.getInfoTitle)
        } else {
            SelfTest.check("hay filas en las que hacer clic derecho", false)
        }
        // En la barra de menús, con ⌘I.
        let item = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first { $0.title == UIAutomation.getInfoTitle }
        NSApp.mainMenu?.items.forEach { $0.submenu?.update() }
        SelfTest.check("está en la barra de menús con ⌘I (\(item?.keyEquivalent ?? "-"))", item?.keyEquivalent == "i" && item?.keyEquivalentModifierMask.contains(.command) == true)
        UIAutomation.goBack()
        await SelfTest.pause(500)
    }

    /// Al 100, 150 y 200 %: la hoja crece con el texto y no se sale de la ventana.
    private static func textSizes(_ sheet: NSWindow) async {
        let before = UIAutomation.textSize
        var widths: [Int: CGFloat] = [:]
        for size in [100, 150, 200] {
            UIAutomation.textSize = size
            await SelfTest.pause(700)
            widths[size] = sheet.frame.width
            SelfTest.shot("info-cancion-\(size)", of: sheet)
        }
        UIAutomation.textSize = before
        await SelfTest.pause(500)
        SelfTest.check("la hoja crece con el texto (\(widths.sorted { $0.key < $1.key }.map { "\($0.key) %: \(Int($0.value))" }.joined(separator: ", ")))", (widths[200] ?? 0) > (widths[100] ?? 0))
    }

    private static func waitForSheet(_ window: NSWindow, isShown: Bool) async {
        for _ in 0..<40 where (window.attachedSheet != nil) != isShown { await SelfTest.pause(50) }
        await SelfTest.pause(400)
    }
}
