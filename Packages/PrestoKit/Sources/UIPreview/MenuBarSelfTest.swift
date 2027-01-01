import AppKit
import PrestoUI

/// La barra de menús tal como la monta SwiftUI, el menú del Dock y «Ir a la canción actual».
/// `PRESTO_SELFTEST_ONLY=menubar`.
///
/// En segundo plano la ventana no es la activa y el sistema tiene apagado lo que actúa sobre ella:
/// aquí se mira que cada orden exista con su atajo y que ninguno se repita. Cuándo se apaga cada una
/// lo cubren las pruebas de PrestoUI.
@MainActor
enum MenuBarSelfTest {
    private struct Order {
        /// En inglés y en español.
        let titles: [String]
        /// Varios si el sistema cambia la tecla según el teclado.
        let shortcuts: [String]

        init(_ english: String, _ spanish: String, _ shortcuts: String...) {
            titles = [english, spanish]
            self.shortcuts = shortcuts
        }
    }

    private static let orders = [
        Order("Back", "Atrás", "⌘[", "⌘Ñ"), Order("Forward", "Adelante", "⌘]", "⌘´"), Order("Reload Page", "Recargar la página", "⌘R"),
        Order("Search", "Buscar", "⌘F"), Order("Home", "Inicio", "⌥⌘1"), Order("New", "Novedades", "⌥⌘2"), Order("Radio", "Radio", "⌥⌘3"),
        Order("Recently Added", "Añadido recientemente", "⌃⌘1"), Order("Artists", "Artistas", "⌃⌘2"), Order("Albums", "Álbumes", "⌃⌘3"),
        Order("Songs", "Canciones", "⌃⌘4"), Order("Music Videos", "Videoclips", "⌃⌘7"),
        Order("Pause", "Pausa", "Espacio"), Order("Play", "Reproducir", "Espacio"), Order("Next Track", "Siguiente", "⌘→"), Order("Previous Track", "Anterior", "⌘←"), Order("Stop", "Detener", "⌘."),
        Order("Library Mix", "Mezcla de tu biblioteca", "⌥Espacio"),
        Order("Go to Current Song", "Ir a la canción actual", "⌘L"), Order("Increase Volume", "Aumentar volumen", "⌘↑"),
        Order("Decrease Volume", "Reducir volumen", "⌘↓"), Order("Set Volume to Maximum", "Ajustar volumen al máximo", "⇧⌘↑"),
        Order("Set Volume to Minimum", "Ajustar volumen al mínimo", "⇧⌘↓"), Order("Forward 10 Seconds", "Avanzar 10 segundos", "⌥⌘→"),
        Order("Back 10 Seconds", "Retroceder 10 segundos", "⌥⌘←"),
        Order("Playlist…", "Playlist…", "⌘N"), Order("Playlist from Selection…", "Playlist a partir de la selección…", "⇧⌘N"),
        Order("Show Lyrics", "Mostrar letra", "⌃⌘U"), Order("Show Playing Next", "Mostrar a continuación", "⌥⌘U"), Order("Now Playing", "Ahora suena", "⇧⌘F"),
        Order("Find", "Buscar", "⌥⌘F"), Order("Get Info…", "Obtener información…", "⌘I"), Order("Presto Help", "Ayuda de Presto", "⌘?", "⇧⌘?", "⇧⌘/", "⇧⌘'"),
        Order("Increase Text Size", "Aumentar tamaño del texto", "⌘+"), Order("Decrease Text Size", "Reducir tamaño del texto", "⌘-"),
        Order("Actual Size", "Tamaño real", "⇧⌘0"), Order("Performance Panel", "Panel de rendimiento", "⇧⌘D"),
        Order("MiniPlayer", "Minirreproductor", "⌥⌘M"), Order("Switch to MiniPlayer", "Cambiar a minirreproductor", "⇧⌘M"),
        Order("Presto", "Presto", "⌘0"),
    ]

    @MainActor private struct Line {
        let depth: Int
        let item: NSMenuItem
        var shortcut: String { item.keyEquivalent.isEmpty ? "" : MenuBarSelfTest.shortcut(item) }
    }

    static func run(source: PreviewSource) async {
        let lines = outline(NSApp.mainMenu, depth: 0)
        print("Barra de menús:")
        for line in lines {
            guard !line.item.isSeparatorItem else { print(String(repeating: "  ", count: line.depth) + "—"); continue }
            let flags = [line.item.isHidden ? "oculta" : nil, line.item.isAlternate ? "alternativa" : nil, line.item.isEnabled ? nil : "apagada"].compactMap(\.self)
            print(String(repeating: "  ", count: line.depth) + line.item.title + (line.shortcut.isEmpty ? "" : "  [\(line.shortcut)]") + (flags.isEmpty ? "" : "  (\(flags.joined(separator: ", ")))"))
        }
        checkOrders(lines)
        checkDuplicates(lines)
        checkSeparators(NSApp.mainMenu)
        await dock()
        await dialogs()
        await currentSong()
        await currentSongOfArtist(source)
        SelfTest.window.setContentSize(CGSize(width: 1326, height: 826))
    }

    private static func checkOrders(_ lines: [Line]) {
        // «Play» y «Pause» son la misma orden: está la que toque.
        let playOrPause = orders.filter { $0.shortcuts == ["Espacio"] }
        let missing = orders.filter { order in
            order.shortcuts != ["Espacio"] && !lines.contains { order.titles.contains($0.item.title) && order.shortcuts.contains($0.shortcut) }
        }
        SelfTest.check("cada orden está con su atajo \(missing.isEmpty ? "" : "(faltan \(missing.map { "\($0.titles[0]) \($0.shortcuts[0])" }))")", missing.isEmpty)
        SelfTest.check("reproducir o pausar, con la barra espaciadora", lines.contains { line in line.shortcut == "Espacio" && playOrPause.contains { $0.titles.contains(line.item.title) } })

        func children(of titles: [String]) -> [String] {
            guard let index = lines.firstIndex(where: { titles.contains($0.item.title) && $0.item.submenu != nil }) else { return [] }
            return lines.dropFirst(index + 1).prefix { $0.depth > lines[index].depth }.map(\.item.title)
        }
        let modes = children(of: ["Repeat", "Repetir"])
        SelfTest.check("Repetir tiene los tres modos (\(modes))", modes == ["Off", "All", "One"] || modes == ["Desactivado", "Todo", "Una"])
        SelfTest.check("Aleatorio está", lines.contains { ["Shuffle", "Aleatorio"].contains($0.item.title) })
        SelfTest.check("«Canción actual» está en el menú Canción", lines.contains { ["Current Song", "Canción actual"].contains($0.item.title) })
        SelfTest.check("Archivo tiene «Nueva»", !children(of: ["New", "Nueva"]).isEmpty)
    }

    private static func checkDuplicates(_ lines: [Line]) {
        let used = lines.filter { !$0.shortcut.isEmpty && !$0.item.isHidden && !$0.item.isAlternate }
        let repeated = Dictionary(grouping: used, by: \.shortcut).filter { $0.value.count > 1 }.mapValues { $0.map(\.item.title) }
        SelfTest.check("ningún atajo repetido \(repeated.isEmpty ? "" : "\(repeated)")", repeated.isEmpty)
    }

    /// Los de cada menú son nuestros y del sistema: ninguno al principio, al final ni dos seguidos.
    private static func checkSeparators(_ bar: NSMenu?) {
        let wrong = (bar?.items.compactMap(\.submenu) ?? []).filter { menu in
            let shown = menu.items.filter { !$0.isHidden }.map(\.isSeparatorItem)
            return shown.first == true || shown.last == true || zip(shown, shown.dropFirst()).contains { $0 && $1 }
        }
        SelfTest.check("ningún separador suelto \(wrong.map(\.title))", wrong.isEmpty)
    }

    /// Se pide como lo pide el sistema, al delegado de la app.
    private static func dock() async {
        let model = PreviewPlayer.shared.model
        func menu() -> NSMenu? { NSApp.delegate?.applicationDockMenu?(NSApp) }
        guard let first = menu(), let now = model.nowPlaying else { return SelfTest.check("el sistema recibe el menú del Dock", false) }
        print("  menú del Dock: \(first.items.map { $0.isSeparatorItem ? "—" : "\($0.title)\($0.isEnabled ? "" : " (apagada)")" })")
        SelfTest.check("el menú del Dock enseña la canción que suena", first.items.contains { $0.title == now.title })
        func choose(_ titles: [String]) async {
            guard let menu = menu(), let index = menu.items.firstIndex(where: { titles.contains($0.title) && $0.action != nil }) else { return SelfTest.check("el Dock tiene \(titles[0])", false) }
            menu.performActionForItem(at: index)
            await SelfTest.pause(100)
        }
        let wasPlaying = now.isPlaying
        await choose(["Pause", "Pausa", "Play", "Reproducir"])
        SelfTest.check("desde el Dock se pausa y se reanuda", model.nowPlaying?.isPlaying == !wasPlaying)
        await choose(["Pause", "Pausa", "Play", "Reproducir"])
        await choose(["Next", "Siguiente"])
        SelfTest.check("desde el Dock se pasa a la siguiente", model.nowPlaying?.title != now.title)
        await choose(["Previous", "Anterior"])
        SelfTest.check("y se vuelve a la anterior", model.nowPlaying?.title == now.title)
    }

    /// ⌘. con algo delante lo cierra, y sin nada, detiene. Sin ventana activa, se dice cuál haría de ella.
    private static func dialogs() async {
        let main = SelfTest.window!, model = PreviewPlayer.shared.model
        UIAutomation.keyWindow = main
        defer { UIAutomation.keyWindow = nil }
        func sheet(isShown: Bool) async -> Bool {
            for _ in 0..<60 where (main.attachedSheet != nil) != isShown { await SelfTest.pause(50) }
            await SelfTest.pause(300)
            return (main.attachedSheet != nil) == isShown
        }
        func isNewEnabled() -> Bool {
            let titles = ["Playlist…"]
            return outline(NSApp.mainMenu, depth: 0).contains { titles.contains($0.item.title) && $0.item.isEnabled }
        }
        if model.nowPlaying?.isPlaying != true { model.actions.togglePlayPause?() }
        await SelfTest.pause(600)
        let queue = model.queue

        UIAutomation.askNewPlaylist()
        SelfTest.check("⌘N pregunta el nombre", await sheet(isShown: true))
        let text = main.attachedSheet?.firstResponder as? NSText
        SelfTest.check("y se empieza escribiéndolo (\(main.attachedSheet?.firstResponder.map { String(describing: type(of: $0)) } ?? "-"), teclado: \(NSApp.isFullKeyboardAccessEnabled))", text?.isEditable == true)
        SelfTest.shot("nueva-playlist", of: main.attachedSheet ?? main)
        SelfTest.command(".", code: 47)
        SelfTest.check("⌘. lo cierra", await sheet(isShown: false))
        SelfTest.check("sin tocar la música", model.nowPlaying?.isPlaying == true && model.queue == queue)

        UIAutomation.open(.album(id: "doble", library: false))
        await SelfTest.pause(900)
        // La descripción entera sale en una ventana emergente.
        AccessibleElement.enable()
        await SelfTest.pause(600)
        func isOpen() -> Bool { main.childWindows?.contains { $0.isVisible && $0.className.contains("Popover") } == true }
        AccessibleElement.find(in: main) { ["Read full description", "Leer la descripción entera"].contains($0.label) }.first?.press()
        for _ in 0..<40 where !isOpen() { await SelfTest.pause(50) }
        SelfTest.check("la descripción se abre (\(main.childWindows?.map(\.className) ?? []))", isOpen())
        SelfTest.command(".", code: 47)
        for _ in 0..<40 where isOpen() { await SelfTest.pause(50) }
        SelfTest.check("⌘. la cierra, sin tocar la música", !isOpen() && model.nowPlaying?.isPlaying == true && model.queue == queue)

        _ = UIAutomation.showInfoOfPage()
        SelfTest.check("«Obtener información» se abre", await sheet(isShown: true))
        // Con la app detrás no hay ventana activa y estos menús están siempre apagados: no demostraría nada.
        let off = "con ella delante, ⌘N está apagada"
        if NSApp.isActive { SelfTest.check(off, !isNewEnabled()) } else { SelfTest.skip(off, "con la app detrás lo está siempre") }
        SelfTest.command(".", code: 47)
        SelfTest.check("⌘. la cierra", await sheet(isShown: false))
        SelfTest.check("sin tocar la música", model.nowPlaying?.isPlaying == true && model.queue == queue)
        UIAutomation.goBack()
        await SelfTest.pause(400)

        if NSApp.isActive {
            SelfTest.command(".", code: 47)
        } else {
            SelfTest.skip("sin nada delante, ⌘. es «Detener»", "con la app detrás está apagado")
            model.actions.stop?()
        }
        await SelfTest.pause(300)
        SelfTest.check("«Detener» para, vuelve al principio y deja la cola", model.nowPlaying?.isPlaying == false && model.nowPlaying?.position == 0 && model.queue == queue)
        model.actions.togglePlayPause?()
        await SelfTest.pause(600)
    }

    private static func currentSong() async {
        // Ventana baja: la fila queda por debajo del borde y hay que ir a ella.
        SelfTest.window.setContentSize(CGSize(width: 900, height: 480))
        UIAutomation.select(section: .home)
        await SelfTest.pause(600)
        guard let ids = PreviewPlayer.shared.model.nowPlaying?.trackIDs else { return SelfTest.check("hay algo sonando", false) }
        UIAutomation.goToCurrentSong()
        await SelfTest.pause(1200)
        let selected = UIAutomation.selectedTrackID
        SelfTest.check("«Ir a la canción actual» abre su álbum (\(UIAutomation.currentRoute?.name ?? "-"))", UIAutomation.currentRoute?.name.hasPrefix("album:") == true)
        SelfTest.check("y la selecciona (\(selected ?? "-") de \(ids))", selected.map(ids.contains) == true)
        SelfTest.check("y baja hasta ella (\(Int(pageOffset)) pt)", pageOffset > 1)
        SelfTest.shot("cancion-actual")
        // Ya en su álbum, desde arriba del todo: se mueve sin abrir otra página.
        UIAutomation.goBack()
        await SelfTest.pause(400)
        UIAutomation.goForward()
        await SelfTest.pause(600)
        // Sin nada elegido, para ver que la segunda vez hace algo: atrás y adelante conservan la selección.
        UIAutomation.deselectTrack()
        let entry = UIAutomation.currentEntry
        UIAutomation.goToCurrentSong()
        await SelfTest.pause(600)
        SelfTest.check("en su propia lista la vuelve a seleccionar", UIAutomation.selectedTrackID.map(ids.contains) == true)
        SelfTest.check("y no abre otra página", UIAutomation.currentEntry == entry)
    }

    /// En la página de un artista, con la ventana ancha y con la estrecha, donde el lanzamiento va encima de las canciones.
    private static func currentSongOfArtist(_ source: PreviewSource) async {
        let route = Route.artist(id: "4", library: false)
        for size in [CGSize(width: 1326, height: 826), CGSize(width: 900, height: 700), CGSize(width: 760, height: 480)] {
            let name = "\(Int(size.width))×\(Int(size.height))"
            SelfTest.window.setContentSize(size)
            UIAutomation.open(route)
            await SelfTest.pause(1200)
            guard case .artist(let header, _)? = source.cachedState(for: route)?.content, let song = header.highlights?.songs.first, let scroll = pageScroll else { return SelfTest.check("el artista tiene canciones populares", false) }
            source.play(song, in: route)
            await SelfTest.pause(300)
            UIAutomation.deselectTrack()
            scroll.contentView.scroll(to: CGPoint(x: scroll.contentView.bounds.minX, y: 1000 - scroll.contentInsets.top))
            scroll.reflectScrolledClipView(scroll.contentView)
            await SelfTest.pause(400)
            let before = pageOffset
            UIAutomation.goToCurrentSong()
            await SelfTest.pause(800)
            let after = pageOffset
            SelfTest.check("en un artista, a \(name), sube hasta la canción (\(Int(before)) → \(Int(after)) pt)", before > 700 && after < before - 200 && UIAutomation.selectedTrackID == song.id)
            SelfTest.shot("cancion-actual-artista-\(Int(size.width))")
            UIAutomation.goBack()
            await SelfTest.pause(400)
        }
    }

    /// Cuánto se ha bajado en la página. La de `SelfTest` busca una vista alta, y esta ventana no lo es.
    private static var pageOffset: CGFloat {
        guard let scroll = pageScroll else { return -1 }
        return scroll.contentView.bounds.minY + scroll.contentInsets.top
    }

    private static var pageScroll: NSScrollView? {
        let scrolls = SelfTest.window.contentView!.descendants(of: NSScrollView.self).filter { $0.frame.height > 300 && $0.frame.width > 400 }
        return scrolls.max { $0.frame.width < $1.frame.width }
    }

    private static func outline(_ menu: NSMenu?, depth: Int) -> [Line] {
        guard let menu else { return [] }
        // Es lo que hace el sistema antes de abrirlo: sin esto SwiftUI no pone al día sus órdenes.
        menu.delegate?.menuNeedsUpdate?(menu)
        return menu.items.flatMap { [Line(depth: depth, item: $0)] + outline($0.submenu, depth: depth + 1) }
    }

    private static func shortcut(_ item: NSMenuItem) -> String {
        let names = [NSUpArrowFunctionKey: "↑", NSDownArrowFunctionKey: "↓", NSLeftArrowFunctionKey: "←", NSRightArrowFunctionKey: "→", 32: "Espacio", 27: "Esc", 13: "Intro", 8: "⌫", 127: "⌦"]
        var mask = item.keyEquivalentModifierMask
        let key = item.keyEquivalent
        if key.count == 1, key != key.lowercased() { mask.insert(.shift) }
        let signs: [(NSEvent.ModifierFlags, String)] = [(.function, "fn "), (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let name = key.unicodeScalars.first.flatMap { names[Int($0.value)] } ?? key.uppercased()
        return signs.filter { mask.contains($0.0) }.map(\.1).joined() + name
    }
}
