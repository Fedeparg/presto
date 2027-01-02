import AppKit
import Metrics
import PrestoUI

/// Parte de la prueba automática dedicada al minirreproductor. `PRESTO_SELFTEST_ONLY=mini`. Va la
/// última de todas: cierra y vuelve a abrir la ventana principal.
@MainActor
enum MiniPlayerSelfTest {
    private static var player: PreviewPlayer { .shared }
    private static var model: PlayerBarModel { PreviewPlayer.shared.model }
    private static var now: NowPlaying? { model.nowPlaying }
    private static func check(_ name: String, _ passed: Bool) { SelfTest.check(name, passed) }

    private static var main: NSWindow? { window(MiniPlayerScene.mainWindowID) }
    private static var mini: NSWindow? { window(MiniPlayerScene.id) }

    private static func window(_ id: String) -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.hasPrefix(id) == true }
    }

    static func run() async {
        print("\nMinirreproductor:")
        let hidArtwork = UIAutomation.miniPlayerHidesArtwork, stayedOnTop = UIAutomation.miniPlayerStaysOnTop
        defer { (UIAutomation.miniPlayerHidesArtwork, UIAutomation.miniPlayerStaysOnTop) = (hidArtwork, stayedOnTop) }
        (UIAutomation.miniPlayerHidesArtwork, UIAutomation.miniPlayerStaysOnTop) = (false, false)
        UIAutomation.simulatesHover = false
        UIAutomation.textSize = 100
        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(900)
        PreviewSource.shared.play(PreviewData.track(42), in: .album(id: "3", library: false))
        await SelfTest.pause(900)
        check("hay algo sonando (\(now?.title ?? "-"))", now?.isPlaying == true && now?.isLoading == false)

        check("cerrado, no hay ventana ni nada vivo", mini == nil && !UIAutomation.isMiniPlayerOpen && !UIAutomation.isMiniPlayerAlive)
        await fromTheBar()
        menuShortcuts()
        await opening()
        await keyboard()
        await controls()
        await sizes()
        await switches()
        await reopen(hover: true)
        await lastRow()
        await onTop()
        await sharedLyrics()
        await lyricsCost()
        await longTitle()
        await repaints()
        await textSizes()
        await withoutMainWindow()
        await returning()
        await fullScreen()
        await closing()
    }

    // MARK: Pasos

    /// Un clic en la carátula de la barra abre «Ahora suena», y no este.
    private static func fromTheBar() async {
        guard let cover = NowPlayingSelfTest.coverCenter() else { return }
        // Cargando y con el indicador girando encima, que no puede quedarse el clic.
        model.actions.next?()
        await SelfTest.pause(500)
        SelfTest.click(x: cover.x, y: cover.y)
        await SelfTest.pause(900)
        check("pulsarla abre «Ahora suena» en la misma ventana, sin tocar lo que suena", mini == nil && main != nil && UIAutomation.isLyricsFullScreen && now?.isPlaying == true)
        UIAutomation.toggleLyricsFullScreen()
        await SelfTest.pause(900)
        await choose(item(.option))
        check("el minirreproductor se abre desde el menú", mini != nil && main != nil)
        await choose(item(.option))
        check("y se cierra desde el menú", mini == nil)
    }

    /// La letra de aquí es la misma que la del panel: a la vista se dibuja mientras canta; tapada, nada.
    private static func lyricsCost() async {
        if UIAutomation.miniPlayerPanel != "lyrics" { UIAutomation.toggleMiniPlayerPanel("lyrics") }
        await SelfTest.pause(900)
        SelfTest.shot("mini-letra-sonando", of: mini)
        for isVisible in [true, false] {
            UIAutomation.isWindowVisible = false
            UIAutomation.isMiniPlayerVisible = isVisible
            await SelfTest.pause(700)
            BodyCount.reset()
            let start = SelfTest.cpuSeconds()
            await SelfTest.pause(3000)
            let counts = BodyCount.counts
            print("  procesador con la letra \(isVisible ? "a la vista" : "tapada"): \(((SelfTest.cpuSeconds() - start) / 3 * 1000).formatted(.number.precision(.fractionLength(1)))) ms por segundo, repintados \(counts)")
            if !isVisible { check("con la letra abierta y tapado, no se repinta nada (\(counts))", counts.isEmpty) }
        }
        UIAutomation.isMiniPlayerVisible = true
        UIAutomation.toggleMiniPlayerPanel("lyrics")
        await SelfTest.pause(500)
    }

    private static func menuShortcuts() {
        let all = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap { menu in
            menu.delegate?.menuNeedsUpdate?(menu)
            return menu.items.map { (menu.title, $0) }
        } ?? []
        let keys: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        let withM = all.filter { $0.1.keyEquivalent.lowercased() == "m" }
        print("  órdenes con la M: \(withM.map { "\($0.0) ▸ \($0.1.title) \($0.1.keyEquivalentModifierMask.intersection(keys).rawValue)" })")
        let shortcuts = Dictionary(grouping: all.filter { !$0.1.keyEquivalent.isEmpty }) { "\($0.1.keyEquivalent) \($0.1.keyEquivalentModifierMask.intersection(keys).rawValue)" }
        let repeated = shortcuts.values.filter { $0.count > 1 }.map { $0.map(\.1.title) }
        check("ningún atajo repetido en los menús (\(repeated))", repeated.isEmpty)
        check("Ventana tiene sus tres órdenes", item(.option) != nil && item(.shift) != nil && onTopItem != nil)
    }

    private static func opening() async {
        let mark = SelfTest.metricsMark
        BodyCount.reset()
        let before = MemoryProbe.footprintMB()
        await choose(item(.option))
        check("se abre desde el menú, con la principal en su sitio", mini != nil && main != nil && UIAutomation.isMiniPlayerOpen)
        UIAutomation.trackMiniPlayer()
        await UIAutomation.waitForArtwork()
        check("mide lo que la ilustración (\(size))", size == CGSize(width: 320, height: 320))
        check("abrirlo no repinta la página ni la vuelve a cargar", BodyCount.counts["PageView"] == nil && !SelfTest.hasPainted(since: mark))
        print("  memoria: \(Int(before)) MB antes, \(Int(MemoryProbe.footprintMB())) MB abierto")
        check("sin el ratón encima no hay controles ni relojes", BodyCount.counts["MiniPlayerProgress"] == nil && BodyCount.counts["MiniPlayerTransport"] == nil)
        check("el menú lo marca como abierto", item(.option)?.state == .on)
        SelfTest.shot("mini-ilustracion", of: mini)
    }

    /// Solo con el teclado: los controles no existen hasta que se ven, así que el tabulador tiene que sacarlos.
    private static func keyboard() async {
        guard NSApp.isFullKeyboardAccessEnabled else { return print("  (sin «Navegación con teclado» en el sistema: no se prueba el tabulador)") }
        check("sin tocar nada no hay controles", transportButtons().isEmpty)
        // Lo que hace el sistema al abrirla con la app delante: darle el foco a lo primero que lo admite.
        if let mini, let content = mini.contentView { mini.selectKeyView(following: content) }
        await SelfTest.pause(400)
        check("ni porque el sistema dé el foco a la ilustración", transportButtons().isEmpty)
        // Por la cola de eventos y por la API de las tecnologías de asistencia, que es la que dice quién tiene el foco
        // de verdad. El sistema solo lo dice de la app activa.
        guard NSApp.isActive else {
            if let mini { SelfTest.inWindow(mini) { SelfTest.key("\t", code: 48) } }
            await SelfTest.pause(400)
            check("el tabulador saca los controles", transportButtons().count == 3)
            return SelfTest.skip("qué control tiene el foco", "la app está en segundo plano; con PRESTO_SELFTEST_FRONT=1 se pone delante")
        }
        mini?.makeKeyAndOrderFront(nil)
        var path: [String] = []
        // Dos vueltas: los doce controles, y lo que haya entre el último y el primero.
        for _ in 0..<28 {
            if let mini { SelfTest.inWindow(mini) { SelfTest.type("\t", code: 48) } }
            await SelfTest.pause(300)
            path.append(focusedLabel())
            if transportButtons().count != 3 { path.append("(sin controles)") }
        }
        print("  el tabulador pasa por: \(path.joined(separator: " · "))")
        let wanted = [
            ["Favorite", "Favorito"], ["More", "Más"], ["Playback Position", "Posición de reproducción"], ["Shuffle", "Aleatorio"], ["Previous", "Anterior"],
            ["Pause", "Pausa"], ["Next", "Siguiente"], ["Repeat", "Repetir"], returnLabels, ["Lyrics", "Letra"], ["Playing Next", "A continuación"], ["Volume", "Volumen"],
        ]
        check("el primer tabulador ya está en un control (\(path.first ?? "-"))", wanted[0].contains(path.first ?? ""))
        let missing = wanted.filter { Set($0).isDisjoint(with: path) }.map { $0[0] }
        check("y pasa por todos, sin que se escondan (faltan \(missing))", missing.isEmpty && !path.contains("(sin controles)"))
        SelfTest.shot("mini-tabulador", of: mini)
    }

    /// El nombre de lo que tiene el foco del teclado, como lo lee VoiceOver.
    private static func focusedLabel() -> String {
        guard let focused = AXUIElementCreateApplication(getpid()).value(kAXFocusedUIElementAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID() else { return "nada" }
        let element = focused as! AXUIElement
        return [kAXDescriptionAttribute, kAXTitleAttribute].lazy.compactMap { element.value($0) as? String }.first { !$0.isEmpty } ?? "sin nombre"
    }

    private static func controls() async {
        // Se pintan como con el ratón encima desde que se vuelve a abrir.
        await reopen(hover: true)
        SelfTest.shot("mini-controles", of: mini)
        let labels = elements().filter { $0.role != kAXGroupRole && !$0.label.isEmpty }.map { "\($0.role) «\($0.label)» \($0.value)" }
        print("  accesibilidad: \(labels)")
        let buttons = elements().filter { [kAXButtonRole, kAXMenuButtonRole, kAXPopUpButtonRole].contains($0.role) }
            // Los de cerrar y minimizar son del sistema, que los nombra por su cuenta.
            .filter { !($0.label.isEmpty && $0.frame.maxX < 90 && $0.frame.maxY < 40) }
        check("todos los botones tienen etiqueta (\(buttons.count))", buttons.count == 10 && buttons.allSatisfy { !$0.label.isEmpty })
        check("y miden al menos 20 puntos", buttons.allSatisfy { $0.frame.width >= 20 && $0.frame.height >= 20 })

        let entry = now?.id
        let transport = transportButtons()
        guard transport.count == 3 else { return check("anterior, reproducir y siguiente (\(transport.count))", false) }
        await click(transport[1])
        check("pausar pausa el reproductor de la ventana principal", now?.isPlaying == false && now?.id == entry)
        await click(transport[1])
        check("y reproducir lo reanuda", now?.isPlaying == true && now?.id == entry)
        await click(transport[2])
        await SelfTest.pause(600)
        let second = now?.id
        check("siguiente cambia de canción", second != entry && model.queue.history.last?.id == entry)
        await click(transport[0])
        await SelfTest.pause(600)
        check("anterior vuelve", now?.id == entry)

        guard let slider = elements().first(where: { $0.role == kAXSliderRole }) else { return check("hay deslizador de posición", false) }
        let seeks = player.log.count
        await click(CGPoint(x: slider.frame.minX + slider.frame.width * 0.75, y: slider.frame.midY))
        await SelfTest.pause(200)
        let progress = now.map { $0.progress(at: .now) } ?? 0
        check("pulsar la línea de tiempo salta una vez (\(player.log.dropFirst(seeks)), \(progress))", player.log.count == seeks + 1 && abs(progress - 0.75) < 0.05)

        for (name, labels, key) in [("queue", ["Playing Next", "A continuación", "Queue", "Cola"], "cola"), ("lyrics", ["Lyrics", "Letra"], "letra")] {
            await pressInCorner(labels)
            check("la \(key) se despliega debajo (\(size))", size.width == 320 && size.height >= 500 && UIAutomation.miniPlayerPanel == name)
            check("sin abrir la de la ventana principal", !UIAutomation.isQueueVisible && !UIAutomation.isLyricsVisible)
            SelfTest.shot("mini-\(key)", of: mini)
        }
        let top = mini?.frame.maxY
        pressEscape()
        await SelfTest.pause(700)
        check("Escape la cierra", UIAutomation.miniPlayerPanel == nil)
        check("al cerrarla la ventana vuelve a su tamaño (\(size)) sin mover el borde de arriba", size == CGSize(width: 320, height: 320) && mini?.frame.maxY == top)
        check("y la letra se suelta", model.lyrics.entryID == nil)
        UIAutomation.toggleMiniPlayerPanel("queue")
        await SelfTest.pause(500)
        pressEscape()
        await SelfTest.pause(300)
        check("Escape también cierra la cola", UIAutomation.miniPlayerPanel == nil)
        pressEscape()
        await SelfTest.pause(300)
        check("y sin nada abierto no cierra la ventana", mini != nil && UIAutomation.miniPlayerPanel == nil)

        await favorite()

        let volume = model.volume
        UIAutomation.toggleMiniPlayerVolume()
        await SelfTest.pause(400)
        check("el altavoz abre su deslizador", elements().filter { $0.role == kAXSliderRole }.count == 2)
        model.volume = 0.25
        await SelfTest.pause(200)
        check("que enseña el volumen de la app", elements().contains { $0.role == kAXSliderRole && Double($0.value) == 0.25 })
        model.volume = volume
        UIAutomation.toggleMiniPlayerPanel("queue")
        await SelfTest.pause(500)
        pressEscape()
        await SelfTest.pause(400)
        check("Escape cierra primero el volumen", elements().filter { $0.role == kAXSliderRole }.count == 1 && UIAutomation.miniPlayerPanel != nil)
        pressEscape()
        await SelfTest.pause(500)
        check("y después la cola", UIAutomation.miniPlayerPanel == nil)
    }

    /// Un botón de la barra de herramientas. Se pulsa como lo haría VoiceOver: a una ventana inactiva, y aquí lo está
    /// siempre, el sistema no le pasa los clics de la barra de título. Se mira aparte que al ratón no lo tape nada.
    private static func pressInCorner(_ labels: [String]) async {
        guard let frame = mini?.contentView?.superview,
              let button = AccessibleElement.find(in: frame, { $0.role == kAXButtonRole as String && labels.contains($0.label) }).first,
              let center = mini?.convertPoint(fromScreen: CGPoint(x: button.frame.midX, y: button.frame.midY))
        else { return check("está el botón «\(labels[0])» en la cápsula", false) }
        let under = frame.hitTest(center).map { sequence(first: $0, next: \.superview).map { "\(type(of: $0))" } } ?? []
        check("nada tapa «\(labels[0])» al ratón", under.contains { $0.contains("Toolbar") })
        button.press()
        await SelfTest.pause(700)
    }

    /// La estrella y la de las listas son la misma.
    private static func favorite() async {
        let names = ["Favorite", "Favorita", "Favorito"]
        func star() -> SelfTest.Element? { elements().first { names.contains($0.label) } }
        guard let before = star(), let id = now?.trackIDs.first else { return check("hay estrella (\(elements().map(\.label)))", false) }
        let favorites = PreviewSource.shared.favorites, wasFavorite = favorites?.isFavorite(track: id)
        await click(CGPoint(x: before.frame.midX, y: before.frame.midY))
        await SelfTest.pause(500)
        check("la estrella marca lo que suena (\(before.value) → \(star()?.value ?? "-"))", favorites?.isFavorite(track: id) != wasFavorite && star()?.value != before.value)
        SelfTest.shot("mini-favorita", of: mini)
        if let star = star() { await click(CGPoint(x: star.frame.midX, y: star.frame.midY)) }
        await SelfTest.pause(500)
        check("y la desmarca", favorites?.isFavorite(track: id) == wasFavorite)
    }

    /// Como en Música: el botón verde lleva al reproductor a pantalla completa, esté o no abierta la principal.
    private static func fullScreen() async {
        let entry = now?.id
        for isMainOpen in [true, false] {
            if !isMainOpen { main?.close() }
            await reopen(hover: true)
            guard let button = mini?.standardWindowButton(.zoomButton) else { return check("hay botón verde", false) }
            check("el botón verde está encendido", button.isEnabled)
            UIAutomation.toggleMiniPlayerPanel("queue")
            await SelfTest.pause(500)
            check("también con la cola abierta", button.isEnabled)
            button.performClick(nil)
            await SelfTest.pause(1200)
            check("abre la pantalla completa en la principal\(isMainOpen ? "" : ", que estaba cerrada,") y cierra este", mini == nil && main != nil && UIAutomation.isLyricsFullScreen && now?.id == entry)
            UIAutomation.toggleLyricsFullScreen()
            await SelfTest.pause(500)
        }
        await reopen(hover: true)
    }

    private static func pressEscape() {
        if let mini { SelfTest.inWindow(mini) { SelfTest.escape() } }
    }

    private static func sizes() async {
        UIAutomation.miniPlayerHidesArtwork = true
        await SelfTest.pause(500)
        check("sin la ilustración grande queda la fila pequeña (\(size))", size.width == 320 && size.height < 110)
        check("con el transporte a la vista", transportButtons().count == 3)
        SelfTest.shot("mini-pequeno", of: mini)
        UIAutomation.miniPlayerHidesArtwork = false
        await SelfTest.pause(500)
        check("y vuelve a crecer (\(size))", size == CGSize(width: 320, height: 320))
        await colors()
    }

    /// Sobre lo que se ve: la ventana puede decir que es clara y tener el texto en blanco. Pasando de un tamaño a otro en
    /// los dos sentidos, y cambiando la apariencia del sistema con cada uno puesto.
    private static func colors() async {
        let appearance = NSApp.appearance
        defer { NSApp.appearance = appearance }
        // Otra canción sería otra carátula detrás de la cápsula.
        model.actions.togglePlayPause?()
        var capsules: [Double] = []
        func name(_ isDark: Bool) -> String { isDark ? "oscuro" : "claro" }
        var step = 0
        for system in [false, true] {
            for (isCompact, isDark) in [(false, system), (true, system), (true, !system), (true, system), (false, system), (false, !system), (true, !system)] {
                NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
                UIAutomation.miniPlayerHidesArtwork = isCompact
                await SelfTest.pause(700)
                let what = "\(isCompact ? "pequeña" : "grande") con el sistema en \(name(isDark))"
                // Pequeña, el título y los botones; grande, los símbolos de la cápsula, que toman el color de la ventana.
                let region = isCompact ? CGRect(x: 84, y: 8, width: 200, height: 76) : CGRect(x: 214, y: 14, width: 92, height: 24)
                let seen = lights(in: region)
                guard let darkest = seen.first, let lightest = seen.last else {
                    check("hay captura de la \(what)", false)
                    continue
                }
                let middle = seen[seen.count / 2]
                let isRight: Bool
                if !isCompact {
                    isRight = lightest > 0.85
                    capsules.append(middle)
                } else if isDark {
                    isRight = lightest > 0.7 && middle < 0.3
                } else {
                    isRight = darkest < 0.3 && middle > 0.8
                }
                check("\(what), se lee (\(String(format: "de %.2f a %.2f, sobre %.2f", darkest, lightest, middle)))", isRight)
                step += 1
                SelfTest.shot("mini-colores-\(step)-\(isCompact ? "pequena" : "grande")-\(name(isDark))", of: mini)
            }
        }
        // Con la ventana a medias, los símbolos salen blancos igual y el cristal se queda en claro: casi no se leen.
        check("el cristal de la cápsula es el mismo en claro que en oscuro (\(capsules.map { $0.formatted(.number.precision(.fractionLength(2))) }))", capsules.max()! - capsules.min()! < 0.05)
        model.actions.togglePlayPause?()
        UIAutomation.miniPlayerHidesArtwork = false
        await SelfTest.pause(500)
    }

    /// Lo claro que es cada punto de la ventana en esa zona, de menos a más.
    private static func lights(in region: CGRect) -> [Double] {
        guard let mini, let data = try? WindowSnapshot.png(of: mini), let bitmap = NSBitmapImageRep(data: data) else { return [] }
        let scale = CGFloat(bitmap.pixelsWide) / mini.frame.width
        var found: [Double] = []
        for y in stride(from: region.minY, to: region.maxY, by: 0.5) {
            for x in stride(from: region.minX, to: region.maxX, by: 0.5) {
                if let color = bitmap.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB) { found.append(color.greenComponent) }
            }
        }
        return found.sorted()
    }

    /// Only `switches`, `lastRow` and `returning`. `PRESTO_SELFTEST_ONLY=mini-room`.
    static func room() async {
        let hidArtwork = UIAutomation.miniPlayerHidesArtwork
        defer { UIAutomation.miniPlayerHidesArtwork = hidArtwork }
        UIAutomation.miniPlayerHidesArtwork = false
        PreviewSource.shared.play(PreviewData.track(42), in: .album(id: "3", library: false))
        await SelfTest.pause(900)
        await switches()
        await reopen(hover: true)
        await lastRow()
        await choose(item(.option))
        await returning()
    }

    /// Abajo del todo, la última canción de la cola se ve entera: con los dos tamaños, a cualquier alto de la ventana, con
    /// la letra ampliada, y con la cola corta y la larga. Y la letra de la canción tampoco se sale por abajo.
    private static func lastRow() async {
        startOver()
        let queue = model.queue
        defer { model.queue = queue }
        for percent in [100, 200] {
            UIAutomation.textSize = percent
            for isCompact in [false, true] {
                UIAutomation.miniPlayerHidesArtwork = isCompact
                UIAutomation.toggleMiniPlayerPanel("queue")
                await SelfTest.pause(700)
                let what = "al \(percent) %\(isCompact ? ", pequeño" : "")"
                for count in [3, 60] {
                    player.fillQueue(count)
                    for extra in [-400, 0, 90, 2000] as [CGFloat] {
                        await setHeight(extra)
                        guard let mini, let content = mini.contentView, let list = scrollViews(in: content).first(where: { $0.documentView is NSTableView }), let table = list.documentView as? NSTableView else {
                            check("\(what): hay cola", false)
                            continue
                        }
                        // Como con la rueda: hasta donde deje.
                        let clip = list.contentView
                        clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: CGPoint(x: 0, y: 1e6), size: clip.bounds.size)).origin)
                        list.reflectScrolledClipView(clip)
                        await SelfTest.pause(150)
                        let row = table.convert(table.rect(ofRow: table.numberOfRows - 1), to: nil), edge = list.convert(list.bounds, to: nil)
                        check("\(what), con \(count) canciones y \(Int(mini.frame.height)) de alto, la última se ve entera (le sobran \(Int(row.minY)) por abajo)", row.minY >= 0 && row.maxY <= edge.maxY && abs(edge.minY) < 1)
                        if count == 60, extra == 0 { SelfTest.shot("mini-cola-final-\(percent)\(isCompact ? "-pequeno" : "")", of: mini) }
                    }
                }
                await setHeight(0)
                UIAutomation.toggleMiniPlayerPanel("lyrics")
                await SelfTest.pause(700)
                let bottom = (mini?.contentView).flatMap { scrollViews(in: $0).first }.map { $0.convert($0.bounds, to: nil).minY }
                check("\(what), la letra acaba donde la ventana (\(bottom.map { "\($0)" } ?? "no está"))", bottom.map { abs($0) < 1 } == true)
                UIAutomation.toggleMiniPlayerPanel("lyrics")
                await SelfTest.pause(500)
            }
        }
        await resize("and back to the large artwork and the usual text", to: { $0 == 320 }) {
            UIAutomation.miniPlayerHidesArtwork = false
            UIAutomation.textSize = 100
        }
    }

    /// Every way of changing its size, one after another: the window goes straight to the new one.
    private static func switches() async {
        startOver()
        await reopen(hover: true)
        let isSmall = { (height: CGFloat) in height < 240 }, hasPanel = { (height: CGFloat) in height > 500 }
        for isAtTheEdge in [false, true] {
            if isAtTheEdge { await moveToTheEdge() }
            let place = isAtTheEdge ? ", at the bottom of the screen" : ""
            for (percent, large) in [(100, 320.0), (200, 480)] {
                if percent == 200 { await resize("the text at 200 %\(place)", to: { $0 == large }) { UIAutomation.textSize = percent } }
                await resize("the small row at \(percent) %\(place)", to: isSmall) { UIAutomation.miniPlayerHidesArtwork = true }
                await resize("the large artwork at \(percent) %\(place)", to: { $0 == large }) { UIAutomation.miniPlayerHidesArtwork = false }
            }
            await resize("the small row again\(place)", to: isSmall) { UIAutomation.miniPlayerHidesArtwork = true }
            let enlarged = size.height
            await resize("the text back at 100 %, with the small row\(place)", to: { $0 < enlarged }) { UIAutomation.textSize = 100 }
            await resize("the text at 200 %, with the small row\(place)", to: { $0 == enlarged }) { UIAutomation.textSize = 200 }
            await resize("the large artwork and the text at 100 % at once\(place)", to: { $0 == 320 }) {
                UIAutomation.miniPlayerHidesArtwork = false
                UIAutomation.textSize = 100
            }
            for panel in ["queue", "lyrics"] {
                await resize("the \(panel)\(place)", to: hasPanel) { UIAutomation.toggleMiniPlayerPanel(panel) }
                for percent in [100, 200] {
                    let height = size.height
                    if percent == 200 { await resize("the text at 200 %, with the \(panel)\(place)", to: { $0 > height }) { UIAutomation.textSize = percent } }
                    // The height stays, and the panel takes what the row leaves.
                    let whole = size.height
                    await resize("the small row at \(percent) %, with the \(panel)\(place)", to: { $0 == whole }) { UIAutomation.miniPlayerHidesArtwork = true }
                    await resize("the large artwork at \(percent) %, with the \(panel)\(place)", to: { $0 == whole }) { UIAutomation.miniPlayerHidesArtwork = false }
                }
                await resize("closing the \(panel) and the text at 100 % at once\(place)", to: { $0 == 320 }) {
                    UIAutomation.toggleMiniPlayerPanel(panel)
                    UIAutomation.textSize = 100
                }
            }
        }
        AppDelegate.parksWindows = true
        for isCompact in [true, false] {
            if mini != nil { await choose(item(.option)) }
            UIAutomation.miniPlayerHidesArtwork = isCompact
            let heights = HeightTrail()
            await choose(item(.option))
            await heights.settle { isCompact ? isSmall($0) : $0 == 320 }
            check("opening it with the \(isCompact ? "small row" : "large artwork"): straight to its height (\(heights.taken))", heights.isStraight)
        }
    }

    /// The next song, if this one ended half way, may have no lyrics to open.
    private static func startOver() {
        model.nowPlaying?.position = 0
        model.nowPlaying?.positionDate = .now
        model.actions.seek?(0)
    }

    /// Changes something and waits for the window to stop: it can only take one height, the last.
    private static func resize(_ what: String, to isRight: (CGFloat) -> Bool, _ change: () -> Void) async {
        let before = size.height, top = mini?.frame.maxY, heights = HeightTrail()
        change()
        await heights.settle(at: isRight)
        check("\(what): straight to its height (\(before) → \(heights.taken))", heights.isStraight && isRight(size.height))
        // Parked, the test moves it back to its corner.
        if !AppDelegate.parksWindows { check("without moving its top edge", mini?.frame.maxY == top) }
    }

    /// The small row, touching the bottom of the screen.
    private static func moveToTheEdge() async {
        AppDelegate.parksWindows = false
        await resize("the small row", to: { $0 < 240 }) { UIAutomation.miniPlayerHidesArtwork = true }
        guard let mini, let screen = mini.screen else { return check("it is on a screen", false) }
        mini.setFrameOrigin(NSPoint(x: mini.frame.minX, y: screen.visibleFrame.minY))
        await SelfTest.pause(300)
    }

    /// The heights the window takes, one by one, also those it has for an instant.
    @MainActor private final class HeightTrail {
        private(set) var taken: [CGFloat] = []
        private let before = size.height
        private var changed = ContinuousClock.now
        private var observer: (any NSObjectProtocol)?

        var isStraight: Bool { mini != nil && taken.allSatisfy { $0 == size.height } }

        init() {
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: nil, queue: nil) { [weak self] in
                let window = $0.object as? NSWindow
                MainActor.assumeIsolated { self?.note(window) }
            }
        }

        private func note(_ window: NSWindow?) {
            guard let window, window.identifier?.rawValue.hasPrefix(MiniPlayerScene.id) == true else { return }
            changed = .now
            if taken.last ?? before != window.frame.height { taken.append(window.frame.height) }
        }

        /// Until it has its toolbar, or not, and its height, and has kept them for a moment: a wrong height came after the right one.
        func settle(at isRight: (CGFloat) -> Bool) async {
            let start = ContinuousClock.now
            changed = start
            while ContinuousClock.now - start < .seconds(10), ContinuousClock.now - changed < .milliseconds(500) {
                if (mini?.toolbar?.isVisible == true) == UIAutomation.miniPlayerHidesArtwork || !isRight(size.height) { changed = .now }
                await SelfTest.pause(25)
            }
            observer.map(NotificationCenter.default.removeObserver)
        }
    }

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
    }

    /// Lo de siempre más `extra`, hasta donde deje la ventana, como arrastrando su borde de abajo.
    private static func setHeight(_ extra: CGFloat) async {
        guard let mini else { return }
        let height = min(max(mini.frame.height + extra, mini.contentMinSize.height, mini.minSize.height), mini.contentMaxSize.height, mini.maxSize.height)
        var frame = mini.frame
        frame.origin.y += frame.height - height
        frame.size.height = height
        mini.setFrame(frame, display: true)
        await SelfTest.pause(250)
    }

    private static func onTop() async {
        check("de fábrica es una ventana normal", mini?.level == .normal && onTopItem?.state == .off)
        await choose(onTopItem)
        check("«delante del resto» la pone a flotar en el acto, y se guarda", mini?.level == .floating && UIAutomation.miniPlayerStaysOnTop)
        await reopen(hover: true)
        check("y sigue al volver a abrirla", mini?.level == .floating)
        await choose(onTopItem)
        check("y se quita igual", mini?.level == .normal && !UIAutomation.miniPlayerStaysOnTop)
        // Sigue detrás de todo lo que tenga abierto quien usa el Mac.
        mini?.orderBack(nil)
    }

    /// Una sola letra para las dos ventanas: cerrar una no se la quita a la otra.
    private static func sharedLyrics() async {
        model.actions.next?()
        await SelfTest.pause(700)
        UIAutomation.toggleLyrics()
        await SelfTest.pause(600)
        // La primera ventana puede pedirla o tenerla ya en la caché; la segunda, nunca.
        let requests = player.lyrics.requests.count
        UIAutomation.toggleMiniPlayerPanel("lyrics")
        await SelfTest.pause(500)
        check("enseñar la letra también aquí no la vuelve a pedir (\(player.lyrics.requests.count - requests))", player.lyrics.requests.count == requests && model.lyrics.entryID == now?.id)
        UIAutomation.toggleMiniPlayerPanel("lyrics")
        await SelfTest.pause(300)
        check("cerrarla aquí no la quita de la principal", model.lyrics.entryID == now?.id && UIAutomation.isLyricsVisible)
        UIAutomation.toggleMiniPlayerPanel("lyrics")
        UIAutomation.toggleLyrics()
        await SelfTest.pause(700)
        check("cerrarla en la principal no la quita de aquí", model.lyrics.entryID == now?.id && UIAutomation.miniPlayerPanel == "lyrics")
        UIAutomation.toggleMiniPlayerPanel("lyrics")
        await SelfTest.pause(300)
        check("sin nadie que la enseñe, se suelta", model.lyrics.entryID == nil)
    }

    /// Lo que cuesta un título que no cabe mientras se mueve, con la ventana a la vista y sin que se vea.
    private static func longTitle() async {
        let song = now
        for (name, isVisible) in [("a la vista", true), ("con la ventana tapada", false)] {
            UIAutomation.isWindowVisible = false
            UIAutomation.isMiniPlayerVisible = isVisible
            model.nowPlaying?.title = "Una canción con un título que no cabe de ninguna manera, \(name)"
            model.nowPlaying?.artist = "Alguien y sus amigos de toda la vida"
            // Los dos segundos que espera antes de moverse.
            await SelfTest.pause(3000)
            BodyCount.reset()
            let start = SelfTest.cpuSeconds()
            await SelfTest.pause(5000)
            let cost = (SelfTest.cpuSeconds() - start) / 5 * 1000
            print("  procesador con un título que no cabe, \(name): \(cost.formatted(.number.precision(.fractionLength(1)))) ms por segundo, repintados \(BodyCount.counts)")
            check("el título \(isVisible ? "se mueve, y lo mueve el sistema" : "no se mueve")", isMarqueeMoving == isVisible)
            SelfTest.shot("mini-titulo-largo-\(isVisible ? "visto" : "tapado")", of: mini)
        }
        UIAutomation.isMiniPlayerVisible = true
        model.nowPlaying?.artist = "Alguien"
        for (name, title) in [("arabe", "أغنية بعنوان طويل جدا لا يتسع في هذا السطر أبدا"), ("siguiente", "Otra canción con un título que tampoco cabe de ninguna manera")] {
            await SelfTest.pause(3000)
            let wasMoving = isMarqueeMoving
            model.nowPlaying?.title = title
            await SelfTest.pause(300)
            check("el título siguiente sale parado, aunque el de antes estuviera en marcha", wasMoving && !isMarqueeMoving)
            SelfTest.shot("mini-titulo-\(name)-parado", of: mini)
            await SelfTest.pause(3500)
            SelfTest.shot("mini-titulo-\(name)-en-marcha", of: mini)
        }
        model.nowPlaying = song
    }

    private static var isMarqueeMoving: Bool {
        func all(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(all) }
        return mini?.contentView?.layer.map(all)?.contains { $0.animation(forKey: "marquee") != nil } == true
    }

    private static func repaints() async {
        // Las ventanas de otras apps pueden tapar o destapar esta a media medida, y entonces el
        // progreso se repinta con razón: esa medida no vale y se repite.
        nonisolated(unsafe) var occlusions = 0
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { _ in occlusions += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        for (name, isVisible, isPlaying) in [("sonando", true, true), ("sonando y tapado", false, true), ("en pausa", true, false)] {
            if now?.isPlaying != isPlaying { model.actions.togglePlayPause?() }
            var counts: [String: Int] = [:]
            for _ in 0..<5 {
                UIAutomation.isWindowVisible = false
                UIAutomation.isMiniPlayerVisible = isVisible
                await SelfTest.pause(700)
                occlusions = 0
                BodyCount.reset()
                let start = SelfTest.cpuSeconds()
                await SelfTest.pause(5000)
                counts = BodyCount.counts
                print("  procesador \(name): \(((SelfTest.cpuSeconds() - start) / 5 * 1000).formatted(.number.precision(.fractionLength(1)))) ms por segundo, repintados \(counts)")
                if occlusions == 0 { break }
                print("  otra ventana la ha tapado o destapado (\(occlusions)): se repite")
            }
            let ticks = counts["MiniPlayerProgress"] ?? 0
            if BodyCount.isEnabled || BodyCount.countsInRelease {
                check("\(name), \(isVisible && isPlaying ? "solo se repinta el progreso, una vez por segundo" : "no se repinta nada")", counts.count <= 1 && (isVisible && isPlaying ? (4...6).contains(ticks) : counts.isEmpty))
            }
        }
        UIAutomation.isMiniPlayerVisible = true
        model.actions.togglePlayPause?()
    }

    private static func textSizes() async {
        for percent in [100, 150, 200] {
            UIAutomation.textSize = percent
            for isCompact in [false, true] {
                UIAutomation.miniPlayerHidesArtwork = isCompact
                await SelfTest.pause(600)
                let bounds = CGRect(origin: .zero, size: size)
                let inside = elements().filter { [kAXButtonRole, kAXSliderRole, kAXStaticTextRole].contains($0.role) && !$0.label.isEmpty }
                let outside = inside.filter { !bounds.insetBy(dx: -1, dy: -1).contains($0.frame) }.map { "\($0.label) \($0.frame)" }
                check("al \(percent) %\(isCompact ? ", pequeño," : "") cabe todo en la ventana (\(Int(size.width))×\(Int(size.height)))\(outside.isEmpty ? "" : ", menos \(outside)")", inside.count >= 4 && outside.isEmpty)
                SelfTest.shot("mini-\(percent)\(isCompact ? "-pequeno" : "")", of: mini)
            }
        }
        UIAutomation.miniPlayerHidesArtwork = false
        UIAutomation.textSize = 100
        await SelfTest.pause(400)
        // Las dos ventanas vigilan ⌘=: solo puede contar una.
        SelfTest.command("=", code: 24)
        await SelfTest.pause(300)
        check("⌘= amplía un solo paso (\(UIAutomation.textSize))", UIAutomation.textSize == 110)
        UIAutomation.textSize = 100
        await SelfTest.pause(300)
    }

    private static func withoutMainWindow() async {
        let entry = now?.id
        UIAutomation.toggleMiniPlayerPanel("lyrics")
        await SelfTest.pause(500)
        let wasFollowing = UIAutomation.isFollowingSidebar
        main?.close()
        await SelfTest.pause(900)
        check("cerrada, la principal deja de escuchar si cambia la cuenta: lo mira al reabrirse", wasFollowing && !UIAutomation.isFollowingSidebar)
        check("cerrar la principal no cierra el minirreproductor ni la app", main == nil && mini != nil)
        check("ni para la música", now?.id == entry && now?.isPlaying == true)
        check("ni quita la letra de aquí", model.lyrics.entryID == entry)
        UIAutomation.toggleMiniPlayerPanel("lyrics")
        await SelfTest.pause(300)
        await notices()
        check("⇧⌘M se llama ahora «cambiar desde»", item(.shift)?.title != item(.option)?.title && item(.option)?.state == .on)

        if let mini { SelfTest.inWindow(mini) { SelfTest.command("=", code: 24) } }
        await SelfTest.pause(300)
        check("⌘= también amplía sin la principal (\(UIAutomation.textSize))", UIAutomation.textSize == 110)
        UIAutomation.textSize = 100

        // Lo mismo que hace el sistema al pulsar el icono del Dock.
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
            targetDescriptor: .currentProcess(), returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
        )
        _ = try? event.sendEvent(options: .noReply, timeout: 1)
        await SelfTest.pause(900)
        check("un clic en el Dock trae la principal", main != nil)
        check("y vuelve a escuchar", UIAutomation.isFollowingSidebar)
        main?.close()
        await SelfTest.pause(500)
        await choose(menuItem { $0.keyEquivalent == "0" && $0.keyEquivalentModifierMask.intersection([.command, .shift]) == .command })
        check("y Ventana ▸ Presto (⌘0), también", main != nil && mini != nil)
        SelfTest.shot("principal-reabierta", of: main)
        let texts = main.map { window in SelfTest.inWindow(window) { SelfTest.accessibleElements() } }?.count ?? 0
        check("con la página en la que estaba (\(UIAutomation.currentRoute.map { "\($0)" } ?? "-"), \(texts) elementos)", UIAutomation.currentRoute == .album(id: "3", library: false) && texts > 50)

        await choose(item(.shift))
        check("⇧⌘M desde el minirreproductor vuelve a la principal", main != nil && mini == nil)
        await choose(item(.shift))
        check("y otra vez cambia al minirreproductor", main == nil && mini != nil)
        check("sin que haya dejado de sonar", now?.id == entry && now?.isPlaying == true)
        await choose(item(.shift))
    }

    private static let returnLabels = ["Switch from MiniPlayer", "Cambiar desde minirreproductor"]

    /// Cerrarlo trae la principal si estaba cerrada, como en Música, y su botón de volver la trae siempre.
    private static func returning() async {
        if mini != nil { await choose(item(.option)) }
        UIAutomation.simulatesHover = true
        let entry = now?.id, route = UIAutomation.currentRoute
        main?.setContentSize(CGSize(width: 1180, height: 760))
        await SelfTest.pause(500)
        let before = main?.frame.size ?? .zero
        func isBack() -> Bool { main?.frame.size == before && mini == nil && UIAutomation.currentRoute == route && !UIAutomation.isLyricsFullScreen && now?.id == entry && now?.isPlaying == true }
        func close() async { mini?.performClose(nil); await SelfTest.pause(900) }
        func press() async {
            guard let button = elements().first(where: { $0.role == kAXButtonRole && returnLabels.contains($0.label) }) else { return check("hay botón de volver", false) }
            check("el botón de volver está dentro de la ventana y se puede pulsar (\(button.frame))", CGRect(origin: .zero, size: size).contains(button.frame) && button.frame.width >= 20)
            guard let root = mini?.contentView?.superview, let found = AccessibleElement.find(in: root, { returnLabels.contains($0.label) }).first else { return }
            found.press()
            await SelfTest.pause(900)
        }

        // Desde la letra a pantalla completa, que es por donde se llega.
        UIAutomation.toggleLyricsFullScreen()
        await SelfTest.pause(500)
        await choose(item(.shift))
        check("al venir desde la letra a pantalla completa queda solo este", main == nil && mini != nil)
        await close()
        check("cerrarlo trae la principal, en su página y su tamaño, sin la letra encima y sin parar la música (\(main?.frame.size ?? .zero), antes \(before))", isBack())

        await pressWhileRising(0)
        check("the close button turns it around while it is still rising", main != nil && mini == nil && !UIAutomation.isLyricsFullScreen)
        await pressWhileRising(1)
        check("and the one next to it goes to the mini player", main == nil && mini != nil)
        await close()
        check("which brings the main window back, without it on top", isBack())

        for isCompact in [false, true] {
            UIAutomation.miniPlayerHidesArtwork = isCompact
            await choose(item(.shift))
            SelfTest.shot("mini-volver\(isCompact ? "-pequeno" : "")", of: mini)
            await press()
            check("el botón de volver\(isCompact ? ", pequeño," : "") también", isBack())
        }
        UIAutomation.miniPlayerHidesArtwork = false

        await choose(item(.shift))
        await choose(item(.option))
        check("y cerrarlo con ⌥⌘M", isBack())

        await reopen(hover: true)
        let page = main
        await close()
        check("con la principal abierta, solo se cierra él", isBack() && main === page)

        await reopen(hover: true)
        main?.miniaturize(nil)
        await SelfTest.pause(1200)
        await close()
        check("minimizada, se queda minimizada", mini == nil && page?.isMiniaturized == true)
        await choose(item(.option))
        await press()
        check("y el botón de volver la saca del Dock", page?.isMiniaturized == false && isBack())

        await reopen(hover: true)
        // Lo que hace «Cerrar todo»: las dos en la misma vuelta.
        main?.performClose(nil)
        mini?.performClose(nil)
        await SelfTest.pause(900)
        check("cerrar todas las ventanas no vuelve a abrir ninguna", main == nil && mini == nil)
        await choose(menuItem { $0.keyEquivalent == "0" && $0.keyEquivalentModifierMask.intersection([.command, .shift]) == .command })
        main?.orderBack(nil)
        if let main { SelfTest.window = main }
    }

    /// Con la principal cerrada, lo que pasa con las órdenes de «…» se ve aquí. No cabe encima: la ventana crece.
    private static func notices() async {
        let library = PreviewSource.shared.library, message = "No se ha podido cambiar “Sugerir menos”, y puede que la canción ya no sea favorita."
        for isCompact in [false, true] {
            UIAutomation.miniPlayerHidesArtwork = isCompact
            await SelfTest.pause(500)
            let before = size, top = mini?.frame.maxY
            library.tell(LibraryNotice(message: message))
            await SelfTest.pause(700)
            let notice = elements().first { $0.label == message }
            check("el aviso sale en el minirreproductor\(isCompact ? ", también pequeño," : "") y cabe (\(size), \(notice.map { "\($0.frame)" } ?? "no está"))",
                  notice.map { CGRect(origin: .zero, size: size).contains($0.frame) && $0.frame.minY >= before.height - 1 } == true && size.width == before.width && mini?.frame.maxY == top)
            SelfTest.shot("mini-aviso\(isCompact ? "-pequeno" : "")", of: mini)
            if let notice { await click(CGPoint(x: notice.frame.midX, y: notice.frame.midY)) }
            await SelfTest.pause(600)
            check("pulsarlo lo quita y la ventana vuelve a su tamaño (\(size))", size == before && !elements().contains { $0.label == message })
        }
        UIAutomation.miniPlayerHidesArtwork = false
        await SelfTest.pause(500)
    }

    private static func closing() async {
        for hover in [true, false] {
            await reopen(hover: hover)
            UIAutomation.trackMiniPlayer()
            if hover {
                UIAutomation.toggleMiniPlayerPanel("lyrics")
                UIAutomation.toggleMiniPlayerVolume()
                await SelfTest.pause(500)
            }
            check("abierto otra vez", mini != nil && UIAutomation.isMiniPlayerAlive)
            mini?.performClose(nil)
            await SelfTest.pause(900)
            check("cerrado \(hover ? "con los controles a la vista" : "sin controles"), su estado ya no existe", !UIAutomation.isMiniPlayerAlive)
        }
        check("⌘W lo cierra aunque su botón esté escondido", mini == nil && !UIAutomation.isMiniPlayerOpen)
        BodyCount.reset()
        await SelfTest.pause(2500)
        check("ni se repinta nada suyo (\(BodyCount.counts))", !BodyCount.counts.keys.contains { $0.hasPrefix("MiniPlayer") })
        check("y la música sigue", now?.isPlaying == true)
        print("  memoria con él cerrado: \(Int(MemoryProbe.footprintMB())) MB")
        if let main { SelfTest.window = main }
    }

    /// Opens «Now Playing» and clicks one of its two buttons near the top, where it is slow enough to hit.
    private static func pressWhileRising(_ index: Int) async {
        guard let main else { return check("there is a main window", false) }
        UIAutomation.toggleLyricsFullScreen()
        for _ in 0..<400 {
            let buttons = UIAutomation.risingButtons
            if buttons.count == 2, buttons[index].y < 90 {
                check("it is still on its way (\(Int(buttons[index].y)) points from the top)", buttons[index].y > 30)
                SelfTest.inWindow(main) { SelfTest.click(x: buttons[index].x, y: buttons[index].y) }
                break
            }
            await SelfTest.pause(2)
        }
        await SelfTest.pause(1200)
    }

    // MARK: Ayudas

    private static var size: CGSize { mini?.frame.size ?? .zero }

    /// `simulatesHover` solo cuenta para lo que se pinta después de ponerlo.
    private static func reopen(hover: Bool) async {
        if mini != nil { await choose(item(.option)) }
        UIAutomation.simulatesHover = hover
        await choose(item(.option))
        await UIAutomation.waitForArtwork()
        UIAutomation.isMiniPlayerVisible = true
        mini?.orderBack(nil)
    }

    /// Lo abre o lo cierra, para otras partes de la prueba.
    static func toggle() async { await choose(item(.option)) }

    private static func menuItem(_ matches: (NSMenuItem) -> Bool) -> NSMenuItem? {
        for menu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
            menu.delegate?.menuNeedsUpdate?(menu)
            if let item = menu.items.first(where: matches) { return item }
        }
        return nil
    }

    private static func item(_ modifier: NSEvent.ModifierFlags) -> NSMenuItem? {
        menuItem { $0.keyEquivalent.lowercased() == "m" && $0.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control]) == [.command, modifier] }
    }

    /// «Mantener delante», la primera del grupo que sigue a «cambiar».
    private static var onTopItem: NSMenuItem? {
        // Entre medias está «Ahora suena».
        guard let swap = item(.shift), let menu = swap.menu else { return nil }
        return menu.items.dropFirst(menu.index(of: swap) + 1).filter { !$0.isSeparatorItem }.dropFirst().first
    }

    private static func choose(_ item: NSMenuItem?) async {
        guard let item, let menu = item.menu else { return check("la orden de menú existe", false) }
        menu.performActionForItem(at: menu.index(of: item))
        await SelfTest.pause(900)
    }

    private static func elements() -> [SelfTest.Element] {
        guard let mini else { return [] }
        return SelfTest.inWindow(mini) { SelfTest.accessibleElements() }
    }

    private static func transportButtons() -> [CGPoint] {
        let names = ["Previous", "Anterior", "Pause", "Pausa", "Play", "Reproducir", "Next", "Siguiente"]
        return elements().filter { $0.role == kAXButtonRole && names.contains($0.label) }.sorted { $0.frame.minX < $1.frame.minX }.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }
    }

    private static func click(_ point: CGPoint) async {
        guard let mini else { return }
        SelfTest.inWindow(mini) { SelfTest.click(x: point.x, y: point.y) }
        await SelfTest.pause(250)
    }
}
