import AppKit
import Metrics
import PrestoUI

/// Parte de la prueba automática dedicada al reproductor: barra, cola, volumen y marca de
/// la canción que suena. Las coordenadas son las de una ventana de 1326 × 826.
@MainActor
enum PlayerSelfTest {
    private static var player: PreviewPlayer { .shared }
    private static var model: PlayerBarModel { PreviewPlayer.shared.model }
    private static var now: NowPlaying? { model.nowPlaying }

    /// Centros de los botones de la barra. No se mueven al abrir la cola ni la letra.
    private enum Bar {
        static let y: CGFloat = 780
        static let lineY: CGFloat = 799
        static let shuffle: CGFloat = 444, previous: CGFloat = 478, play: CGFloat = 512, next: CGFloat = 546, repeatMode: CGFloat = 580
        static let artwork: CGFloat = 624, lyrics: CGFloat = 982
        static let queue: CGFloat = 1018, volume: CGFloat = 1090
        static let line: ClosedRange<CGFloat> = 607...955
    }

    private static func rowY(_ number: Int) -> CGFloat { 372 + CGFloat(number - 1) * 46 }
    private static func queueY(_ position: Int) -> CGFloat { 126 + CGFloat(position - 1) * 50 }

    static func run() async {
        print("\nReproductor:")
        print("  el sistema dice que la ventana \(UIAutomation.isWindowVisible ? "se ve" : "no se ve")")
        UIAutomation.isWindowVisible = true
        // Los clics van a la posición final de cada botón: las animaciones se miran aparte.
        UIAutomation.disablesAnimations = true
        defer { UIAutomation.disablesAnimations = false }
        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(900)
        await empty()
        await rows()
        await transport()
        await scrubbing()
        await queue()
        await volume()
        await animations()
        await menus()
        await escape()
        await hoverButtons()
        await timings()
        await idleCost()
        UIAutomation.isWindowVisible = false
    }

    /// Espera a que acabe una animación del sistema, sin saber cuánto dura.
    private static func settles(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<25 {
            if condition() { return true }
            await SelfTest.pause(120)
        }
        return condition()
    }

    private static func sidebar() -> NSSplitViewController? {
        func find(_ view: NSView) -> NSSplitViewController? {
            if let split = view as? NSSplitView, let controller = split.delegate as? NSSplitViewController { return controller }
            return view.subviews.lazy.compactMap(find).first
        }
        return find(SelfTest.window.contentView!)
    }

    /// La columna lateral, abierta del todo.
    private static var isPanelOpen: Bool {
        func splits(_ view: NSView) -> [NSSplitView] { ((view as? NSSplitView).map { [$0] } ?? []) + view.subviews.flatMap(splits) }
        return splits(SelfTest.window.contentView!).contains { split in
            guard let panel = split.arrangedSubviews.last, panel !== split.arrangedSubviews.first else { return false }
            return !panel.isHidden && abs(panel.frame.width - 270) < 1
        }
    }

    // MARK: Pasos

    /// Con cualquier panel abierto y en la ventana más pequeña, la barra está entera y donde estaba.
    static func narrowWindows() async {
        print("\nBarra en ventanas pequeñas:")
        for width in [760, 900, 1326] {
            SelfTest.window.setContentSize(CGSize(width: width, height: width == 1326 ? 826 : 480))
            await SelfTest.pause(700)
            let closed = SelfTest.playerControls()
            SelfTest.check("a \(width) puntos la barra tiene sus once botones (\(closed.count))", closed.count == 11)
            print("  \(closed.map { "\(Int($0.minX))–\(Int($0.maxX))" }.joined(separator: " "))")
            for (name, toggle) in [("la cola", UIAutomation.toggleQueue), ("la letra", UIAutomation.toggleLyrics)] {
                toggle()
                var frames: [[CGRect]] = []
                for _ in 0..<8 {
                    await SelfTest.pause(90)
                    frames.append(SelfTest.playerControls())
                }
                let bounds = CGRect(x: 0, y: 0, width: CGFloat(width), height: 826)
                SelfTest.check("a \(width) con \(name), todos dentro de la ventana y pulsables", frames.last!.count == 11 && frames.last!.allSatisfy { bounds.contains($0) && $0.width >= 20 && $0.height >= 20 })
                if let moved = frames.first(where: { $0 != closed }) { print("  se han movido a \(moved.map { "\(Int($0.minX))–\(Int($0.maxX)) y \(Int($0.minY))" }.joined(separator: " "))") }
                SelfTest.check("y no se han movido en ningún momento", !closed.isEmpty && frames.allSatisfy { $0 == closed })
                SelfTest.shot("barra-\(width)-\(name == "la cola" ? "cola" : "letra")")
                toggle()
                await SelfTest.pause(500)
            }
            // Con la barra lateral oculta, la barra se centra en la ventana.
            sidebar()?.toggleSidebar(nil)
            func isCentered(_ frames: [CGRect]) -> Bool { frames.count == 11 && abs((frames.first!.minX + frames.last!.maxX) / 2 - CGFloat(width) / 2) < 8 }
            let centered = await settles { isCentered(SelfTest.playerControls(from: 0)) }
            SelfTest.check("a \(width) sin barra lateral queda centrada en la ventana", centered)
            SelfTest.shot("barra-\(width)-sin-lateral")
            sidebar()?.toggleSidebar(nil)
            let returned = await settles { SelfTest.playerControls() == closed }
            SelfTest.check("y al volver, donde estaba", returned)
        }
    }

    /// Sin nada cargado la cápsula sigue ahí, pero nada de lo que depende de una canción responde.
    private static func empty() async {
        player.clear()
        await SelfTest.pause(200)
        SelfTest.shot("reproductor-vacio")
        let log = player.log
        for x in [Bar.shuffle, Bar.previous, Bar.play, Bar.next, Bar.repeatMode, Bar.artwork, Bar.lyrics, Bar.queue] {
            SelfTest.click(x: x, y: Bar.y)
            await SelfTest.pause(60)
        }
        await drag(from: CGPoint(x: Bar.line.lowerBound + 50, y: Bar.lineY), to: CGPoint(x: Bar.line.upperBound - 50, y: Bar.lineY)) {}
        SelfTest.check("vacío: ni el transporte ni el progreso hacen nada", now == nil && player.log == log)
        SelfTest.check("vacío: no se abren ni la letra ni la cola", !UIAutomation.isLyricsVisible && !UIAutomation.isLyricsFullScreen && !UIAutomation.isQueueVisible)
        SelfTest.click(x: Bar.volume, y: Bar.y)
        await SelfTest.pause(100)
        SelfTest.shot("reproductor-vacio-volumen")
        SelfTest.click(x: Bar.volume, y: Bar.y)
        await SelfTest.pause(100)
        // Se acaba la música con un panel abierto: se queda, se puede cerrar y ya no se vuelve a abrir.
        for (x, isOpen) in [(Bar.lyrics, { UIAutomation.isLyricsVisible }), (Bar.queue, { UIAutomation.isQueueVisible })] {
            model.nowPlaying = NowPlaying(id: "suelta", title: "Suelta", artist: "A", isPlaying: true, duration: 100)
            await SelfTest.pause(100)
            SelfTest.click(x: x, y: Bar.y)
            await SelfTest.pause(200)
            let wasOpen = isOpen()
            player.clear()
            await SelfTest.pause(200)
            let stays = isOpen()
            SelfTest.shot(x == Bar.lyrics ? "letra-sin-cancion" : "cola-sin-cancion")
            SelfTest.click(x: x, y: Bar.y)
            await SelfTest.pause(200)
            let closes = !isOpen()
            SelfTest.click(x: x, y: Bar.y)
            await SelfTest.pause(100)
            SelfTest.check("al acabarse la música, el panel de \(x == Bar.lyrics ? "la letra" : "la cola") se queda, se cierra y no se reabre", wasOpen && stays && closes && !isOpen())
        }
    }

    /// La marca anterior se funde: hasta que acaba, hay dos. Después no puede quedar ninguna vieja.
    private static func checkOnlyMarked(_ row: Int) async {
        await SelfTest.pause(600)
        SelfTest.check("y al acabar el fundido solo queda marcada esa fila (\(markedRows))", markedRows == [row])
    }

    private static func rows() async {
        SelfTest.click(x: 700, y: rowY(2))
        SelfTest.click(x: 700, y: rowY(2), count: 2)
        await SelfTest.pause(60)
        SelfTest.check("doble clic en una fila: la barra ya la enseña, cargando (\(now?.title ?? "-"))", now?.trackIDs == ["track-43"] && now?.isLoading == true)
        // La marca de la anterior se está fundiendo: aún puede estar.
        SelfTest.check("y la fila ya está marcada (\(markedRows))", markedRows.contains(2))
        SelfTest.shot("reproductor-cargando")
        await checkOnlyMarked(2)
        SelfTest.check("después suena", now?.isLoading == false && now?.isPlaying == true)

        SelfTest.click(x: 663, y: 304)
        await SelfTest.pause(60)
        SelfTest.check("el botón Play del álbum empieza por la primera", now?.trackIDs == ["track-42"] && markedRows.contains(1))
        SelfTest.check("y deja el resto en la cola", model.queue.upcoming.count == 12)
        await checkOnlyMarked(1)
        SelfTest.click(x: 568, y: 304)
        await SelfTest.pause(60)
        SelfTest.check("el botón aleatorio del álbum reproduce barajado", now?.isShuffled == true && model.queue.upcoming.count == 12)
        SelfTest.click(x: 663, y: 304)
        await SelfTest.pause(600)
    }

    private static func transport() async {
        BodyCount.reset()
        let paints = Metrics.recent.filter { $0.name == "page.paint" }.count
        SelfTest.click(x: Bar.next, y: Bar.y)
        await SelfTest.pause(60)
        SelfTest.check("siguiente", now?.trackIDs == ["track-43"] && markedRows.contains(2))
        await SelfTest.pause(600)
        reportBodies("cambiar de canción")
        SelfTest.check("tras «siguiente» solo queda marcada la nueva (\(markedRows))", markedRows == [2])
        if BodyCount.isEnabled {
            let counts = BodyCount.counts
            SelfTest.check("cambiar de canción no repinta la página ni las filas", ["PageView", "DetailPage", "TrackRowView"].allSatisfy { counts[$0] == nil })
            // La que deja de sonar, la que carga y esta misma al empezar a sonar. Muy de vez en cuando, una más.
            SelfTest.check("solo cambian los iconos de dos filas (\(counts["TrackLeadingCell"] ?? 0) evaluaciones)", (3...4).contains(counts["TrackLeadingCell"] ?? 0))
        }
        SelfTest.check("ni hay page.paint nuevos", Metrics.recent.filter { $0.name == "page.paint" }.count == paints)

        SelfTest.click(x: Bar.previous, y: Bar.y)
        await SelfTest.pause(60)
        SelfTest.check("anterior", now?.trackIDs == ["track-42"] && markedRows.contains(1))
        await checkOnlyMarked(1)
        BodyCount.reset()
        SelfTest.click(x: Bar.play, y: Bar.y)
        await SelfTest.pause(60)
        SelfTest.check("pausar", now?.isPlaying == false && markedRows == [1])
        reportBodies("pausar")
        let position = now?.elapsed(at: .now)
        await SelfTest.pause(300)
        SelfTest.check("en pausa el tiempo no avanza", now?.elapsed(at: .now) == position)
        SelfTest.click(x: Bar.play, y: Bar.y)
        await SelfTest.pause(300)
        SelfTest.check("reanudar", now?.isPlaying == true && now!.elapsed(at: .now) > position!)

        SelfTest.click(x: Bar.shuffle, y: Bar.y)
        await SelfTest.pause(80)
        var modes: [NowPlaying.RepeatMode?] = []
        for _ in 0..<3 {
            SelfTest.click(x: Bar.repeatMode, y: Bar.y)
            await SelfTest.pause(80)
            modes.append(now?.repeatMode)
        }
        SelfTest.check("aleatorio", now?.isShuffled == true)
        SelfTest.check("repetir: todo, una, apagado", modes == [.all, .one, .off])
    }

    private static var seeks: [String] { player.log.filter { $0.hasPrefix("seek") } }

    private static func scrubbing() async {
        let width = Bar.line.upperBound - Bar.line.lowerBound
        let before = now?.position
        await drag(from: CGPoint(x: Bar.line.lowerBound + width * 0.25, y: Bar.lineY), to: CGPoint(x: Bar.line.lowerBound + width * 0.75, y: Bar.lineY)) {
            SelfTest.check("arrastrar el progreso no salta hasta soltar", now?.position == before && !player.log.contains { $0.hasPrefix("seek") })
            SelfTest.shot("reproductor-arrastrando")
        }
        let part = now.map { $0.position / ($0.duration ?? 1) } ?? 0
        // El deslizador del sistema centra el tirador bajo el ratón: cerca de los extremos el valor
        // se separa un poco de la parte de línea que se ha pulsado.
        SelfTest.check("al soltar salta una vez al 75 % (\(seeks))", abs(part - 0.75) < 0.03 && seeks.count == 1)
    }

    private static func queue() async {
        player.fillQueue(2000)
        await SelfTest.pause(300)
        let memory = MemoryProbe.footprintMB()
        let paints = Metrics.recent.filter { $0.name == "page.paint" }.count
        BodyCount.reset()
        SelfTest.click(x: Bar.queue, y: Bar.y)
        await SelfTest.pause(100)
        SelfTest.check("el botón abre la cola", UIAutomation.isQueueVisible)
        reportBodies("abrir la cola")
        SelfTest.check("abrirla no vuelve a cargar la página", Metrics.recent.filter { $0.name == "page.paint" }.count == paints)
        await SelfTest.pause(1200)
        print("  memoria: \(format(memory)) MB antes de abrir la cola de 2.000, \(format(MemoryProbe.footprintMB())) MB con ella abierta")
        SelfTest.shot("cola")

        // Saltar a la tercera.
        var target = model.queue.upcoming[2]
        SelfTest.click(x: 1150, y: queueY(3))
        SelfTest.click(x: 1150, y: queueY(3), count: 2)
        await SelfTest.pause(300)
        SelfTest.check("doble clic salta a la entrada", now?.id == target.id && model.queue.upcoming.count == 1997)
        target = model.queue.upcoming[0]
        SelfTest.shot("cola-tras-saltar")

        // La lista sigue empezando por lo siguiente: el primer puesto es el nuevo primero.
        // Una lista del sistema no elige con el clic si la ventana no está activa, y activarla le
        // quitaría el teclado al usuario: se elige la fila por la propia lista.
        chooseQueueRow(model.queue.history.count + 1)
        await SelfTest.pause(100)
        SelfTest.key("\u{7F}", code: 51)
        await SelfTest.pause(200)
        SelfTest.check("clic y Suprimir quitan la primera", player.log.last == "remove \(target.id)" && model.queue.upcoming.count == 1996)
        let following = model.queue.upcoming[0]
        SelfTest.key("\u{7F}", code: 51)
        await SelfTest.pause(200)
        SelfTest.check("y otra vez Suprimir, la siguiente", player.log.last == "remove \(following.id)" && model.queue.upcoming.count == 1995)
        let chosen = model.queue.upcoming[0]
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(300)
        SelfTest.check("Intro la reproduce", now?.id == chosen.id)
        SelfTest.shot("cola-tras-quitar")
        SelfTest.escape()
        await SelfTest.pause(200)
        SelfTest.check("con el foco en la cola, Escape la cierra", !UIAutomation.isQueueVisible)
        if !UIAutomation.isQueueVisible { UIAutomation.toggleQueue() }
        await SelfTest.pause(200)

        // Abrir y cerrar varias veces.
        let start = cpuSeconds()
        for _ in 0..<10 {
            UIAutomation.toggleQueue()
            await SelfTest.pause(120)
        }
        let times = Metrics.recent.filter { $0.name == "queue.paint" }.map(\.milliseconds)
        print("  abrir la cola con 2.000 entradas: primera \(format(times[0])) ms; después \(times.dropFirst().map(format).joined(separator: ", ")) ms")
        print("  procesador por cada abrir y cerrar: \(format((cpuSeconds() - start) / 5 * 1000)) ms")

        // Recorrerla entera no debe acumular memoria.
        let opened = MemoryProbe.footprintMB()
        await scrollQueue()
        print("  memoria tras recorrer la cola: \(format(opened)) → \(format(MemoryProbe.footprintMB())) MB")
        UIAutomation.toggleQueue()
        await SelfTest.pause(300)
        print("  memoria con la cola cerrada: \(format(MemoryProbe.footprintMB())) MB")
        let stall = await longestStall { UIAutomation.toggleQueue() }
        SelfTest.check("reabrirla tras recorrerla no para la app (\(format(stall)) ms, \(format(MemoryProbe.footprintMB())) MB)", stall < 1000)
        // Se ha pedido a medio cerrar: el sistema acaba de cerrarla y luego la vuelve a abrir.
        SelfTest.check("cerrarla y volver a abrirla enseguida la deja abierta", await settles { isPanelOpen } && UIAutomation.isQueueVisible)
        await SelfTest.pause(300)

        SelfTest.click(x: 1294, y: 68)
        await SelfTest.pause(200)
        SelfTest.check("vaciar", player.log.last == "clear" && model.queue.upcoming.isEmpty && now != nil)
        SelfTest.shot("cola-vacia")
        SelfTest.click(x: Bar.queue, y: Bar.y)
        await SelfTest.pause(200)
        SelfTest.check("el botón cierra la cola", !UIAutomation.isQueueVisible)
        await SelfTest.pause(500)
        player.fillQueue(40)
    }

    private static func volume() async {
        SelfTest.click(x: Bar.volume, y: Bar.y)
        await SelfTest.pause(200)
        SelfTest.shot("volumen")
        // El deslizador ocupa los 92 puntos a la izquierda del altavoz.
        SelfTest.click(x: 1000, y: Bar.y)
        await SelfTest.pause(200)
        SelfTest.check("el deslizador cambia el volumen (\(format(model.volume ?? -1)))", (model.volume ?? 1) < 0.4 && player.log.last?.hasPrefix("volume") == true)
        SelfTest.click(x: Bar.volume, y: Bar.y)
        await SelfTest.pause(100)
        model.volume = nil
        await SelfTest.pause(100)
        SelfTest.shot("sin-volumen")
        model.volume = 0.6
    }

    /// Escape sin el foco en ningún panel.
    private static func escape() async {
        func press() async {
            SelfTest.window.makeFirstResponder(nil)
            SelfTest.escape()
            await SelfTest.pause(150)
        }
        UIAutomation.toggleQueue()
        UIAutomation.toggleVolume()
        await SelfTest.pause(200)
        await press()
        SelfTest.check("Escape cierra primero lo último abierto, el volumen", !UIAutomation.isVolumeExpanded && UIAutomation.isQueueVisible)
        await press()
        SelfTest.check("y después la cola, sin tener el foco", !UIAutomation.isQueueVisible)
        UIAutomation.toggleLyrics()
        await SelfTest.pause(200)
        UIAutomation.toggleLyricsFullScreen()
        await SelfTest.pause(400)
        await press()
        SelfTest.check("a pantalla completa, sale de ella y la letra sigue en su panel", !UIAutomation.isLyricsFullScreen && UIAutomation.isLyricsVisible)
        await SelfTest.pause(300)
        await press()
        SelfTest.check("y otra vez, cierra la letra", !UIAutomation.isLyricsVisible)
        SelfTest.window.makeFirstResponder(nil)
        SelfTest.check("sin nada abierto, la tecla no queda sin dueño (el sistema pitaría)", SelfTest.window.performKeyEquivalent(with: SelfTest.escapeEvent))

        let route = UIAutomation.currentRoute
        UIAutomation.showSearch()
        await SelfTest.pause(500)
        UIAutomation.toggleQueue()
        await SelfTest.pause(200)
        if UIAutomation.isSearchFieldFocused {
            (SelfTest.window.firstResponder as? NSText)?.insertText("a")
            await SelfTest.pause(300)
            let written = UIAutomation.searchText
            SelfTest.escape()
            await SelfTest.pause(150)
            SelfTest.check("en el campo de Buscar borra lo escrito y no cierra la cola", written == "a" && UIAutomation.searchText.isEmpty && UIAutomation.isQueueVisible)
            SelfTest.escape()
            await SelfTest.pause(150)
            SelfTest.check("vacío, sale del campo", !UIAutomation.isSearchFieldFocused && UIAutomation.isQueueVisible)
            SelfTest.escape()
            await SelfTest.pause(150)
            SelfTest.check("y ya fuera, cierra la cola", !UIAutomation.isQueueVisible)
        } else {
            print("  (el campo de Buscar no ha tomado el foco: sin probar Escape en él)")
            UIAutomation.toggleQueue()
        }
        if let route, route != .search { UIAutomation.goBack() }
        await SelfTest.pause(500)
    }

    /// Lo que se ve a mitad de cada animación (en las capturas) y cómo acaba, también si se interrumpe.
    private static func animations() async {
        UIAutomation.disablesAnimations = false
        defer { UIAutomation.disablesAnimations = true }
        SelfTest.click(x: Bar.queue, y: Bar.y)
        SelfTest.check("con animación, la cola se abre", await becomes { UIAutomation.isQueueVisible })
        await SelfTest.pause(100)
        SelfTest.shot("animacion-cola-abriendo")
        await SelfTest.pause(700)
        SelfTest.shot("animacion-cola-abierta")
        model.actions.next?()
        await SelfTest.pause(100)
        SelfTest.shot("animacion-siguiente")
        await SelfTest.pause(900)
        SelfTest.shot("animacion-siguiente-final")
        SelfTest.click(x: Bar.lyrics, y: Bar.y)
        SelfTest.check("y pasa a la letra", await becomes { UIAutomation.isLyricsVisible && !UIAutomation.isQueueVisible })
        await SelfTest.pause(100)
        SelfTest.shot("animacion-cola-a-letra")
        await SelfTest.pause(700)
        // Abrir y cerrar sin dejar que acabe.
        for _ in 0..<5 {
            UIAutomation.toggleLyrics()
            await SelfTest.pause(60)
        }
        SelfTest.check("interrumpir la animación deja el panel como toca", !UIAutomation.isLyricsVisible)
        await SelfTest.pause(700)
        SelfTest.shot("animacion-paneles-cerrados")
        UIAutomation.toggleVolume()
        SelfTest.click(x: Bar.play, y: Bar.y)
        await SelfTest.pause(100)
        SelfTest.shot("animacion-volumen-y-pausa")
        await SelfTest.pause(600)
        SelfTest.shot("animacion-volumen-abierto")
        UIAutomation.toggleVolume()
        SelfTest.click(x: Bar.play, y: Bar.y)
        await SelfTest.pause(600)
        player.clear()
        await SelfTest.pause(700)
        SelfTest.click(x: 663, y: 304)
        await SelfTest.pause(100)
        SelfTest.shot("animacion-primera-cancion")
        await SelfTest.pause(700)
        SelfTest.check("la primera canción llena la cápsula", now?.trackIDs == ["track-42"])
        player.fillQueue(40)
    }

    /// Lo máximo que el hilo principal tarda en volver a atender, durante el segundo siguiente.
    private static func longestStall(after action: () -> Void) async -> Double {
        var last = ContinuousClock.now, longest = Duration.zero
        action()
        for _ in 0..<50 {
            await SelfTest.pause(20)
            longest = max(longest, ContinuousClock.now - last)
            last = .now
        }
        return longest / .milliseconds(1)
    }

    private static func becomes(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<40 where !condition() { await SelfTest.pause(25) }
        return condition()
    }

    /// Menú contextual de una fila y menú «Controles», elegidos desde código.
    private static func menus() async {
        let upcoming = model.queue.upcoming.count
        if let menu = contextMenu(x: 700, y: rowY(6)) {
            print("  menú contextual: \(menu.items.map { $0.isSeparatorItem ? "—" : $0.title })")
            menu.performActionForItem(at: 2)
            await SelfTest.pause(100)
            SelfTest.check("«Reproducir a continuación»", model.queue.upcoming.count == upcoming + 1 && model.queue.upcoming.first?.title == "Cassette")
            menu.performActionForItem(at: 3)
            await SelfTest.pause(100)
            SelfTest.check("«Añadir al final»", model.queue.upcoming.count == upcoming + 2 && model.queue.upcoming.last?.title == "Cassette")
        } else {
            print("  (el sistema no ha dado el menú contextual: sin probar)")
        }
        let controls = NSApp.mainMenu?.items.first { ["Controls", "Controles"].contains($0.title) }?.submenu
        controls?.update()
        let items = controls?.items.filter { !$0.isSeparatorItem } ?? []
        print("  menú Controles: \(items.map { "\($0.title) [\($0.keyEquivalentModifierMask.contains(.command) ? "⌘" : "")\($0.keyEquivalent.unicodeScalars.map { String($0.value, radix: 16) }.joined())] \($0.isEnabled ? "activa" : "inactiva")" })")
        SelfTest.check("el menú Controles tiene sus doce órdenes, la última la de favorito", items.count == 12 && ["Favorite", "Favorito", "Remove from Favorites", "Quitar de favoritos"].contains(items.last?.title))

        // Actúan sobre la ventana activa: con la app detrás, el sistema las tiene desactivadas.
        guard NSApp.isActive, SelfTest.window.isKeyWindow else {
            return print("  (app en segundo plano: sin elegir las órdenes del menú; su contenido lo cubren las pruebas de PrestoUI)")
        }
        /// Elige la orden que tenga ese atajo, como si se pulsara.
        func choose(_ key: Int, _ modifiers: NSEvent.ModifierFlags) async -> [String] {
            let before = player.log.count
            guard let controls, let index = controls.items.firstIndex(where: {
                $0.keyEquivalent == String(UnicodeScalar(key)!) && $0.keyEquivalentModifierMask.intersection([.command, .option, .shift, .control]) == modifiers
            }) else { return ["sin orden"] }
            controls.performActionForItem(at: index)
            await SelfTest.pause(150)
            return Array(player.log.dropFirst(before))
        }
        let position = now?.elapsed(at: .now) ?? 0
        _ = await choose(NSRightArrowFunctionKey, [.command, .option])
        let ahead = now?.elapsed(at: .now) ?? 0
        SelfTest.check("⌥⌘→ avanza diez segundos (\(Int(ahead - position)))", (9...12).contains(ahead - position))
        _ = await choose(NSLeftArrowFunctionKey, [.command, .option])
        SelfTest.check("⌥⌘← los retrocede", (now?.elapsed(at: .now) ?? 0) < ahead - 8)
        let title = now?.title
        _ = await choose(NSRightArrowFunctionKey, .command)
        SelfTest.check("⌘→ pasa a la siguiente", now?.title != title)
        let loud = await choose(NSUpArrowFunctionKey, [.command, .shift]), quiet = await choose(NSDownArrowFunctionKey, [.command, .shift])
        SelfTest.check("⇧⌘↑ y ⇧⌘↓ llevan el volumen a los extremos (\(loud), \(quiet))", loud == ["volume 1.0"] && quiet == ["volume 0.0"])
        model.volume = 0.6

        let sections = NSApp.mainMenu?.items.compactMap(\.submenu).first { $0.items.contains { $0.keyEquivalent == "3" && $0.keyEquivalentModifierMask.contains(.option) } }
        sections?.update()
        for (key, modifiers, route) in [("3", NSEvent.ModifierFlags.option, Route.radio), ("4", .control, .librarySongs), ("1", .option, .home)] {
            if let sections, let index = sections.items.firstIndex(where: { $0.keyEquivalent == key && $0.keyEquivalentModifierMask.contains(modifiers) }) { sections.performActionForItem(at: index) }
            await SelfTest.pause(300)
            SelfTest.check("el atajo de sección \(modifiers == .option ? "⌥" : "⌃")⌘\(key) va a la suya", UIAutomation.currentRoute == route)
        }
    }

    private static func hoverButtons() async {
        // Todo se pinta con el ratón encima: los botones que solo salen entonces están a la vista.
        UIAutomation.simulatesHover = true
        SelfTest.openSection(row: 3)
        await SelfTest.pause(900)
        SelfTest.shot("tarjeta-con-raton")
        SelfTest.click(x: 268, y: 304)
        await SelfTest.pause(600)
        SelfTest.check("el botón de una emisora la reproduce sin entrar en ella", now?.id == "station-0" && now?.isLive == true && SelfTest.last("page.paint")?.detail.hasPrefix("radio") == true)
        SelfTest.shot("emisora")
        SelfTest.click(x: Bar.next, y: Bar.y)
        await SelfTest.pause(100)
        SelfTest.check("en directo no hay siguiente", now?.id == "station-0")

        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(600)
        SelfTest.click(x: 270, y: rowY(3))
        await SelfTest.pause(600)
        SelfTest.check("el botón de una fila la reproduce", now?.trackIDs == ["track-44"] && now?.isPlaying == true)
        let entry = now?.id
        SelfTest.click(x: 270, y: rowY(3))
        await SelfTest.pause(100)
        SelfTest.check("y en la que suena, la pausa al momento sin volver a empezar", now?.id == entry && now?.isPlaying == false)
        UIAutomation.toggleQueue()
        await SelfTest.pause(300)
        SelfTest.shot("cola-con-raton")
        let removed = model.queue.upcoming[1].id
        if let menu = contextMenu(x: 1150, y: queueY(2)), let index = menu.items.lastIndex(where: { !$0.isSeparatorItem }) {
            print("  menú de una entrada de la cola: \(menu.items.map(\.title))")
            menu.performActionForItem(at: index)
            await SelfTest.pause(100)
            SelfTest.check("el menú de una entrada de la cola la quita al momento, sin reproducir nada", player.log.last == "remove \(removed)" && now?.id == entry)
        } else {
            print("  (el sistema no ha dado el menú de la cola: sin probar)")
        }
        UIAutomation.toggleQueue()
        UIAutomation.simulatesHover = false
        UIAutomation.select(section: .home)
        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(600)
        SelfTest.click(x: 663, y: 304)
        await SelfTest.pause(600)
    }

    private static func timings() async {
        let first = Metrics.recent.last?.id ?? 0
        let start = cpuSeconds()
        for _ in 0..<12 {
            model.actions.next?()
            await SelfTest.pause(500)
        }
        print("  procesador por cambio de canción (con clic, carga y comienzo): \(format((cpuSeconds() - start) / 12 * 1000)) ms")
        let times = Metrics.recent.filter { $0.id > first && $0.name == "player.paint" }.map(\.milliseconds).sorted()
        guard !times.isEmpty else { return SelfTest.check("hay medidas player.paint", false) }
        print("  repintar al cambiar de canción (\(times.count) veces): mediana \(format(times[times.count / 2])) ms, máximo \(format(times.last!)) ms")
    }

    /// Lo que gasta la app sin que nadie la toque.
    private static func idleCost() async {
        SelfTest.click(x: 663, y: 304)
        await SelfTest.pause(1500)
        for (name, isVisible, isPlaying) in [("sonando y a la vista", true, true), ("sonando y oculta", false, true), ("en pausa", true, false)] {
            UIAutomation.isWindowVisible = isVisible
            if now?.isPlaying != isPlaying { model.actions.togglePlayPause?() }
            await SelfTest.pause(500)
            BodyCount.reset()
            let start = cpuSeconds()
            await SelfTest.pause(5000)
            print("  procesador \(name): \(format((cpuSeconds() - start) / 5 * 1000)) ms por segundo\(BodyCount.isEnabled ? ", repintados \(BodyCount.counts)" : "")")
            if BodyCount.isEnabled {
                let ticks = BodyCount.counts["PlaybackLine"] ?? 0
                SelfTest.check(name, BodyCount.counts.count <= 1 && (isVisible && isPlaying ? (9...11).contains(ticks) : ticks == 0))
            }
        }
    }

    // MARK: Ayudas

    private static func reportBodies(_ action: String) {
        guard BodyCount.isEnabled else { return }
        print("  body evaluados al \(action): \(BodyCount.counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
    }

    private static func format(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    private static func views(named name: String) -> [NSView] {
        func all(_ view: NSView) -> [NSView] { (String(describing: type(of: view)) == name ? [view] : []) + view.subviews.flatMap(all) }
        return all(SelfTest.window.contentView!)
    }

    /// Filas del álbum en las que se ven las barritas de «sonando».
    private static var markedRows: [Int] {
        let height = SelfTest.window.contentView!.bounds.height
        return views(named: "EqualizerView").map { view in
            let frame = view.convert(view.bounds, to: nil)
            return Int(((height - frame.midY - rowY(1)) / 46).rounded()) + 1
        }
    }

    private static func chooseQueueRow(_ row: Int) {
        guard let table = SelfTest.tables.last else { return SelfTest.check("se encuentra la lista de la cola", false) }
        SelfTest.window.makeFirstResponder(table)
        table.selectRowIndexes([row], byExtendingSelection: false)
    }

    private static func drag(from start: CGPoint, to end: CGPoint, hold: Int = 60, before: () -> Void) async {
        SelfTest.mouse(.leftMouseDown, start.x, start.y)
        for step in 1...12 {
            await SelfTest.pause(12)
            let part = CGFloat(step) / 12
            SelfTest.mouse(.leftMouseDragged, start.x + (end.x - start.x) * part, start.y + (end.y - start.y) * part)
        }
        await SelfTest.pause(hold)
        before()
        SelfTest.mouse(.leftMouseUp, end.x, end.y)
        await SelfTest.pause(100)
    }

    private static func contextMenu(x: CGFloat, y: CGFloat) -> NSMenu? {
        guard let content = SelfTest.window.contentView, let event = NSEvent.mouseEvent(
            with: .rightMouseDown, location: CGPoint(x: x, y: content.bounds.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: SelfTest.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ) else { return nil }
        var view = content.hitTest(event.locationInWindow)
        while let current = view {
            if let menu = current.menu(for: event), menu.items.count > 1 {
                menu.update()
                return menu
            }
            view = current.superview
        }
        return nil
    }

    private static func scrollQueue() async {
        func scrolls(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
        guard let scroll = scrolls(SelfTest.window.contentView!).first(where: { abs($0.frame.width - 270) < 2 }) else { return SelfTest.check("se encuentra la lista de la cola", false) }
        let height = scroll.documentView?.frame.height ?? 0
        var times: [Double] = []
        for y in stride(from: 0, to: height - scroll.frame.height, by: 200) {
            let start = ContinuousClock.now
            scroll.contentView.scroll(to: CGPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            SelfTest.window.layoutIfNeeded()
            SelfTest.window.displayIfNeeded()
            CATransaction.flush()
            times.append((ContinuousClock.now - start) / .milliseconds(1))
            await SelfTest.pause(2)
        }
        times.sort()
        print("  scroll de la cola (\(Int(height)) pt): mediana \(format(times[times.count / 2])) ms, p95 \(format(times[times.count * 95 / 100])) ms, máximo \(format(times.last!)) ms")
    }
}
