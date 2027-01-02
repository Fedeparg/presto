import AppKit
import Metrics
import PrestoUI
import Synchronization

/// Prueba la interfaz de verdad con clics y teclas simulados dentro del propio proceso:
/// no mueve el ratón del usuario ni necesita permisos. Imprime el resultado de cada paso
/// y los tiempos medidos, y termina con código 1 si algo falla. Con
/// `PRESTO_SELFTEST_ONLY=player` solo se prueba el reproductor y con `lyrics`, la letra (`lyrics-full`, solo a pantalla completa);
/// con `motion`, las carátulas animadas; con `drag`, arrastrar y los menús de la barra lateral, y con `queue-drag`, arrastrar a la cola;
/// con `songs`, la tabla de Canciones; con `drag-region`, que pasar de canción no deje la ventana esperando al servidor de ventanas, con `song-paint`, cuánto se pinta al cambiar de canción, y con `panel-jump`, que abrir un panel no dé un salto antes de moverse.
@MainActor
enum SelfTest {
    private static var failures = 0
    private static var skipped = 0
    /// Con la ventana tapada o la pantalla bloqueada, macOS frena la app (App Nap) al cabo de
    /// unos segundos y todo tarda unas siete veces más. Se evita para medir lo que tarda delante.
    private static var activity: (any NSObjectProtocol)?
    static var window: NSWindow!
    /// Se ha pedido probar con la app delante.
    static let wantsFront = ProcessInfo.processInfo.environment["PRESTO_SELFTEST_FRONT"] == "1"
    /// Las veces que, habiéndolo pedido, la app no era la activa: lo que se haya probado así no vale.
    private static var timesBehind = 0
    private static var timesLooked = 0
    private static var wasBehind = false
    /// Aparcada, las veces que la ventana no se veía: tapada del todo o en otro espacio. Entonces el
    /// sistema no la pinta, y si está en otro espacio tampoco la da a la accesibilidad.
    private static var timesHidden = 0
    private static var wasHidden = false
    /// Con la pantalla bloqueada el sistema no da el contenido de la ventana a la accesibilidad: sale vacío, sin error.
    private static var wasLocked = false

    /// Las partes que se pueden probar solas, con `PRESTO_SELFTEST_ONLY`.
    private enum Part: String, CaseIterable {
        case shift, nav, memory, lyrics, lyricsFull = "lyrics-full", motion, motionCount = "motion-count", reposo, fluidez, memoria
        case sidebar, drag, queueDrag = "queue-drag", queueLong = "queue-long", video, player, panel, keys, mini, miniRoom = "mini-room", settings, text, pages, artists, front, menubar, menu, firstrun, selection, lists, songs, search, searchCost = "search-cost", info, cards, dragRegion = "drag-region", songPaint = "song-paint", panelPaint = "panel-paint", interlude, lyricsFade = "lyrics-fade", toolbar, panelJump = "panel-jump", nowPlaying = "now-playing"

        /// Las demás empiezan antes de que las carátulas hayan tenido tiempo de cargarse.
        var waitsForArtwork: Bool { ![.shift, .nav, .memory, .lyrics, .lyricsFull, .motion, .motionCount, .reposo, .fluidez, .memoria].contains(self) }
    }

    private static func run(_ part: Part, source: PreviewSource, isActive: Bool) async {
        switch part {
        case .shift: await TextSizeSelfTest.actualSize()
        case .nav: await navigationBenchmark()
        case .memory: await memoryRounds()
        case .lyrics: await LyricsSelfTest.run()
        case .lyricsFull: await LyricsSelfTest.runFullScreen()
        case .motion: await MotionSelfTest.run()
        case .motionCount: await MotionSelfTest.count()
        case .reposo: await IdleCostSelfTest.run()
        case .fluidez: await FluiditySelfTest.run(source: source)
        case .memoria: await MemorySelfTest.run(source: source)
        case .sidebar:
            await SidebarSelfTest.run(source: source, isActive: isActive)
            await SidebarSelfTest.accessibility(source: source)
            if isActive { await SidebarSelfTest.front(source: source) }
        case .drag: await DragSelfTest.run(source: source)
        case .queueDrag: await QueueDragSelfTest.run()
        case .queueLong: await LongQueueSelfTest.run()
        case .video: await VideoSelfTest.run(source: source, isActive: isActive)
        case .player:
            await PlayerSelfTest.run()
            await PlayerSelfTest.narrowWindows()
            await PlayerSelfTest.accessibility()
        case .panel:
            await PlayerSelfTest.panelFlips()
            await PlayerSelfTest.narrowPanels()
        case .keys: await TextSizeSelfTest.menu()
        case .mini: await MiniPlayerSelfTest.run()
        case .miniRoom: await MiniPlayerSelfTest.room()
        case .settings: await SettingsSelfTest.run(source: source)
        case .text: await TextSizeSelfTest.run()
        case .pages:
            await PagesSelfTest.run(source: source)
            await reload(source: source)
        case .artists: await ArtistsSelfTest.run(source: source)
        case .front: await FrontSelfTest.run()
        case .menubar: await MenuBarSelfTest.run(source: source)
        case .menu: await PagesSelfTest.menu(source: source)
        case .firstrun: await FirstRunSelfTest.run(source: source)
        case .selection: await SelectionSelfTest.run(source: source)
        case .lists: await ListSelfTest.run(source: source)
        case .songs: await SongsSelfTest.run(source: source)
        case .search: await SearchSelfTest.run(source: source)
        case .searchCost: await SearchCostSelfTest.run()
        case .info: await InfoSelfTest.run(source: source)
        case .cards: await CardsSelfTest.run()
        case .dragRegion: await DragRegionSelfTest.run()
        case .songPaint: await SongPaintSelfTest.run()
        case .panelPaint: await PanelPaintSelfTest.run()
        case .interlude: await InterludeSelfTest.run()
        case .lyricsFade: await LyricsFadeSelfTest.run()
        case .toolbar: await ToolbarSelfTest.run()
        case .panelJump: await PanelJumpSelfTest.run()
        case .nowPlaying: await NowPlayingSelfTest.run()
        }
    }

    /// Si no hay otra prueba con las mismas preferencias, que van con el nombre de la app. El cerrojo se suelta solo al acabar el
    /// proceso.
    private static func hasItsOwnSettings() -> Bool {
        let name = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        let lock = open(FileManager.default.temporaryDirectory.appending(path: "\(name).autotest.lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_EXLOCK | O_NONBLOCK, 0o600)
        return lock >= 0 || errno != EWOULDBLOCK
    }

    /// Los clics de la página y de la barra del reproductor están medidos con la barra lateral a 238 puntos. Sale a 208,
    /// y sin esto caerían al lado de los botones.
    private static func widenSidebar() {
        window.contentView!.descendants(of: NSSplitView.self).first { $0.isVertical && $0.delegate is NSSplitViewController }?.setPosition(238, ofDividerAt: 0)
    }

    static func run(source: PreviewSource) async {
        // Al redirigir la salida, que se vea según avanza.
        setvbuf(stdout, nil, _IOLBF, 0)
        let only = ProcessInfo.processInfo.environment["PRESTO_SELFTEST_ONLY"] ?? ""
        let part = Part(rawValue: only)
        if part == nil, !only.isEmpty {
            print("✗ FALLO: PRESTO_SELFTEST_ONLY=\(only) no es ninguna parte. Valen: \(Part.allCases.map(\.rawValue).joined(separator: ", ")). No se ha probado nada.")
            exit(1)
        }
        guard hasItsOwnSettings() else {
            print("✗ FALLO: hay otra prueba en marcha con el mismo nombre de app. Comparten las preferencias, y el tamaño de texto que pone una se lo encuentra la otra: fallaría sin motivo. Hay que darle otro nombre, o esperar. No se ha probado nada.")
            exit(1)
        }
        IdleCostSelfTest.noteOtherDecoders()
        SystemLog.start()
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Prueba automática")
        while window == nil {
            window = NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) }
            await pause(50)
        }
        // Aparcada, lo que la tape o la destape no cuenta: si se ve o no lo dice cada prueba. Un aviso de
        // verdad a media medida pisaría lo que se está simulando.
        UIAutomation.ignoresOcclusion = !wantsFront
        window.setContentSize(CGSize(width: 1326, height: 826))
        widenSidebar()
        switch ProcessInfo.processInfo.environment["PRESTO_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        // El que dejara otra pasada descoloca los clics.
        UIAutomation.textSize = 100
        // Los menús y las listas solo responden en la app activa, pero ponerse delante le quita
        // el foco a quien esté usando el Mac: solo se hace si se pide con PRESTO_SELFTEST_FRONT=1.
        // Sin eso la ventana se queda detrás y los atajos y los clics de la barra lateral se
        // prueban por el camino alternativo.
        if wantsFront {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderBack(nil)
            print("Ventana aparcada en \(Int(window.frame.minX)),\(Int(window.frame.minY)) (\(Int(window.frame.width))×\(Int(window.frame.height)); pantalla \(Int(window.screen?.frame.width ?? 0))×\(Int(window.screen?.frame.height ?? 0))), en pantalla: \(window.screen != nil), visible para el sistema: \(window.occlusionState.contains(.visible))")
            for _ in 0..<40 where !window.isOnActiveSpace { try? await Task.sleep(for: .milliseconds(50)) }
            guard window.isOnActiveSpace || ScreenLock.isLocked else {
                print("✗ FALLO: la ventana de la prueba está en otro espacio (¿una app a pantalla completa?): el sistema no la pinta ni la da a la accesibilidad, y casi todo fallaría sin motivo. No se ha probado nada.")
                exit(2)
            }
        }
        if part == .shift {
            await pause(500)
            await run(.shift, source: source, isActive: false)
            finish()
        }
        await pause(1500)
        let isActive = NSApp.isActive && window.isKeyWindow
        if !isActive { skip("los atajos y los clics en la barra lateral", "la app está en segundo plano (o la pantalla, bloqueada); con PRESTO_SELFTEST_FRONT=1 se pone delante") }
        if wantsFront {
            // Un ejecutable suelto no siempre consigue ponerse delante: hay que abrirlo con `open`, en un .app.
            check("la app está delante, como se ha pedido", isActive)
            timesBehind = 0
            timesLooked = 0
        }
        check("inicio pintado tras el esqueleto", last("page.paint")?.detail == "home · waited")

        if let part, !part.waitsForArtwork {
            await run(part, source: source, isActive: isActive)
            finish()
        }
        // Se deja un momento a las carátulas antes de medir.
        await pause(2500)
        print("Memoria de la app en reposo, en Inicio: \(Int(MemoryProbe.footprintMB())) MB")

        if let part {
            await run(part, source: source, isActive: isActive)
            finish()
        }

        // Ratón encima: una sola precarga aunque el ratón se mueva dentro de la tarjeta.
        for x in stride(from: 300, through: 380, by: 10) { hover(x: CGFloat(x), y: 616) }
        await pause(200)
        // El sistema solo avisa del ratón real, así que esto informa pero no cuenta como fallo.
        print("  precargas al simular el ratón encima: \(source.prefetched.map(\.name))")

        // Bajar en Inicio, abrir un álbum y volver.
        scrollPage(to: 700)
        await pause(300)
        click(x: 366, y: 400)
        await pause(900)
        check("clic en una tarjeta abre su página (\(last("page.paint")?.detail ?? "-"))", last("page.paint")?.detail.hasPrefix("album:") == true)
        check("la página nueva empieza arriba", pageOffset < 1)
        check("la ventana lleva el nombre de la página (\(window.title))", !window.title.isEmpty && window.title != "Presto")
        let view = NSApp.mainMenu?.items.compactMap(\.submenu).first { menu in menu.items.contains { $0.action == #selector(NSSplitViewController.toggleSidebar(_:)) } }
        view?.update()
        print("  menú Visualización: \(view?.items.filter { !$0.isSeparatorItem }.map(\.title) ?? [])")
        check("se puede ocultar la barra lateral desde el menú", view != nil)
        // Abrirlo pone una ventana flotante a la vista de quien esté usando el Mac.
        if wantsFront { await debugPanel(in: view) }

        click(x: 700, y: 463)
        click(x: 700, y: 463, count: 2)
        await pause(200)
        check("doble clic reproduce una vez (\(source.played))", source.played.count == 1)
        key("\r", code: 36)
        await pause(100)
        check("Intro reproduce la canción seleccionada (\(source.played))", source.played.count == 2 && Set(source.played).count == 1)
        key(String(UnicodeScalar(NSDownArrowFunctionKey)!), code: 125)
        key("\r", code: 36)
        await pause(100)
        check("flecha abajo e Intro reproducen la siguiente (\(source.played))", source.played.count == 3 && source.played.last != source.played.first)

        shot("album-seleccion")
        if isActive { shortcut("[") } else { click(x: 264, y: 26) }
        await pause(600)
        check("\(isActive ? "⌘[" : "el botón de volver") vuelve a Inicio (\(last("page.paint")?.detail ?? "-"))", last("page.paint")?.detail == "home · retained")
        shot("inicio-restaurado")
        check("Inicio conserva el scroll (\(pageOffset))", abs(pageOffset - 700) < 2)
        if isActive {
            shortcut("]")
            await pause(600)
            check("⌘] avanza (\(last("page.paint")?.detail ?? "-"))", last("page.paint")?.detail.hasPrefix("album:") == true && last("page.paint")?.detail.hasSuffix("retained") == true)

        }

        // Pulsar la sección ya elegida vuelve a su primera página.
        if isActive {
            click(x: 80, y: 101)
        } else {
            openSection(row: 3)
            await pause(600)
            openSection(row: 1)
        }
        await pause(600)
        check("pulsar Inicio en la barra lateral reinicia (\(last("page.paint")?.detail ?? "-"))", last("page.paint")?.detail == (isActive ? "home · retained" : "home · cache"))
        check("y empieza arriba (\(pageOffset))", pageOffset < 1)
        isActive ? click(x: 80, y: SidebarSelfTest.Row.y(8)) : openSection(row: 8)
        await pause(1200)
        check("pulsar Álbumes navega (\(last("page.paint")?.detail ?? "-"))", last("page.paint")?.detail.hasPrefix("library-albums") == true)
        await scrollBenchmark("rejilla de 800")
        isActive ? click(x: 80, y: SidebarSelfTest.Row.y(9)) : openSection(row: 9)
        await pause(1500)
        check("pulsar Canciones navega (\(last("page.paint")?.detail ?? "-"))", last("page.paint")?.detail.hasPrefix("library-songs") == true)
        await scrollBenchmark("lista de 3000")

        await pageChanges()

        // Segunda vuelta por las secciones: todo sale de la caché.
        for row in [1, 8, 9, 1, 8, 9] {
            openSection(row: row)
            await pause(500)
        }

        print("\nMedidas:")
        for sample in Metrics.recent where sample.name == "page.paint" {
            print("  \(sample.detail.padding(toLength: 60, withPad: " ", startingAt: 0)) \(sample.milliseconds.formatted(.number.precision(.fractionLength(1)))) ms")
        }
        await SidebarSelfTest.run(source: source, isActive: isActive)
        await PlayerSelfTest.run()
        // Antes que las páginas, que ya leen el árbol de accesibilidad: aquí se mide. Con él puesto, cada tecla de
        // Buscar pasa de 11 a 20 ms, y ordenar 3.000 canciones se ve en 120 ms en vez de en 40.
        await SelectionSelfTest.lists(source: source)
        await DragSelfTest.run(source: source)
        await SearchSelfTest.run(source: source)
        await ListSelfTest.thousands()
        await PagesSelfTest.run(source: source)
        await ArtistsSelfTest.run(source: source)
        await SelectionSelfTest.search()
        await ListSelfTest.run(source: source, measures: false)
        await InfoSelfTest.run(source: source)
        await LyricsSelfTest.run()
        await VideoSelfTest.run(source: source, isActive: isActive)
        await MotionSelfTest.run()

        // Navegar mucho no debe hacer crecer la memoria: si crece, alguna página no se libera.
        let before = MemoryProbe.footprintMB()
        for _ in 0..<20 {
            for row in [1, 8, 9] {
                openSection(row: row)
                await pause(120)
            }
        }
        await pause(500)
        let after = MemoryProbe.footprintMB()
        print("Memoria de la app: \(Int(before)) MB; tras 60 cambios de página, \(Int(after)) MB")
        check("la memoria no crece al navegar", after < before + 15)
        ArtworkPipeline.purgeMemoryCache()
        await pause(300)
        print("Tras vaciar carátulas: \(Int(MemoryProbe.footprintMB())) MB")
        await PlayerSelfTest.narrowWindows()
        // Desde aquí se lee el árbol de accesibilidad, y con él puesto las medidas ya no valen.
        await PlayerSelfTest.accessibility()
        await reload(source: source)
        await TextSizeSelfTest.run()
        await SidebarSelfTest.accessibility(source: source)
        await SettingsSelfTest.run(source: source)
        await QueueDragSelfTest.run()
        await LongQueueSelfTest.run()
        await MiniPlayerSelfTest.run()
        await FirstRunSelfTest.run(source: source)
        // Al final: cambia de canción y de página, y así no se lo cambia a las partes de arriba.
        await IdleCostSelfTest.run(quick: true)
        finish()
    }

    /// Banco de pruebas de la navegación: va y vuelve entre secciones y resume lo que tarda cada una
    /// en estar pintada y cuántas vistas ha habido que construir. `PRESTO_SELFTEST_ONLY=nav`.
    private static func navigationBenchmark() async {
        let rows = [1, 8, 9]
        for row in rows {
            openSection(row: row)
            await pause(1500)
        }
        let warmsUp = ProcessInfo.processInfo.environment["PRESTO_BENCH_WARM"] == "1"
        var times: [String: [Double]] = [:]
        var cpu: [String: [Double]] = [:]
        var built: [String: [String: Int]] = [:]
        func visit(_ row: Int, label: String = "") async {
            BodyCount.reset()
            if warmsUp {
                // El procesador baja de marcha en cuanto está 350 ms parado. Esto lo despierta antes
                // de medir, para separar lo que cuesta el trabajo de lo que tarda en acelerar.
                let start = ContinuousClock.now
                var value: UInt64 = 88172645463325252
                while start.duration(to: .now) < .milliseconds(40) {
                    for _ in 0..<10_000 { value ^= value << 13; value ^= value >> 7; value ^= value << 17 }
                }
                if value == 0 { print("") }
            }
            openSection(row: row)
            await pause(350)
            guard let sample = last("page.paint") else { return }
            times[sample.detail + label, default: []].append(sample.milliseconds)
            if let value = sample.cpuMilliseconds { cpu[sample.detail + label, default: []].append(value) }
            built[sample.detail + label] = BodyCount.counts
        }
        for _ in 0..<15 {
            for row in rows { await visit(row) }
        }
        // El peor caso: la sección a la que se vuelve se dejó con el scroll lejos del principio.
        for _ in 0..<8 {
            for row in rows {
                scrollPage(to: 9000)
                await pause(250)
                await visit(row == rows.last ? rows[0] : rows[rows.firstIndex(of: row)! + 1], label: " (se dejó con scroll)")
            }
        }
        print("\nNavegación entre secciones (ms hasta estar pintada):")
        for (detail, values) in times.sorted(by: { $0.key < $1.key }) {
            let sorted = values.sorted()
            func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }
            let counts = (built[detail] ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
            let work = (cpu[detail] ?? [0]).sorted()
            print("  \(detail.padding(toLength: 44, withPad: " ", startingAt: 0)) mediana \(number(sorted[sorted.count / 2])), mín. \(number(sorted[0])), máx. \(number(sorted[sorted.count - 1])); procesador: mediana \(number(work[work.count / 2])), mín. \(number(work[0]))  [\(counts)]")
        }
        print("Memoria: \(Int(MemoryProbe.footprintMB())) MB")
        await pageChanges()
        await homeFromTheTop()
        await coreCheck()
    }

    /// Cambiar de página es instantáneo: al acabar `page.paint` la nueva se ve entera y la anterior ya
    /// no se ve, ni siquiera cambiando sin parar. Montadas quedan la que se deja y aquella a la que se vuelve.
    private static func pageChanges() async {
        var most = 0, wrong: [String] = []
        for step in 0..<20 {
            let previous = lastPaint?.id
            switch step % 4 {
            case 0: openSection(row: 8)
            case 1: UIAutomation.open(.album(id: "\(step)", library: false))
            case 2: UIAutomation.goBack()
            default: openSection(row: 1)
            }
            let start = ContinuousClock.now
            var isPainted = false
            while start.duration(to: .now) < .milliseconds(100) {
                await pause(4)
                let pages = livePages()
                most = max(most, pages.count)
                guard !isPainted, let paint = lastPaint, paint.id != previous else { continue }
                isPainted = true
                let seen = pages.filter { $0 > 0 }
                if seen.count != 1 || seen[0] < 0.99 { wrong.append("\(paint.detail): \(pages)") }
            }
        }
        check("con 20 cambios de página cada 100 ms nunca hay más de 3 montadas (\(most))", (1...3).contains(most))
        check("al darse por pintada, la página se ve entera y sola (\(wrong))", wrong.isEmpty)
        await pause(600)
    }

    /// Home chosen in the sidebar right after opening something from it is the page still mounted underneath, left far from
    /// its start. Looks at every turn that hands a frame over: one with the old position would be seen as a jump.
    private static func homeFromTheTop() async {
        func offset(_ scroll: NSScrollView) -> CGPoint {
            CGPoint(x: scroll.contentView.bounds.minX + scroll.contentInsets.left, y: scroll.contentView.bounds.minY + scroll.contentInsets.top)
        }
        // What is being handed over, not what the screen still shows.
        func isSeen(_ view: NSView) -> Bool { sequence(first: view, next: \.superview).allSatisfy { !$0.isHidden && ($0.layer?.opacity ?? 1) > 0 } }
        openSection(row: 1)
        await pause(900)
        var wrong: [String] = [], rebuilt = 0, seen = 0, moved = 0
        for round in 0..<8 {
            guard let home = pageScrollView, let page = home.documentView else { return check("Home has its scroll view", false) }
            // Near enough to keep the shelf mounted in half of the rounds, and far enough to lose it in the others.
            let shelf = page.descendants(of: NSScrollView.self).first { ($0.documentView?.frame.width ?? 0) > $0.frame.width + 500 }
            shelf?.contentView.scroll(to: CGPoint(x: 500, y: 0))
            await pause(150)
            scrollPage(to: round.isMultiple(of: 2) ? 150 : 1500)
            await pause(250)
            if offset(home).y > 100, shelf.map({ offset($0).x > 300 }) == true { moved += 1 }
            UIAutomation.open(.album(id: "4\(round)", library: false))
            await pause(900)

            var frames: [CGFloat] = []
            let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { _, _ in
                MainActor.assumeIsolated {
                    guard isSeen(home) else { return }
                    let shelves = home.documentView?.descendants(of: NSScrollView.self).map { abs(offset($0).x) } ?? []
                    frames.append(max(abs(offset(home).y), shelves.max() ?? 0))
                }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            // Its row is still the chosen one, and choosing it again in the list does nothing.
            UIAutomation.select(section: .home)
            await pause(700)
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
            if pageScrollView !== home { rebuilt += 1 }
            if !frames.isEmpty { seen += 1 }
            if let first = frames.firstIndex(where: { $0 > 1 }) { wrong.append("round \(round), frame \(first + 1) of \(frames.count): \(Int(frames[first])) points") }
        }
        check("Home was left away from the start every time (\(moved) of 8)", moved == 8)
        check("Home chosen in the sidebar is the page that was mounted (\(8 - rebuilt) of 8)", rebuilt == 0 && seen == 8)
        check("and every frame of it, from the first, is at the start, shelves too (\(wrong))", wrong.isEmpty)
    }

    /// La última página que ha llegado a pintarse, sin las que se dejaron a medias.
    private static var lastPaint: Metrics.Sample? { Metrics.recent.last { $0.name == "page.paint" && !$0.detail.hasSuffix("abandoned") } }

    /// Las páginas que hay en la ventana, cada una con la opacidad que se ve en pantalla.
    private static func livePages() -> [Float] {
        mountedPageScrollViews(minimumWidth: 400).map(opacity)
    }

    private static func opacity(of view: NSView) -> Float {
        sequence(first: view, next: \.superview).reduce(1) { $0 * (($1.layer?.presentation() ?? $1.layer)?.opacity ?? 1) }
    }

    /// ¿En qué núcleos corre el hilo principal? Con la pantalla bloqueada el sistema puede dejarlo
    /// en los de bajo consumo, y entonces todas las medidas salen infladas. Compara el mismo cálculo
    /// en el hilo principal, en un hilo de máxima prioridad y en uno de fondo.
    private static func coreCheck() async {
        @Sendable func spin() -> Double {
            let start = ContinuousClock.now
            var value: UInt64 = 88172645463325252
            for _ in 0..<60_000_000 {
                value ^= value << 13
                value ^= value >> 7
                value ^= value << 17
            }
            if value == 0 { print("") }
            return start.duration(to: .now).milliseconds
        }
        func onThread(_ quality: QualityOfService) async -> Double {
            await withCheckedContinuation { continuation in
                let thread = Thread { continuation.resume(returning: spin()) }
                thread.qualityOfService = quality
                thread.start()
            }
        }
        func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0))) }
        var main: [Double] = [], fast: [Double] = [], slow: [Double] = []
        for _ in 0..<5 {
            main.append(spin())
            fast.append(await onThread(.userInteractive))
            slow.append(await onThread(.background))
        }
        print("Mismo cálculo: hilo principal \(number(main.min()!)) ms, hilo de máxima prioridad \(number(fast.min()!)) ms, hilo de fondo \(number(slow.min()!)) ms")
    }

    private static func finish() -> Never {
        let reentrant = SystemLog.count(of: "reentrant operation")
        check("el sistema no ha avisado de cambios en una lista a mitad de otro (\(reentrant) avisos)", reentrant == 0)
        MainThreadProfiler.writeReport()
        if wantsFront { check("ha seguido delante toda la prueba (\(timesLooked - timesBehind) de \(timesLooked) veces)", timesBehind == 0 && timesLooked > 0) }
        print(failures > 0 ? "\nFallos: \(failures)" : skipped > 0 ? "\nSin fallos, pero no está todo probado" : "\nTodo correcto")
        if skipped > 0 { print("Sin comprobar: \(skipped). Cada una está arriba, con su motivo.") }
        if wasLocked, failures > 0 { print("La pantalla ha estado bloqueada: lo que lee los botones con la accesibilidad ha podido fallar por eso, y hay que repetirlo.") }
        if timesHidden > 0 { print("La ventana no se veía en \(timesHidden) de \(timesLooked) miradas.\(failures == 0 ? "" : " Los fallos de esta pasada pueden venir de ahí: hay que repetirla.")") }
        exit(failures == 0 ? 0 : 1)
    }

    /// ⌘R: se vuelve a pedir lo que se ve sin quitarlo mientras llega, y si no se puede se dice.
    private static func reload(source: PreviewSource) async {
        let isActive = NSApp.isActive && window.isKeyWindow
        func ask() { if isActive { command("r", code: 15) } else { UIAutomation.reload() } }
        guard let route = UIAutomation.currentRoute else { return check("hay una página que recargar", false) }
        let before = source.reloaded.count, latency = source.latency
        // Una que tarda: a los 400 ms se dice que se está actualizando.
        source.latency = .milliseconds(1500)
        ask()
        await pause(100)
        check("⌘R vuelve a pedir la página que se ve", Array(source.reloaded.dropFirst(before)) == [route] && UIAutomation.isReloading)
        await pause(800)
        check("si tarda, se avisa", accessibleElements().contains { ["Updating", "Actualizando"].contains($0.label) || ["Updating", "Actualizando"].contains($0.value) })
        shot("recargando")
        source.latency = latency
        await pause(1300)
        check("y al llegar deja de esperar, sin aviso de error", !UIAutomation.isReloading && !UIAutomation.showsSavedContent)

        UIAutomation.open(.album(id: "stale", library: false))
        await pause(900)
        ask()
        await pause(900)
        check("sin red sigue lo guardado, con su aviso", UIAutomation.showsSavedContent)
        shot("recarga-sin-red")
        UIAutomation.goBack()
        await pause(500)
    }

    /// El panel lateral, medido en la columna del sistema: puede decir una cosa el modelo y verse otra.
    static var panelWidth: CGFloat {
        let columns = window.contentView!.descendants(of: NSSplitView.self).flatMap(\.arrangedSubviews).filter { !$0.isHiddenOrHasHiddenAncestor && $0.frame.height > 300 }
        let edge = window.contentView!.bounds.maxX
        return columns.map { $0.convert($0.bounds, to: nil) }
            .filter { abs($0.maxX - edge) < 2 && $0.width < 500 && $0.width > 1 }.map(\.width).max() ?? 0
    }

    // MARK: Comprobaciones

    /// El panel de rendimiento es una ventana auxiliar del sistema: se abre con su orden de menú.
    private static func debugPanel(in menu: NSMenu?) async {
        func panel() -> NSWindow? { NSApp.windows.first { $0 is NSPanel && $0.isVisible && $0.styleMask.contains(.titled) } }
        check("el panel de rendimiento no se abre solo", panel() == nil)
        guard let menu, let index = menu.items.firstIndex(where: { $0.keyEquivalent.lowercased() == "d" }) else {
            return check("el panel de rendimiento tiene su orden en Visualización", false)
        }
        menu.performActionForItem(at: index)
        await pause(1300)
        check("y se abre desde el menú", panel() != nil)
        if let panel = panel() { shot("panel-de-rendimiento", of: panel) }
        panel()?.close()
        window.makeKeyAndOrderFront(nil)
        await pause(200)
    }

    static var savesShots: Bool { ProcessInfo.processInfo.environment["PRESTO_SELFTEST_SHOTS"] != nil }

    /// Guarda la ventana en la carpeta `PRESTO_SELFTEST_SHOTS`, si se ha indicado.
    static func shot(_ name: String, of other: NSWindow? = nil) {
        guard ProcessInfo.processInfo.environment["PRESTO_SELFTEST_SHOTS"] != nil, let data = try? WindowSnapshot.png(of: other ?? window) else { return }
        save(data, as: name)
    }

    static func save(_ png: Data, as name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PRESTO_SELFTEST_SHOTS"] else { return }
        try? png.write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }

    /// Las veces que el sistema no ha dado una captura entera, ni repitiéndola.
    private(set) static var poorPictures = 0

    /// La ventana, para comparar sus píxeles. Con el Mac muy ocupado el sistema da a veces la imagen a menos resolución
    /// de la que tiene la ventana: comparada con una buena, todo parece haberse movido. Se repite unas pocas veces.
    static func picture(saving name: String? = nil) async -> CGImage? {
        let expected = window.frame.width * window.backingScaleFactor
        var width = 0
        for attempt in 0..<5 {
            if attempt > 0 { await pause(100) }
            guard let data = try? WindowSnapshot.png(of: window), let image = NSBitmapImageRep(data: data)?.cgImage else { continue }
            width = image.width
            guard abs(CGFloat(width) - expected) <= 2 else { continue }
            if attempt > 0 { print("  (captura repetida \(attempt) veces hasta tenerla entera)") }
            if let name { save(data, as: name) }
            return image
        }
        poorPictures += 1
        print("  (el sistema da la captura a \(width) píxeles de ancho y la ventana tiene \(Int(expected)))")
        return nil
    }

    /// Como `check`, para lo que compara capturas hechas con `picture` desde que `poorPictures` valía `mark`.
    static func checkPictures(_ name: String, since mark: Int, _ passed: Bool) {
        if poorPictures == mark { check(name, passed) } else { skip(name, "el sistema no ha dado la captura entera") }
    }

    /// Lo que no se ha podido comprobar no es un fallo, pero tampoco está bien: se dice aparte y al acabar.
    static func skip(_ name: String, _ reason: String) {
        print("– SIN COMPROBAR, \(reason): \(name)")
        skipped += 1
    }

    static func check(_ name: String, _ passed: Bool) {
        print("\(passed ? "✓" : "✗ FALLO:") \(name)")
        if !passed { failures += 1 }
    }

    /// Solo cuando la compilación cuenta los repintados.
    static func checkFewBodies(_ view: String, atMost limit: Int, _ name: String) {
        guard BodyCount.isEnabled else { return }
        let count = BodyCount.counts[view] ?? 0
        check("\(name) (\(view): \(count))", count <= limit)
    }

    /// Para saber si se ha pintado una página desde aquí. Contar las que hay en `Metrics.recent` no vale:
    /// solo guarda las últimas, y en la pasada entera las viejas salen a la vez que entran otras medidas.
    static var metricsMark: UInt64 { Metrics.recent.last?.id ?? 0 }
    static func hasPainted(since mark: UInt64) -> Bool { Metrics.recent.contains { $0.id > mark && $0.name == "page.paint" } }

    static func last(_ name: String) -> Metrics.Sample? { Metrics.recent.last { $0.name == name } }

    private static func watchVisibility() {
        if ScreenLock.isLocked { wasLocked = true }
        guard let window, window.isVisible, !ScreenLock.isLocked else { return }
        timesLooked += 1
        let isAway = !window.isOnActiveSpace, isHidden = isAway || !window.occlusionState.contains(.visible)
        if isHidden { timesHidden += 1 }
        if isHidden != wasHidden { print(isHidden ? "  (la ventana ha dejado de verse: \(isAway ? "está en otro espacio" : "otra la tapa"))" : "  (la ventana vuelve a verse)") }
        wasHidden = isHidden
    }

    /// Hace algo con otra ventana en lugar de la principal.
    static func inWindow<Result>(_ other: NSWindow, _ action: () -> Result) -> Result {
        let previous = window
        window = other
        defer { window = previous }
        return action()
    }

    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    static func pause(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        guard wantsFront else { return watchVisibility() }
        timesLooked += 1
        let isBehind = !NSApp.isActive
        if isBehind { timesBehind += 1 }
        if isBehind != wasBehind { print(isBehind ? "  (la app ha dejado de estar delante: ahora lo está \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "-"))" : "  (la app vuelve a estar delante)") }
        wasBehind = isBehind
    }

    // MARK: Accesibilidad

    struct Element {
        let role: String
        let label: String
        let value: String
        /// Medido desde arriba a la izquierda de la ventana.
        let frame: CGRect
    }

    /// Lo que un lector de pantalla encuentra en la ventana, por el mismo camino que él. Desde que
    /// se pide por primera vez, SwiftUI mantiene ese árbol al día y todo cuesta más: hay que hacerlo
    /// después de medir.
    static func accessibleElements() -> [Element] {
        func point(_ element: AXUIElement) -> CGPoint {
            var point = CGPoint.zero
            if let value = element.value(kAXPositionAttribute) { AXValueGetValue(value as! AXValue, .cgPoint, &point) }
            return point
        }
        func size(_ element: AXUIElement) -> CGSize {
            var size = CGSize.zero
            if let value = element.value(kAXSizeAttribute) { AXValueGetValue(value as! AXValue, .cgSize, &size) }
            return size
        }
        var list: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(AXUIElementCreateApplication(getpid()), kAXWindowsAttribute as CFString, &list)
        let windows = list as? [AXUIElement] ?? []
        if !windows.contains(where: { size($0).width == self.window.frame.width }) {
            // Sin esto, cero elementos parecen un fallo de la interfaz.
            print("  (accesibilidad: la ventana de la prueba, de \(Int(self.window.frame.width)) puntos, no está entre las \(windows.count) que da el sistema (error \(error.rawValue)): \(windows.map { Int(size($0).width) }))")
        }
        var found: [Element] = []
        for window in windows where size(window).width == self.window.frame.width {
            let origin = point(window)
            window.walk { element in
                let position = point(element), extent = size(element)
                found.append(Element(
                    role: element.value(kAXRoleAttribute) as? String ?? "",
                    label: [element.value(kAXDescriptionAttribute), element.value(kAXTitleAttribute)].compactMap { $0 as? String }.first { !$0.isEmpty } ?? "",
                    value: (element.value(kAXValueDescriptionAttribute) as? String).flatMap { $0.isEmpty ? nil : $0 } ?? element.value(kAXValueAttribute).map { "\($0)" } ?? "",
                    frame: CGRect(x: (position.x - origin.x).rounded(), y: (position.y - origin.y).rounded(), width: extent.width.rounded(), height: extent.height.rounded())
                ))
                return true
            }
        }
        return found
    }

    /// Los botones de la barra del reproductor, de izquierda a derecha.
    static func playerControls(from x: CGFloat = 200) -> [CGRect] {
        accessibleElements()
            // Los que se quedan encendidos (aleatorio, repetir, letra, cola y volumen) son casillas, y «…», un menú.
            .filter { [kAXButtonRole, kAXCheckBoxRole, kAXMenuButtonRole, kAXPopUpButtonRole].contains($0.role) && abs($0.frame.midY - (window.frame.height - 46)) < 8 && $0.frame.minX > x && $0.frame.width < 60 }
            .map(\.frame).sorted { $0.minX < $1.minX }
    }

    /// Da la prueba por fallida si el hilo principal deja de contestar mientras dura `work`: con la app
    /// bloqueada, la propia prueba no podría decirlo.
    static func whileAlive(_ name: String, _ work: () async -> Void) async {
        let beat = Mutex(Date.now)
        await withDiscardingTaskGroup { group in
            group.addTask {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled else { return }
                    let answered = Task { @MainActor in beat.withLock { $0 = .now } }
                    _ = answered
                    if beat.withLock({ Date.now.timeIntervalSince($0) }) > 15 {
                        print("✗ FALLO: \(name): la app lleva 15 segundos bloqueada")
                        exit(1)
                    }
                }
            }
            await work()
            group.cancelAll()
        }
    }

    // MARK: Scroll

    /// El scroll vertical de la página: el más ancho de los que ocupan toda la altura.
    private static var pageScrollView: NSScrollView? { pageScrollViews.max { $0.frame.width < $1.frame.width } }

    /// Los que son tan altos como la ventana y más anchos que la barra lateral.
    private static var pageScrollViews: [NSScrollView] { pageScrollViews(minimumWidth: 400) }

    /// La anterior se queda montada debajo, y no es la que se desplaza.
    static func pageScrollViews(minimumWidth: CGFloat) -> [NSScrollView] { mountedPageScrollViews(minimumWidth: minimumWidth).filter { opacity(of: $0) > 0 } }

    private static func mountedPageScrollViews(minimumWidth: CGFloat) -> [NSScrollView] {
        window.contentView!.descendants(of: NSScrollView.self).filter { $0.frame.height > window.frame.height - 130 && $0.frame.width > minimumWidth }
    }

    /// Lo que se mueve al desplazar la página.
    static var pageClipView: NSClipView? { pageScrollView?.contentView }

    static var pageOffset: CGFloat {
        guard let scroll = pageScrollView else { return -1 }
        return scroll.contentView.bounds.minY + scroll.contentInsets.top
    }

    static func scrollPage(to offset: CGFloat) {
        guard let scroll = pageScrollView else { return }
        scroll.contentView.scroll(to: CGPoint(x: scroll.contentView.bounds.minX, y: offset - scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// Trabajo del hilo principal por paso de scroll. No mide fotogramas perdidos en pantalla.
    private static func scrollBenchmark(_ name: String) async {
        var times: [Double] = []
        for step in 1...300 {
            let start = ContinuousClock.now
            scrollPage(to: CGFloat(step) * 60)
            window.layoutIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            times.append((ContinuousClock.now - start) / .milliseconds(1))
            await pause(4)
        }
        times.sort()
        let text = [("mediana", times[150]), ("p95", times[285]), ("máximo", times[299])].map { "\($0.0) \($0.1.formatted(.number.precision(.fractionLength(1)))) ms" }
        print("  scroll, \(name): \(text.joined(separator: ", ")) (llega a \(Int(pageOffset)) pt)")
        check("el scroll avanza", pageOffset > 17_000)
    }

    /// Listas del sistema a la vista, de izquierda a derecha: la barra lateral es la primera y la cola, la última.
    static var tables: [NSTableView] {
        func tables(in view: NSView) -> [NSTableView] { (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables) }
        return tables(in: window.contentView!).sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
    }

    /// Elige una fila de la barra lateral a través de su lista, sin ratón.
    static func openSection(row: Int) {
        sidebarTable?.selectRowIndexes([row], byExtendingSelection: false)
    }

    /// La lista del sistema que hay debajo de la barra lateral.
    static var sidebarTable: NSTableView? { tables.first }

    // MARK: Eventos. `y` se mide desde arriba.

    private static func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: window.contentView!.bounds.height - y) }

    /// Pasa por la cola de eventos de la app, como los de verdad: las listas y los
    /// deslizadores de AppKit esperan ahí el «soltar» mientras procesan el «pulsar».
    static func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, count: Int = 1, modifiers: NSEvent.ModifierFlags = []) {
        guard let event = NSEvent.mouseEvent(
            with: type, location: point(x, y), modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: type == .leftMouseUp || type == .mouseMoved ? 0 : 1
        ) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// Varias tandas de navegación rápida, con y sin animaciones. Si cada tanda suma, algo no se
    /// libera; si solo suma la primera, es memoria que el sistema se guarda.
    private static func memoryRounds() async {
        for animated in [false, true] {
            UIAutomation.disablesAnimations = !animated
            print(animated ? "Con animaciones:" : "Sin animaciones:")
            for round in 0...4 {
                if round > 0 {
                    for _ in 0..<20 {
                        for row in [1, 8, 9] {
                            openSection(row: row)
                            await pause(120)
                        }
                    }
                    await pause(1000)
                }
                print("  tras \(round * 60) cambios: \(Int(MemoryProbe.footprintMB())) MB")
            }
        }
        UIAutomation.disablesAnimations = false
    }

    static func click(x: CGFloat, y: CGFloat, count: Int = 1, modifiers: NSEvent.ModifierFlags = []) {
        mouse(.leftMouseDown, x, y, count: count, modifiers: modifiers)
        mouse(.leftMouseUp, x, y, count: count, modifiers: modifiers)
    }

    static func hover(x: CGFloat, y: CGFloat) { mouse(.mouseMoved, x, y) }

    /// Como `hover`, pero lo nota también `onHover`: el aviso se le da a cada vista que sigue al
    /// ratón, que es lo que haría el sistema con el de verdad.
    static func point(x: CGFloat, y: CGFloat) {
        guard let content = window.contentView else { return }
        let location = CGPoint(x: x, y: content.bounds.height - y)
        guard let event = NSEvent.mouseEvent(
            with: .mouseMoved, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
        ) else { return }
        func tell(_ view: NSView) {
            for area in view.trackingAreas where area.owner === view && view.visibleRect.contains(view.convert(location, from: nil)) {
                if let enter = NSEvent.enterExitEvent(
                    with: .mouseEntered, location: location, modifierFlags: [], timestamp: event.timestamp, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil
                ) { view.mouseEntered(with: enter) }
                view.mouseMoved(with: event)
            }
            view.subviews.forEach(tell)
        }
        tell(content)
    }

    /// Lleva el ratón de mentira a un sitio y repite, saliendo antes, hasta que se note. Mientras alguien teclea en
    /// otra app, el sistema esconde el puntero y SwiftUI no atiende a ningún ratón, tampoco a este: se espera a que
    /// vuelva, y si no vuelve se devuelve `false`, que es no poder probarlo y no un fallo.
    static func pointing(at place: CGPoint, away: CGPoint, isNoticed: () async -> Bool) async -> Bool {
        var tries = 0
        for _ in 0..<90 where tries < 4 {
            guard isPointerVisible else { await pause(1000); continue }
            point(x: away.x, y: away.y)
            await pause(200)
            BodyCount.reset()
            point(x: place.x, y: place.y)
            await pause(700)
            if await isNoticed() { return true }
            // Si se ha escondido a mitad, este intento no dice nada.
            if isPointerVisible { tries += 1 }
        }
        return tries == 4
    }

    /// Swift no deja llamar a `CGCursorIsVisible`, que está en desuso y sin sustituto: se busca por su nombre.
    private static var isPointerVisible: Bool {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGCursorIsVisible") else { return true }
        return unsafeBitCast(symbol, to: (@convention(c) () -> UInt32).self)() != 0
    }

    static func keyEvent(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        )
    }

    static var escapeEvent: NSEvent { keyEvent("\u{1B}", code: 53, modifiers: [])! }

    /// Por la app y no por la ventana, como una pulsación de verdad: así pasa antes por los atajos.
    static func escape() { NSApp.sendEvent(escapeEvent) }

    static func key(_ characters: String, code: UInt16) {
        if let event = keyEvent(characters, code: code, modifiers: []) { window.sendEvent(event) }
    }

    /// Un atajo por la cola de eventos de la app. El evento sale del código de la tecla, como los de
    /// verdad: a uno hecho a mano, los menús de SwiftUI no siempre responden. Solo si el teclado no
    /// tiene ese carácter en esa tecla se hace a mano.
    static func command(_ characters: String, code: UInt16) {
        let real = realEvent(code: code, flags: .maskCommand)
        let event = real?.charactersIgnoringModifiers == characters ? real : keyEvent(characters, code: code, modifiers: .command)
        if let event { deliver(event) }
    }

    /// Una tecla del teclado que haya puesto, por su código y con lo que escriba.
    static func press(code: UInt16, _ flags: CGEventFlags) {
        if let event = realEvent(code: code, flags: flags) { deliver(event) }
    }

    /// Por la cola de eventos, que es lo que lo convierte en el evento actual. Con la app detrás no hay
    /// ventana activa y el sistema se salta el primer paso, así que se da aquí en su orden: antes la
    /// ventana y después el menú.
    private static func deliver(_ event: NSEvent) {
        if !wantsFront, shortcutMonitor == nil {
            shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.modifierFlags.contains(.command) else { return event }
                return window.performKeyEquivalent(with: event) || NSApp.mainMenu?.performKeyEquivalent(with: event) == true ? nil : event
            }
        }
        NSApp.postEvent(event, atStart: false)
    }

    private static var shortcutMonitor: Any?

    private static func realEvent(code: UInt16, flags: CGEventFlags) -> NSEvent? {
        CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: code, keyDown: true).flatMap { event in
            event.flags = flags
            return NSEvent(cgEvent: event)
        }
    }

    /// Una tecla por la cola de eventos de la app: pasa por los menús, los atajos y el foco.
    /// Con el código de la tecla, como llega de un teclado: a un evento hecho a mano, los menús de
    /// SwiftUI no siempre responden. Solo si esa tecla no da ese carácter se hace a mano.
    static func type(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) {
        let real = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: code, keyDown: true).flatMap { event in
            event.flags = CGEventFlags(rawValue: UInt64(modifiers.rawValue)).union(event.flags.intersection([.maskSecondaryFn, .maskNumericPad]))
            return NSEvent(cgEvent: event)
        }
        let event = real?.charactersIgnoringModifiers == characters ? real : keyEvent(characters, code: code, modifiers: modifiers)
        if let event { NSApp.postEvent(event, atStart: false) }
    }

    static func shortcut(_ character: String) {
        guard let event = keyEvent(character, code: character == "[" ? 33 : character == "f" ? 3 : 30, modifiers: .command) else { return }
        guard NSApp.mainMenu?.performKeyEquivalent(with: event) != true else { return }
        // El sistema adapta los atajos al teclado: con el español, ⌘[ es ⌘ñ.
        print("  (ningún menú ha respondido a ⌘\(character): se llama a la orden)")
        switch character {
        case "[": UIAutomation.goBack()
        case "]": UIAutomation.goForward()
        case "f": UIAutomation.showSearch()
        default: break
        }
    }
}
