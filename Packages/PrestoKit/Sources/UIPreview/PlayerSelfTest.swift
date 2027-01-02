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

    /// Centros de los botones de la barra, que se centra en la página: con la cola o la letra abiertas, la mitad
    /// del panel más a la izquierda.
    @MainActor enum Bar {
        static let y: CGFloat = 780
        static let lineY: CGFloat = 799
        static var shift: CGFloat { UIAutomation.isQueueVisible || UIAutomation.isLyricsVisible ? -135 : 0 }
        static var shuffle: CGFloat { 459 + shift }
        static var previous: CGFloat { 493 + shift }
        static var play: CGFloat { 527 + shift }
        static var next: CGFloat { 561 + shift }
        static var repeatMode: CGFloat { 595 + shift }
        static var artwork: CGFloat { 639 + shift }
        static var lyrics: CGFloat { 1033 + shift }
        static var queue: CGFloat { 1069 + shift }
        static var volume: CGFloat { 1105 + shift }
        static var line: ClosedRange<CGFloat> { (622 + shift)...(1006 + shift) }
    }

    private static func rowY(_ number: Int) -> CGFloat { 372 + CGFloat(number - 1) * 46 }
    private static func queueY(_ position: Int) -> CGFloat { 166 + CGFloat(position - 1) * 50 }

    static func run() async {
        print("\nReproductor:")
        print("  el sistema dice que la ventana \(UIAutomation.isWindowVisible ? "se ve" : "no se ve")")
        UIAutomation.isWindowVisible = true
        UIAutomation.isAppActive = true
        // Los clics van a la posición final de cada botón: las animaciones se miran aparte.
        UIAutomation.disablesAnimations = true
        defer { UIAutomation.disablesAnimations = false }
        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(900)
        await empty()
        await rows()
        await longWait()
        await transport()
        await scrubbing()
        await scrubbingAcrossSongs()
        await songsEnd()
        await queue()
        await preloading()
        await panelFlips()
        await volume()
        await animations()
        await equalizer()
        await menus()
        await escape()
        await hoverButtons()
        await timings()
        await idleCost()
        UIAutomation.isWindowVisible = false
        UIAutomation.isAppActive = nil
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
        return SelfTest.window.contentView!.descendants(of: NSSplitView.self).contains { split in
            guard let panel = split.arrangedSubviews.last, panel !== split.arrangedSubviews.first else { return false }
            return !panel.isHidden && abs(panel.frame.width - 270) < 1
        }
    }

    // MARK: Pasos

    /// Con cualquier panel abierto y en la ventana más pequeña, la barra está entera, centrada en la página y sin
    /// pasar por encima del panel.
    static func narrowWindows() async {
        print("\nBarra en ventanas pequeñas:")
        for width in [760, 900, 1326] {
            SelfTest.window.setContentSize(CGSize(width: width, height: width == 1326 ? 826 : 480))
            await SelfTest.pause(700)
            let closed = SelfTest.playerControls()
            SelfTest.check("a \(width) puntos la barra tiene sus diez botones (\(closed.count))", closed.count == 10)
            print("  \(closed.map { "\(Int($0.minX))–\(Int($0.maxX))" }.joined(separator: " "))")
            for (name, toggle) in [("la cola", UIAutomation.toggleQueue), ("la letra", UIAutomation.toggleLyrics)] {
                toggle()
                // Donde no caben la barra lateral y el panel, la barra se pliega.
                let left: CGFloat = width < 987 ? 0 : 237
                let page = CGRect(x: left, y: 0, width: CGFloat(width) - 270 - left, height: 826)
                func isInPage(_ frames: [CGRect]) -> Bool {
                    frames.count == 10 && frames.allSatisfy { page.contains($0) && $0.width >= 20 && $0.height >= 20 } && abs((frames.first!.minX + frames.last!.maxX) / 2 - page.midX) < 8
                }
                let isPlaced = await settles { isInPage(SelfTest.playerControls(from: left)) }
                SelfTest.check("a \(width) con \(name), la barra entera y centrada en la página, sin pisar el panel \(isPlaced ? "" : "\(SelfTest.playerControls(from: 0))")", isPlaced)
                SelfTest.shot("barra-\(width)-\(name == "la cola" ? "cola" : "letra")")
                toggle()
                let isBack = await settles { SelfTest.playerControls() == closed && isSidebarShown }
                SelfTest.check("y al cerrarla, donde estaba", isBack && !closed.isEmpty)
            }
            // Con la barra lateral oculta, la barra se centra en la ventana.
            // Before, it is not an order yet, and the sidebar comes back.
            _ = await settles { !UIAutomation.isSidebarMoving }
            sidebar()?.toggleSidebar(nil)
            func isCentered(_ frames: [CGRect]) -> Bool { frames.count == 10 && abs((frames.first!.minX + frames.last!.maxX) / 2 - CGFloat(width) / 2) < 8 }
            let centered = await settles { isCentered(SelfTest.playerControls(from: 0)) && !isSidebarShown }
            SelfTest.check("a \(width) sin barra lateral queda centrada en la ventana", centered)
            SelfTest.shot("barra-\(width)-sin-lateral")
            sidebar()?.toggleSidebar(nil)
            let returned = await settles { SelfTest.playerControls() == closed && isSidebarShown }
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
        SelfTest.click(x: 1015, y: Bar.y)
        await SelfTest.pause(100)
        SelfTest.check("vacío: el volumen sí se puede cambiar (\(format(model.volume ?? -1)))", (model.volume ?? 1) < 0.4 && player.log.last?.hasPrefix("volume") == true)
        model.volume = 0.6
        SelfTest.click(x: Bar.volume, y: Bar.y)
        await SelfTest.pause(100)
        // Se acaba la música con un panel abierto: se queda, se puede cerrar y ya no se vuelve a abrir.
        for isLyrics in [true, false] {
            func isOpen() -> Bool { isLyrics ? UIAutomation.isLyricsVisible : UIAutomation.isQueueVisible }
            func click() { SelfTest.click(x: isLyrics ? Bar.lyrics : Bar.queue, y: Bar.y) }
            model.nowPlaying = NowPlaying(id: "suelta", title: "Suelta", artist: "A", isPlaying: true, duration: 100)
            await SelfTest.pause(100)
            click()
            await SelfTest.pause(200)
            let wasOpen = isOpen()
            player.clear()
            await SelfTest.pause(200)
            let stays = isOpen()
            SelfTest.shot(isLyrics ? "letra-sin-cancion" : "cola-sin-cancion")
            click()
            await SelfTest.pause(200)
            let closes = !isOpen()
            click()
            await SelfTest.pause(100)
            SelfTest.check("al acabarse la música, el panel de \(isLyrics ? "la letra" : "la cola") se queda, se cierra y no se reabre", wasOpen && stays && closes && !isOpen())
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

        SelfTest.click(x: 693, y: 304)
        await SelfTest.pause(60)
        SelfTest.check("el botón Play del álbum empieza por la primera", now?.trackIDs == ["track-42"] && markedRows.contains(1))
        SelfTest.check("y deja el resto en la cola", model.queue.upcoming.count == 12)
        await checkOnlyMarked(1)
        SelfTest.click(x: 598, y: 304)
        await SelfTest.pause(60)
        SelfTest.check("el botón aleatorio del álbum reproduce barajado", now?.isShuffled == true && model.queue.upcoming.count == 12)
        SelfTest.click(x: 693, y: 304)
        await SelfTest.pause(600)
    }

    /// Con las animaciones puestas, que es como se iba quedando el indicador con la canción ya sonando.
    private static func longWait() async {
        UIAutomation.disablesAnimations = false
        let usual = player.loadTime
        defer {
            UIAutomation.disablesAnimations = true
            player.loadTime = usual
        }
        func spins() -> Bool { !SelfTest.window.contentView!.descendants(of: NSProgressIndicator.self).filter { !$0.isHiddenOrHasHiddenAncestor && $0.isIndeterminate }.isEmpty }
        player.loadTime = .seconds(600)
        model.actions.next?()
        await SelfTest.pause(700)
        SelfTest.check("recién pulsada: la canción nueva, sin señal de carga y con la posición quieta", now?.isLoading == true && !spins() && now?.elapsed(at: .now) == 0)
        SelfTest.shot("carga-1-recien-pulsada")
        SelfTest.check("si se alarga, sale la señal", await settles { spins() })
        await SelfTest.pause(500)
        SelfTest.check("y la posición sigue quieta", now?.elapsed(at: .now) == 0)
        SelfTest.shot("carga-2-espera-larga")
        model.nowPlaying?.positionDate = .now
        model.nowPlaying?.isLoading = false
        await SelfTest.pause(60)
        SelfTest.check("en cuanto suena, se va", !spins())
        await SelfTest.pause(600)
        SelfTest.shot("carga-3-sonando")
        player.loadTime = usual
        // Deja puesta la primera del álbum, como estaba.
        SelfTest.click(x: 693, y: 304)
        await SelfTest.pause(600)
    }

    private static func transport() async {
        BodyCount.reset()
        let mark = SelfTest.metricsMark
        SelfTest.click(x: Bar.next, y: Bar.y)
        await SelfTest.pause(60)
        SelfTest.check("siguiente", now?.trackIDs == ["track-43"] && markedRows.contains(2))
        await SelfTest.pause(600)
        reportBodies("cambiar de canción")
        SelfTest.check("tras «siguiente» solo queda marcada la nueva (\(markedRows))", markedRows == [2])
        if BodyCount.isEnabled {
            let counts = BodyCount.counts
            SelfTest.check("cambiar de canción no repinta la página ni las filas", ["PageView", "DetailPage", "TrackRowView", "TrackRowContent"].allSatisfy { counts[$0] == nil })
            // La que deja de sonar, la que carga y esta misma al empezar a sonar. Muy de vez en cuando, una más.
            SelfTest.check("solo cambian los iconos de dos filas (\(counts["TrackLeadingCell"] ?? 0) evaluaciones)", (3...4).contains(counts["TrackLeadingCell"] ?? 0))
        }
        SelfTest.check("ni hay page.paint nuevos", !SelfTest.hasPainted(since: mark))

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
        var modes: [NowPlaying.RepeatDisplay?] = []
        for _ in 0..<3 {
            SelfTest.click(x: Bar.repeatMode, y: Bar.y)
            await SelfTest.pause(80)
            modes.append(now?.repeatMode)
        }
        SelfTest.check("aleatorio", now?.isShuffled == true)
        SelfTest.check("repetir: todo, una, apagado", modes == [.all, .one, .off])
    }

    private static var seeks: [String] { player.log.filter { $0.hasPrefix("seek") } }

    /// Canciones que se acaban solas, con siguiente y sin ella. Las duraciones no son redondas: con
    /// una de cada dos, el progreso se quedaba dando vueltas en el último instante.
    private static func songsEnd() async {
        await SelfTest.whileAlive("canciones que se acaban") {
            for index in 0..<8 {
                let isLast = index == 7
                player.fillQueue(isLast ? 0 : 3)
                if now == nil { return SelfTest.check("hay una canción que acabar", false) }
                let first = now?.id
                let duration = 100.137 + Double(index) * 0.371
                model.nowPlaying?.duration = duration
                model.nowPlaying?.position = duration - 0.9
                model.nowPlaying?.positionDate = .now
                model.actions.seek?(0.99)
                await SelfTest.pause(2100)
                if isLast {
                    SelfTest.check("la última se acaba y no queda nada sonando", now == nil)
                } else if now?.id == first {
                    SelfTest.check("al acabarse una canción empieza la siguiente", false)
                }
            }
            BodyCount.reset()
            let start = cpuSeconds()
            await SelfTest.pause(2000)
            print("  procesador tras acabarse la música: \(format((cpuSeconds() - start) / 2 * 1000)) ms por segundo")
            SelfTest.check("y la app se queda en reposo", BodyCount.counts.values.reduce(0, +) == 0)
        }
        SelfTest.click(x: 693, y: 304)
        await SelfTest.pause(600)
    }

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

    /// La canción cambia sola con el botón del ratón aún pulsado: al soltar no debe saltar la nueva.
    private static func scrubbingAcrossSongs() async {
        let width = Bar.line.upperBound - Bar.line.lowerBound
        let count = seeks.count
        await drag(from: CGPoint(x: Bar.line.lowerBound + width * 0.25, y: Bar.lineY), to: CGPoint(x: Bar.line.lowerBound + width * 0.75, y: Bar.lineY), after: 200) {
            model.actions.next?()
        }
        SelfTest.check("si la canción cambia mientras se arrastra, al soltar no se salta (\(format(now?.elapsed(at: .now) ?? -1)) s)", seeks.count == count && (now?.elapsed(at: .now) ?? 99) < 2)
        await SelfTest.pause(500)
        await drag(from: CGPoint(x: Bar.line.lowerBound + width * 0.1, y: Bar.lineY), to: CGPoint(x: Bar.line.lowerBound + width * 0.5, y: Bar.lineY)) {}
        SelfTest.check("y el siguiente arrastre vuelve a funcionar", seeks.count == count + 1)
        await SelfTest.pause(300)
    }

    /// Lo que recibe VoiceOver. La app se pregunta a sí misma por el mismo camino que usa él: ni hace
    /// falta permiso ni se enciende. Va aparte y al final de todo: desde que alguien pide el árbol,
    /// SwiftUI lo mantiene al día, y las medidas y los repintados de lo que venga después son otros.
    static func accessibility() async {
        UIAutomation.isWindowVisible = true
        UIAutomation.isAppActive = true
        defer {
            UIAutomation.isWindowVisible = false
            UIAutomation.isAppActive = nil
        }
        if now?.isPlaying == true { model.actions.togglePlayPause?() }
        model.nowPlaying?.position = 60
        let app = AXUIElementCreateApplication(getpid())
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        defer { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        // El árbol se construye la primera vez que alguien lo pide.
        var bar = elements(in: app)
        for _ in 0..<20 where !bar.contains(where: { $0.role == "AXSlider" }) {
            await SelfTest.pause(250)
            bar = elements(in: app)
        }
        print("  elementos de accesibilidad: \(bar.count)")
        let song = bar.first { $0.label.hasPrefix((now?.title ?? "-") + ", ") && $0.role != "AXButton" }
        SelfTest.check("VoiceOver: la canción de la cápsula es un texto (\(song?.role ?? "no está"): \(song?.label ?? "-"))", song?.role == "AXStaticText")
        // Dentro de la cápsula: la fila que haya debajo del ratón también enseña el suyo.
        let capsule = bar.first { $0.role == "AXGroup" && ["Controls", "Controles"].contains($0.label) }
        let more = (capsule.map { elements(in: $0.element) } ?? []).filter { ["More", "Más"].contains($0.label) }
        var isEnabled: CFTypeRef?
        if let first = more.first { AXUIElementCopyAttributeValue(first.element, kAXEnabledAttribute as CFString, &isEnabled) }
        SelfTest.check("VoiceOver: el «…» de la cápsula es un menú y está activo (\(more.map(\.role)))", more.count == 1 && ["AXMenuButton", "AXPopUpButton"].contains(more[0].role) && isEnabled as? Bool == true)
        guard let slider = bar.first(where: { $0.role == "AXSlider" && $0.label == UIAutomation.playbackPositionLabel }) else {
            return SelfTest.check("VoiceOver: se encuentra la posición", false)
        }
        // De 5 en 5 las normales y más cuanto más largas, hasta el minuto: aquí puede sonar cualquiera.
        let duration = now?.duration ?? 0, step = [5.0, 10, 15, 30].first { $0 * 60 >= duration } ?? 60
        AXUIElementPerformAction(slider.element, "AXIncrement" as CFString)
        await SelfTest.pause(300)
        let after = now?.position ?? 0
        for _ in 0..<2 {
            AXUIElementPerformAction(slider.element, "AXDecrement" as CFString)
            await SelfTest.pause(300)
        }
        let before = now?.position ?? 0
        SelfTest.check("VoiceOver: cada paso son \(Int(step)) segundos (60 → \(format(after)) → \(format(before)))", abs(after - 60 - step) < 0.01 && abs(before - 60 + step) < 0.01)
    }

    private static func queue() async {
        player.fillQueue(2000)
        await SelfTest.pause(300)
        let memory = MemoryProbe.footprintMB()
        let mark = SelfTest.metricsMark
        BodyCount.reset()
        SelfTest.click(x: Bar.queue, y: Bar.y)
        await SelfTest.pause(100)
        SelfTest.check("el botón abre la cola", UIAutomation.isQueueVisible)
        reportBodies("abrir la cola")
        SelfTest.check("abrirla no vuelve a cargar la página", !SelfTest.hasPainted(since: mark))
        SelfTest.checkFewBodies("DetailPage", atMost: 0, "abrir la cola no repinta la página")
        await SelfTest.pause(1200)
        print("  memoria: \(format(memory)) MB antes de abrir la cola de 2.000, \(format(MemoryProbe.footprintMB())) MB con ella abierta")
        SelfTest.shot("cola")

        // Saltar a la tercera.
        guard var target = model.queue.upcoming.dropFirst(2).first else { return SelfTest.check("hay una tercera en la cola (\(model.queue.upcoming.count) pendientes)", false) }
        SelfTest.click(x: 1150, y: queueY(3))
        SelfTest.click(x: 1150, y: queueY(3), count: 2)
        await SelfTest.pause(300)
        SelfTest.check("doble clic salta a la entrada", now?.id == target.id && model.queue.upcoming.count == 1997)
        guard let next = model.queue.upcoming.first else { return SelfTest.check("quedan entradas tras saltar (\(model.queue.upcoming.count) pendientes)", false) }
        target = next
        SelfTest.shot("cola-tras-saltar")

        // La lista sigue empezando por lo siguiente: el primer puesto es el nuevo primero.
        // Una lista del sistema no elige con el clic si la ventana no está activa, y activarla le
        // quitaría el teclado al usuario: se elige la fila por la propia lista.
        chooseQueueRow(model.queue.history.count + 1)
        await SelfTest.pause(100)
        SelfTest.key("\u{7F}", code: 51)
        await SelfTest.pause(200)
        SelfTest.check("clic y Suprimir quitan la primera", player.log.last == "remove \(target.id)" && model.queue.upcoming.count == 1996)
        guard let following = model.queue.upcoming.first else { return SelfTest.check("queda otra que quitar (\(model.queue.upcoming.count) pendientes)", false) }
        SelfTest.key("\u{7F}", code: 51)
        await SelfTest.pause(200)
        SelfTest.check("y otra vez Suprimir, la siguiente", player.log.last == "remove \(following.id)" && model.queue.upcoming.count == 1995)
        // ⌥↓ la baja un puesto y la deja elegida: ⌥↑ la devuelve al suyo.
        guard model.queue.upcoming.count > 1 else { return SelfTest.check("quedan dos que ordenar (\(model.queue.upcoming.count) pendientes)", false) }
        let moved = model.queue.upcoming[0], other = model.queue.upcoming[1]
        SelfTest.type("\u{F701}", code: 125, modifiers: .option)
        await SelfTest.pause(300)
        SelfTest.check("⌥↓ baja un puesto la elegida", player.log.last?.hasPrefix("move \(moved.id)") == true && model.queue.upcoming.prefix(2).map(\.id) == [other.id, moved.id])
        SelfTest.type("\u{F700}", code: 126, modifiers: .option)
        await SelfTest.pause(300)
        SelfTest.check("y ⌥↑ la sube, sin tocar el volumen ni la canción", model.queue.upcoming.first?.id == moved.id && player.log.last?.hasPrefix("move \(moved.id)") == true)
        guard let chosen = model.queue.upcoming.first else { return SelfTest.check("queda una que reproducir (\(model.queue.upcoming.count) pendientes)", false) }
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(300)
        SelfTest.check("Intro la reproduce", now?.id == chosen.id)
        SelfTest.shot("cola-tras-quitar")
        SelfTest.escape()
        await SelfTest.pause(200)
        SelfTest.check("con el foco en la cola, Escape la cierra", !UIAutomation.isQueueVisible)
        if !UIAutomation.isQueueVisible { UIAutomation.toggleQueue() }
        await SelfTest.pause(200)

        await followingTheSong()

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

        // El infinito: seguir con música parecida al acabarse la cola. Se queda encendido.
        for isOn in [true, false] {
            SelfTest.click(x: 1190, y: 72)
            await SelfTest.pause(200)
            SelfTest.check("reproducción automática \(isOn ? "encendida" : "apagada")", player.log.last == "autoplay \(isOn)" && model.isAutoplayOn == isOn && UIAutomation.isQueueVisible)
            if isOn { SelfTest.shot("cola-reproduccion-automatica") }
        }
        SelfTest.click(x: 1295, y: 112)
        await SelfTest.pause(200)
        SelfTest.check("vaciar", player.log.last == "clear" && model.queue.upcoming.isEmpty && now != nil)
        SelfTest.shot("cola-vacia")
        SelfTest.click(x: Bar.queue, y: Bar.y)
        await SelfTest.pause(200)
        SelfTest.check("el botón cierra la cola", !UIAutomation.isQueueVisible)
        await SelfTest.pause(500)
        await shortQueue()
        player.fillQueue(40)
    }

    /// Una cola corta cabe entera en esta ventana, con su historial. Aun así se abre por lo siguiente.
    private static func shortQueue() async {
        player.fillQueue(5)
        await SelfTest.pause(200)
        UIAutomation.toggleQueue()
        await SelfTest.pause(700)
        guard let table = SelfTest.tables.last, let list = table.enclosingScrollView else { return SelfTest.check("se encuentra la lista de la cola corta", false) }
        func top() -> Int { table.row(at: CGPoint(x: 100, y: list.contentView.bounds.minY + list.contentView.contentInsets.top + 25)) - model.queue.history.count - 1 }
        SelfTest.check("con una cola corta también se abre por lo siguiente (historial \(model.queue.history.count), puesto \(top()))", !model.queue.history.isEmpty && top() == 0)
        SelfTest.shot("cola-corta")
        model.actions.next?()
        await SelfTest.pause(700)
        SelfTest.check("y al avanzar la sigue (\(top()))", model.queue.upcoming.count == 4 && top() == 0)
        UIAutomation.toggleQueue()
        await SelfTest.pause(500)
    }

    /// Al avanzar la canción el historial crece por arriba: la lista tiene que moverse para seguir
    /// enseñando lo mismo.
    private static func followingTheSong() async {
        guard let table = SelfTest.tables.last, let list = table.enclosingScrollView else { return SelfTest.check("se encuentra la lista de la cola", false) }
        /// Primera entrada pendiente a la vista: 0 es la siguiente. Negativo si es el historial o su título.
        func top() -> Int {
            let clip = list.contentView
            return table.row(at: CGPoint(x: 100, y: clip.bounds.minY + clip.contentInsets.top + 25)) - model.queue.history.count - 1
        }
        model.actions.next?()
        await SelfTest.pause(300)
        let first = top()
        model.actions.next?()
        await SelfTest.pause(300)
        SelfTest.check("al avanzar, la cola sigue empezando por lo siguiente (\(first), \(top()))", first == 0 && top() == 0)
        // Mirando más abajo se queda lo que se estaba mirando, que ahora está un puesto más cerca.
        let clip = list.contentView
        clip.scroll(to: CGPoint(x: 0, y: clip.bounds.minY + 500))
        list.reflectScrolledClipView(clip)
        await SelfTest.pause(200)
        guard let reading = model.queue.upcoming.dropFirst(max(0, top())).first?.id else { return SelfTest.check("hay algo que mirar más abajo (\(model.queue.upcoming.count) pendientes)", false) }
        model.actions.next?()
        await SelfTest.pause(300)
        SelfTest.check("y si se mira más abajo, no se mueve de lo que se estaba mirando (puesto \(top()))", top() == 9 && model.queue.upcoming.dropFirst(9).first?.id == reading)
        UIAutomation.toggleQueue()
        await SelfTest.pause(150)
        // Cerrada, la lista se conserva: cambiarla entera entonces también cuenta para el aviso de reentrada.
        player.fillQueue(1990)
        await SelfTest.pause(150)
        UIAutomation.toggleQueue()
        // Con el Mac ocupado, la tabla recoloca las filas después del salto y se corrige un poco más tarde.
        SelfTest.check("al volver a abrirla empieza por lo siguiente", await settles { top() == 0 })
        // El aviso de reentrada solo salía en parte de las barajadas: hacen falta varias.
        for _ in 0..<20 {
            model.actions.toggleShuffle?()
            await SelfTest.pause(120)
        }
        model.actions.next?()
        await SelfTest.pause(300)
        SelfTest.check("barajada, también empieza por lo siguiente y la sigue (\(top()))", top() == 0)
        await resizing(top)
    }

    /// Con el ratón parado en su botón, la cola se crea antes de abrirla, sin sitio todavía: al abrirla va a lo siguiente igual.
    private static func preloading() async {
        if UIAutomation.isQueueVisible { UIAutomation.toggleQueue() }
        player.fillQueue(60)
        for _ in 0..<5 { model.actions.next?() }
        UIAutomation.forgetQueue()
        await SelfTest.pause(400)
        let before = SelfTest.tables.count
        UIAutomation.hoverQueueButton(true)
        await SelfTest.pause(400)
        let loaded = SelfTest.tables.count
        UIAutomation.toggleQueue()
        func top() -> Int? {
            guard let table = SelfTest.tables.last, let clip = table.enclosingScrollView?.contentView else { return nil }
            return table.row(at: CGPoint(x: 100, y: clip.bounds.minY + clip.contentInsets.top + 25)) - model.queue.history.count - 1
        }
        let opens = await settles { top() == 0 }
        SelfTest.check("la cola creada antes de pulsar también se abre por lo siguiente (listas \(before), \(loaded) y \(SelfTest.tables.count), historial \(model.queue.history.count), puesto \(top() ?? -99))", opens && model.queue.history.count >= 5)
        UIAutomation.hoverQueueButton(false)
        UIAutomation.toggleQueue()
        await SelfTest.pause(200)
    }

    /// Al cambiar el tamaño del texto crecen las filas, también las del historial que quedan por encima.
    private static func resizing(_ top: () -> Int) async {
        for percent in [200, 125, 100] {
            UIAutomation.textSize = percent
            await SelfTest.pause(500)
            // With a busy Mac the table places its rows again after the jump, and it is corrected a little later.
            let follows = await settles { top() == 0 }
            model.actions.next?()
            await SelfTest.pause(500)
            let goesOn = await settles { top() == 0 }
            SelfTest.check("con el texto al \(percent) % a media escucha, la cola sigue por lo siguiente (\(follows), \(top()))", follows && goesOn)
        }
    }

    private static func volume() async {
        SelfTest.click(x: Bar.volume, y: Bar.y)
        await SelfTest.pause(200)
        SelfTest.shot("volumen")
        // El deslizador ocupa los 92 puntos a la izquierda del altavoz.
        SelfTest.click(x: 1015, y: Bar.y)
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
            _ = await settles { UIAutomation.isSearchPanelShown }
            let written = UIAutomation.searchText, hadSuggestions = UIAutomation.isSearchPanelShown
            SelfTest.escape()
            await SelfTest.pause(150)
            SelfTest.check("with suggestions under the Search field it closes them, and what is written stays", written == "a" && hadSuggestions && !UIAutomation.isSearchPanelShown && UIAutomation.searchText == "a" && UIAutomation.isSearchFieldFocused && UIAutomation.isQueueVisible)
            SelfTest.escape()
            await SelfTest.pause(150)
            SelfTest.check("without them it clears what is written and does not close the queue", UIAutomation.searchText.isEmpty && UIAutomation.isSearchFieldFocused && UIAutomation.isQueueVisible)
            SelfTest.escape()
            await SelfTest.pause(150)
            SelfTest.check("vacío, sale del campo", !UIAutomation.isSearchFieldFocused && UIAutomation.isQueueVisible)
            SelfTest.escape()
            await SelfTest.pause(150)
            SelfTest.check("y ya fuera, cierra la cola", !UIAutomation.isQueueVisible)
        } else {
            SelfTest.skip("Escape en el campo de Buscar", "no ha tomado el foco")
        }
        // Left open, every later step would open and close it the other way round, and fail without a reason of its own.
        if UIAutomation.isQueueVisible { UIAutomation.toggleQueue() }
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
        let forced = player.lyrics.forced
        defer { player.lyrics.forced = forced }
        player.lyrics.forced = PreviewLyrics.Kind.none
        model.actions.next?()
        await SelfTest.pause(300)
        SelfTest.click(x: Bar.lyrics, y: Bar.y)
        await SelfTest.pause(300)
        SelfTest.check("con una canción sin letra, su botón no hace nada", !UIAutomation.isLyricsVisible && UIAutomation.isQueueVisible)
        SelfTest.shot("cancion-sin-letra")
        player.lyrics.forced = .word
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
        SelfTest.click(x: 693, y: 304)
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

    /// Las barras de «sonando» al pasar a segundo plano y al volver, al pausar y al ocultar la ventana.
    /// Lee la altura que da Core Animation en cada momento y, con `PRESTO_SELFTEST_SHOTS`, guarda una
    /// ráfaga de capturas de cada cambio.
    private static func equalizer() async {
        // Si la canción se acaba a mitad, la fila marcada es otra y estas barras ya no están.
        model.nowPlaying?.position = 0
        model.nowPlaying?.positionDate = .now
        model.actions.seek?(0)
        let song = now?.id
        guard now?.isPlaying == true, let view = views(named: "EqualizerView").first, let bars = view.layer?.sublayers else {
            return SelfTest.check("se encuentran las barras de «sonando»", false)
        }
        func height(_ bar: CALayer) -> CGFloat { (bar.presentation()?.value(forKeyPath: "transform.scale.y") as? CGFloat) ?? -1 }
        let rest = bars.map { $0.value(forKeyPath: "transform.scale.y") as? CGFloat ?? -1 }
        /// Alturas de las tres barras cada pocos milisegundos durante algo más de un segundo, desde que lo que se ve sigue la
        /// rampa, y si la rampa sale de donde iban las barras.
        func record(_ change: () -> Void) async -> (samples: [(time: Double, heights: [CGFloat])], joins: Bool) {
            func ramps() -> [CAKeyframeAnimation] { bars.compactMap { $0.animation(forKey: "ramp") as? CAKeyframeAnimation } }
            var before = (time: CACurrentMediaTime(), heights: bars.map(height))
            change()
            // SwiftUI lo aplica en la siguiente vuelta: hasta entonces siguen bailando.
            for _ in 0..<100 where ramps().count < bars.count {
                before = (CACurrentMediaTime(), bars.map(height))
                await SelfTest.pause(2)
            }
            let ramps = ramps(), start = CACurrentMediaTime()
            var samples = [(time: 0.0, heights: bars.map(height))]
            while CACurrentMediaTime() - start < 1.25 {
                await SelfTest.pause(12)
                samples.append((CACurrentMediaTime() - start, bars.map(height)))
            }
            guard ramps.count == bars.count else { return (samples, false) }
            /// Dónde pone la rampa a esa barra.
            func planned(_ bar: Int, at time: Double) -> CGFloat {
                let ramp = ramps[bar], values = ramp.values as? [CGFloat] ?? []
                let place = min(max((time - bars[bar].convertTime(ramp.beginTime, to: nil)) / ramp.duration, 0), 1) * Double(values.count - 1)
                let index = min(Int(place), values.count - 2)
                return values[index] + (values[index + 1] - values[index]) * (place - Double(index))
            }
            // La capa que se ve puede tardar un fotograma en coger la rampa: hasta entonces enseña el baile de antes, y pasar
            // de uno a otra parece un salto. Se quita lo leído hasta ahí, y un salto de verdad se busca en la unión.
            let late = samples.lastIndex { sample in sample.time < 0.1 && bars.indices.contains { abs(sample.heights[$0] - planned($0, at: start + sample.time)) > 0.002 } }
            let joins = bars.indices.allSatisfy { bar in
                let began = bars[bar].convertTime(ramps[bar].beginTime, to: nil)
                return abs(planned(bar, at: began) - before.heights[bar]) < 0.01 + 3.2 * abs(began - before.time)
            }
            return (Array(samples.dropFirst(late.map { $0 + 1 } ?? 0)), joins)
        }
        func speeds(_ samples: [(time: Double, heights: [CGFloat])], _ bar: Int) -> [CGFloat] {
            zip(samples, samples.dropFirst()).map { abs($1.heights[bar] - $0.heights[bar]) / max($1.time - $0.time, 0.012) }
        }
        let changes: [(String, () -> Void, () -> Void)] = [
            ("segundo plano", { UIAutomation.isAppActive = false }, { UIAutomation.isAppActive = true }),
            ("pausa", { model.actions.togglePlayPause?() }, { model.actions.togglePlayPause?() }),
        ]
        for (name, stop, resume) in changes {
            await SelfTest.pause(1500)
            let (braking, brakesFromDance) = await record(stop)
            let goesStraight = (0..<3).allSatisfy { bar in
                let distances = braking.map { abs($0.heights[bar] - rest[bar]) }
                return zip(distances, distances.dropFirst()).allSatisfy { $0 >= $1 - 0.002 } && distances.last! < 0.001
            }
            // Lo más deprisa que van bailando es 2,4 alturas por segundo.
            let brakes = brakesFromDance && goesStraight && (0..<3).allSatisfy { speeds(braking, $0).max()! < 3.2 }
            print("  frenado (\(name)), \(braking.count) lecturas: \(stride(from: 0, to: braking.count, by: max(braking.count / 10, 1)).map { braking[$0].heights.map { String(format: "%.2f", $0) }.joined(separator: "/") }.joined(separator: " "))")
            SelfTest.check("\(name): las barras frenan hasta su reposo sin saltos ni volver atrás, y ahí se quedan", brakes && bars.allSatisfy { ($0.animationKeys() ?? []).isEmpty })
            let (starting, startsFromRest) = await record(resume)
            print("  arranque (\(name)): \(stride(from: 0, to: starting.count, by: max(starting.count / 10, 1)).map { starting[$0].heights.map { String(format: "%.2f", $0) }.joined(separator: "/") }.joined(separator: " "))")
            let starts = (0..<3).allSatisfy { bar in
                let early = starting.filter { $0.time < 0.15 }.map { abs($0.heights[bar] - rest[bar]) }.max() ?? 0
                return early < 0.06 && speeds(starting, bar).max()! < 3.2 && speeds(starting, bar).max()! > 0.8
            }
            SelfTest.check("\(name): al volver arrancan despacio desde el reposo, sin saltos", startsFromRest && starts)
        }
        await burst("frenado") { UIAutomation.isAppActive = false }
        await burst("arranque") { UIAutomation.isAppActive = true }
        UIAutomation.isWindowVisible = false
        await SelfTest.pause(60)
        SelfTest.check("con la ventana oculta, las barras se paran ya y no queda ninguna animación", bars.allSatisfy { ($0.animationKeys() ?? []).isEmpty })
        UIAutomation.isWindowVisible = true
        await SelfTest.pause(100)
        SelfTest.check("la canción no ha cambiado mientras tanto", now?.id == song && view.window != nil)
        SelfTest.check("y al volver a verse se mueven", bars.allSatisfy { $0.animation(forKey: "dance") != nil })
    }

    private static func burst(_ name: String, _ change: () -> Void) async {
        guard SelfTest.savesShots else { return }
        await SelfTest.pause(1700)
        SelfTest.shot("barras-\(name)-00")
        change()
        let start = CACurrentMediaTime()
        for index in 1...14 {
            await SelfTest.pause(max(0, Int((start + Double(index) * 0.09 - CACurrentMediaTime()) * 1000)))
            SelfTest.shot("barras-\(name)-\(String(format: "%02d", index))")
        }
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
            func choose(_ titles: [String]) {
                if let index = menu.items.firstIndex(where: { titles.contains($0.title) }) { menu.performActionForItem(at: index) }
            }
            choose(["Play Next", "Reproducir a continuación"])
            await SelfTest.pause(100)
            SelfTest.check("«Reproducir a continuación»", model.queue.upcoming.count == upcoming + 1 && model.queue.upcoming.first?.title == "Cassette")
            choose(["Add to Queue", "Añadir a la cola"])
            await SelfTest.pause(100)
            SelfTest.check("«Añadir a la cola»", model.queue.upcoming.count == upcoming + 2 && model.queue.upcoming.last?.title == "Cassette")
        } else {
            SelfTest.skip("el menú contextual de la canción", "el sistema no lo ha dado")
        }
        let controls = controlsSubmenu
        let items = controlsMenu
        print("  menú Controles: \(items.map { "\($0.title) [\($0.keyEquivalentModifierMask.contains(.command) ? "⌘" : "")\($0.keyEquivalent.unicodeScalars.map { String($0.value, radix: 16) }.joined())] \($0.isEnabled ? "activa" : "inactiva")" })")
        SelfTest.check("el menú Controles tiene sus quince órdenes", items.count == 15)

        // Actúan sobre la ventana activa: con la app detrás, el sistema las tiene desactivadas.
        guard NSApp.isActive, SelfTest.window.isKeyWindow else {
            return SelfTest.skip("elegir las órdenes del menú (su contenido lo cubren las pruebas de PrestoUI)", "app en segundo plano")
        }
        /// Elige la orden que tenga ese atajo, como si se pulsara.
        func choose(_ key: Int, _ modifiers: NSEvent.ModifierFlags) async -> [String] {
            let before = player.log.count
            guard let controls else { return ["sin menú"] }
            controls.delegate?.menuNeedsUpdate?(controls)
            guard let index = controls.items.firstIndex(where: {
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
        if let sections { sections.delegate?.menuNeedsUpdate?(sections) }
        for (key, modifiers, route) in [("3", NSEvent.ModifierFlags.option, Route.radio), ("4", .control, .librarySongs), ("1", .option, .home)] {
            if let sections, let index = sections.items.firstIndex(where: { $0.keyEquivalent == key && $0.keyEquivalentModifierMask.contains(modifiers) }) { sections.performActionForItem(at: index) }
            await SelfTest.pause(300)
            SelfTest.check("el atajo de sección \(modifiers == .option ? "⌥" : "⌃")⌘\(key) va a la suya", UIAutomation.currentRoute == route)
        }
    }

    private static var controlsSubmenu: NSMenu? {
        NSApp.mainMenu?.items.first { ["Controls", "Controles"].contains($0.title) }?.submenu
    }

    static var controlsMenu: [NSMenuItem] {
        let controls = controlsSubmenu
        // Es lo que hace el sistema antes de abrir un menú o de buscar en él un atajo: con `update()`,
        // SwiftUI no pone al día sus órdenes y salen todas desactivadas.
        if let controls { controls.delegate?.menuNeedsUpdate?(controls) }
        return controls?.items.filter { !$0.isSeparatorItem } ?? []
    }

    private static func hoverButtons() async {
        // Todo se pinta con el ratón encima: los botones que solo salen entonces están a la vista.
        UIAutomation.simulatesHover = true
        SelfTest.openSection(row: 3)
        await SelfTest.pause(900)
        SelfTest.shot("tarjeta-con-raton")
        SelfTest.click(x: 298, y: 304)
        await SelfTest.pause(600)
        SelfTest.check("el botón de una emisora la reproduce sin entrar en ella", now?.id == "station-0" && now?.isLive == true && SelfTest.last("page.paint")?.detail.hasPrefix("radio") == true)
        SelfTest.shot("emisora")
        SelfTest.click(x: Bar.next, y: Bar.y)
        await SelfTest.pause(100)
        SelfTest.check("en directo no hay siguiente", now?.id == "station-0")

        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(600)
        SelfTest.click(x: 300, y: rowY(3))
        await SelfTest.pause(600)
        SelfTest.check("el botón de una fila la reproduce", now?.trackIDs == ["track-44"] && now?.isPlaying == true)
        let entry = now?.id
        SelfTest.click(x: 300, y: rowY(3))
        await SelfTest.pause(100)
        SelfTest.check("y en la que suena, la pausa al momento sin volver a empezar", now?.id == entry && now?.isPlaying == false)
        UIAutomation.toggleQueue()
        await SelfTest.pause(300)
        SelfTest.shot("cola-con-raton")
        guard let removed = model.queue.upcoming.dropFirst().first?.id else { return SelfTest.check("hay una segunda en la cola (\(model.queue.upcoming.count) pendientes)", false) }
        if let menu = contextMenu(x: 1150, y: queueY(2)), let index = menu.items.lastIndex(where: { !$0.isSeparatorItem }) {
            print("  menú de una entrada de la cola: \(menu.items.map(\.title))")
            menu.performActionForItem(at: index)
            await SelfTest.pause(100)
            SelfTest.check("el menú de una entrada de la cola la quita al momento, sin reproducir nada", player.log.last == "remove \(removed)" && now?.id == entry)
        } else {
            SelfTest.skip("el menú de la cola", "el sistema no lo ha dado")
        }
        UIAutomation.toggleQueue()
        UIAutomation.simulatesHover = false
        UIAutomation.select(section: .home)
        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(600)
        SelfTest.click(x: 693, y: 304)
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
        SelfTest.click(x: 693, y: 304)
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

    private static func elements(in root: AXUIElement) -> [(element: AXUIElement, role: String, label: String)] {
        var found: [(element: AXUIElement, role: String, label: String)] = []
        root.walk { element in
            let text = [element.value("AXDescription"), element.value("AXValue"), element.value("AXTitle")].compactMap { $0 as? String }.first { !$0.isEmpty }
            found.append((element, element.value("AXRole") as? String ?? "", text ?? ""))
            return true
        }
        return found
    }

    /// Abrir y cerrar deprisa: el sistema avisa tarde de que ha cerrado la columna, y ese aviso no
    /// puede cerrar la que se acaba de abrir.
    static func panelFlips() async {
        /// Si la columna no se ve cuando toca, la app la vuelve a abrir al rato: se le da tiempo.
        func settled() async -> String {
            await SelfTest.pause(1300)
            for _ in 0..<20 where UIAutomation.isQueueVisible != (SelfTest.panelWidth > 0) { await SelfTest.pause(100) }
            // Y si la está volviendo a abrir, a que acabe: cuenta dónde se queda.
            var width = -1.0
            for _ in 0..<20 where width != SelfTest.panelWidth {
                width = SelfTest.panelWidth
                await SelfTest.pause(100)
            }
            return "\(UIAutomation.isQueueVisible) \(Int(SelfTest.panelWidth))"
        }
        for interval in [60, 100] {
            var results: [String] = []
            for _ in 0..<6 {
                for _ in 0..<11 {
                    UIAutomation.toggleQueue()
                    await SelfTest.pause(interval)
                }
                results.append(await settled())
                UIAutomation.toggleQueue()
                results.append(await settled())
            }
            let expected = (0..<12).map { $0.isMultiple(of: 2) ? "true 270" : "false 0" }
            SelfTest.check("11 cambios seguidos de la cola cada \(interval) ms la dejan abierta, y otro la cierra \(results == expected ? "" : "\(results)")", results == expected)
        }
    }

    /// En una ventana estrecha, abrir un panel pliega la barra lateral y cerrarlo la devuelve. Por deprisa que se
    /// haga, la ventana no puede cambiar de tamaño: por su cuenta, el sistema la ensancha al devolver la barra
    /// (`SidebarFoldsInPlace`).
    static func narrowPanels() async {
        for width in [760, 900, 980] {
            SelfTest.window.setContentSize(CGSize(width: width, height: 480))
            await SelfTest.pause(900)
            for interval in [60, 200, 900] {
                var widths: Set<Int> = [], states: Set<String> = []
                for round in 0..<12 {
                    if round.isMultiple(of: 3) { UIAutomation.toggleLyrics() } else { UIAutomation.toggleQueue() }
                    await SelfTest.pause(interval)
                    widths.insert(Int(SelfTest.window.frame.width))
                }
                for isOpen in [true, false] {
                    if UIAutomation.isQueueVisible != isOpen { UIAutomation.toggleQueue() }
                    await SelfTest.pause(1400)
                    widths.insert(Int(SelfTest.window.frame.width))
                    states.insert("\(isOpen): panel \(Int(SelfTest.panelWidth)), barra \(isSidebarShown)")
                }
                SelfTest.check("a \(width), abrir y cerrar cada \(interval) ms no cambia el tamaño de la ventana (\(widths.sorted()))", widths == [width])
                SelfTest.check("y con el panel no hay barra lateral, y sin él sí (\(states.sorted()))", states == ["true: panel 270, barra false", "false: panel 0, barra true"])
            }
        }
        SelfTest.window.setContentSize(CGSize(width: 1326, height: 826))
        await SelfTest.pause(900)
    }

    private static var isSidebarShown: Bool { sidebar()?.splitViewItems.first?.isCollapsed == false }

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

    /// Las barras de «sonando» que hay a la vista.
    static var equalizerBars: [CALayer] { views(named: "EqualizerView").first?.layer?.sublayers ?? [] }

    private static func views(named name: String) -> [NSView] {
        SelfTest.window.contentView!.descendants(of: NSView.self).filter { String(describing: type(of: $0)) == name }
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

    private static func drag(from start: CGPoint, to end: CGPoint, hold: Int = 60, after: Int = 0, before: () -> Void) async {
        SelfTest.mouse(.leftMouseDown, start.x, start.y)
        for step in 1...12 {
            await SelfTest.pause(12)
            let part = CGFloat(step) / 12
            SelfTest.mouse(.leftMouseDragged, start.x + (end.x - start.x) * part, start.y + (end.y - start.y) * part)
        }
        await SelfTest.pause(hold)
        before()
        await SelfTest.pause(after)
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
        guard let scroll = SelfTest.window.contentView!.descendants(of: NSScrollView.self).first(where: { abs($0.frame.width - 270) < 2 }) else { return SelfTest.check("se encuentra la lista de la cola", false) }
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
