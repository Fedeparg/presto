import AppKit
import Lyrics
import Metrics
import PrestoUI

/// Parte de la prueba automática dedicada a la letra: panel, salto al pulsar, scroll a mano,
/// cambios de canción, memoria y procesador. Ventana de 1326 × 826.
@MainActor
enum LyricsSelfTest {
    private static var player: PreviewPlayer { .shared }
    private static var model: PlayerBarModel { PreviewPlayer.shared.model }
    private static var now: NowPlaying? { model.nowPlaying }

    /// El botón de la letra. Con el panel abierto está en el mismo sitio.
    private static let button = CGPoint(x: 982, y: 780)
    private static let pageViews = ["PageView", "DetailPage", "TrackRowView", "TrackLeadingCell"]

    /// Las letras que ya se habían pedido al empezar.
    private static var asked = 0

    static func run() async {
        print("\nLetra:")
        UIAutomation.isWindowVisible = true
        player.lyrics.forced = nil
        // Otra parte de la autoprueba puede haber abierto ya alguna letra.
        asked = player.lyrics.requests.count
        UIAutomation.disablesAnimations = true
        defer { UIAutomation.disablesAnimations = false }
        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(900)
        // Play del álbum: empieza por la primera, con letra por sílabas.
        SelfTest.click(x: 663, y: 304)
        await SelfTest.pause(900)
        SelfTest.check("con la letra cerrada no se pide ninguna", player.lyrics.requests.count == asked && model.lyrics.entryID == nil)
        await panel()
        await follow()
        await songs()
        await cost()
        await memory()
        await fullScreen()
        UIAutomation.isWindowVisible = false
    }

    private static func panel() async {
        let paints = count("page.paint")
        BodyCount.reset()
        SelfTest.click(x: button.x, y: button.y)
        await SelfTest.pause(600)
        SelfTest.check("el botón abre la letra", UIAutomation.isLyricsVisible && lines != nil)
        SelfTest.check("abrirla no vuelve a cargar la página", count("page.paint") == paints)
        // Una vez por fotograma mientras se desliza el panel (20-22 medidas): `DetailPage` lee el
        // `pageLayout` entero. Con solo `pageLayout.isWide` son 0, y entonces el tope puede ser 0.
        SelfTest.checkFewBodies("DetailPage", atMost: 30, "abrir la letra repinta la página lo de siempre")
        report("abrir la letra (sin caché)")
        print("  abrir la letra sin caché (150 ms de «red» incluidos): \(format(times("lyrics.paint").last ?? -1)) ms")
        SelfTest.shot("letra")

        SelfTest.click(x: button.x, y: button.y)
        await SelfTest.pause(300)
        SelfTest.check("el mismo botón la cierra y la suelta", !UIAutomation.isLyricsVisible && model.lyrics.entryID == nil)
        var opened: [Double] = []
        for _ in 0..<10 {
            UIAutomation.toggleLyrics()
            await SelfTest.pause(150)
            opened.append(times("lyrics.paint").last ?? -1)
            UIAutomation.toggleLyrics()
            await SelfTest.pause(120)
        }
        print("  abrir la letra en caché, hasta pintada: mediana \(format(opened.sorted()[5])) ms, máximo \(format(opened.max()!)) ms")
        SelfTest.check("de la caché no se vuelve a pedir (\(player.lyrics.requests.dropFirst(asked)))", player.lyrics.requests.count == asked + 1)

        SelfTest.click(x: button.x, y: button.y)
        await SelfTest.pause(400)
        SelfTest.click(x: 1018, y: 780)
        await SelfTest.pause(400)
        SelfTest.check("abrir la cola cierra la letra", UIAutomation.isQueueVisible && !UIAutomation.isLyricsVisible)
        SelfTest.click(x: button.x, y: button.y)
        await SelfTest.pause(600)
        SelfTest.check("y abrir la letra cierra la cola", UIAutomation.isLyricsVisible && !UIAutomation.isQueueVisible)
    }

    private static func follow() async {
        guard let scroll else { return SelfTest.check("se encuentra la lista de la letra", false) }
        model.actions.seek?(0)
        seek(to: 20)
        await SelfTest.pause(900)
        let atTwenty = scroll.contentView.bounds.minY
        seek(to: 60)
        await SelfTest.pause(900)
        SelfTest.check("el scroll sigue a la canción (\(Int(atTwenty)) → \(Int(scroll.contentView.bounds.minY)))", scroll.contentView.bounds.minY > atTwenty + 100)
        SelfTest.shot("letra-siguiendo")

        // Pulsar una línea por debajo de la que suena.
        let before = now?.elapsed(at: .now) ?? 0
        let seeks = player.log.filter { $0.hasPrefix("seek") }.count
        SelfTest.click(x: 1180, y: 420)
        await SelfTest.pause(700)
        let position = now?.elapsed(at: .now) ?? 0
        let starts = lines?.map { Double($0.start) / 1000 } ?? []
        SelfTest.check(
            "pulsar una línea salta a su principio (\(format(before)) → \(format(position)) s)",
            player.log.filter { $0.hasPrefix("seek") }.count == seeks + 1 && position > before && starts.contains { position - $0 >= 0 && position - $0 < 1.2 }
        )

        let following = scroll.contentView.bounds.minY
        await wheel(scroll, delta: 600)
        await SelfTest.pause(500)
        let moved = scroll.contentView.bounds.minY
        SelfTest.check("la rueda mueve la lista (\(Int(following)) → \(Int(moved)))", moved > following + 300)
        await SelfTest.pause(2500)
        SelfTest.check("y la canción no la recupera al cambiar de línea (\(Int(scroll.contentView.bounds.minY)))", abs(scroll.contentView.bounds.minY - moved) < 2)
        await SelfTest.pause(2200)
        SelfTest.check("pasados unos segundos vuelve a seguir (\(Int(scroll.contentView.bounds.minY)))", scroll.contentView.bounds.minY < moved - 100)
    }

    private static func songs() async {
        let paints = count("page.paint")
        BodyCount.reset()
        model.actions.next?()
        await SelfTest.pause(900)
        SelfTest.check("cambiar de canción pide la nueva", player.lyrics.requests.last == "track-43" && model.lyrics.entryID == now?.id && lines != nil)
        SelfTest.check("sin repintar la página", count("page.paint") == paints && ["PageView", "DetailPage", "TrackRowView"].allSatisfy { BodyCount.counts[$0] == nil })
        report("cambiar de canción con la letra abierta")
        SelfTest.shot("letra-por-linea")

        model.actions.next?()
        await SelfTest.pause(900)
        SelfTest.check("letra estática", state == "static")
        SelfTest.shot("letra-estatica")
        player.lyrics.forced = PreviewLyrics.Kind.none
        model.actions.next?()
        await SelfTest.pause(900)
        SelfTest.check("canción sin letra (\(now?.trackIDs.first ?? "-"): \(state))", state == "unavailable")
        SelfTest.shot("letra-sin-letra")

        player.lyrics.forced = .fail
        model.actions.next?()
        await SelfTest.pause(900)
        SelfTest.check("error", state == "failed")
        SelfTest.shot("letra-error")
        player.lyrics.forced = .word
        model.actions.showLyrics?()
        await SelfTest.pause(600)
        SelfTest.check("y reintentar la carga", state == "word")
    }

    /// Lo que gasta con la letra a la vista, oculta y en pausa. La barra va incluida.
    private static func cost() async {
        UIAutomation.open(.album(id: "3", library: false))
        SelfTest.click(x: 663, y: 304)
        await SelfTest.pause(900)
        seek(to: 15)
        for (name, isVisible, isPlaying) in [("con la letra a la vista", true, true), ("con la ventana oculta", false, true), ("en pausa", true, false)] {
            UIAutomation.isWindowVisible = isVisible
            if now?.isPlaying != isPlaying { model.actions.togglePlayPause?() }
            await SelfTest.pause(800)
            BodyCount.reset()
            let start = cpuSeconds()
            await SelfTest.pause(20_000)
            let cost = (cpuSeconds() - start) / 20 * 1000
            print("  procesador \(name): \(format(cost)) ms por segundo\(BodyCount.isEnabled ? ", repintados en 20 s \(BodyCount.counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" })" : "")")
            if BodyCount.isEnabled {
                let repaints = BodyCount.counts.filter { $0.key != "PlaybackLine" }
                SelfTest.check(name, isVisible && isPlaying ? (BodyCount.counts["SungText"] ?? 0) > 10 && BodyCount.counts["LyricsScroller"] == nil : repaints.isEmpty)
            }
        }
        UIAutomation.isWindowVisible = true
        model.actions.togglePlayPause?()
        // La referencia: la misma canción sonando con la letra cerrada (solo la barra).
        UIAutomation.toggleLyrics()
        await SelfTest.pause(800)
        let start = cpuSeconds()
        await SelfTest.pause(20_000)
        print("  procesador con la letra cerrada: \(format((cpuSeconds() - start) / 20 * 1000)) ms por segundo")
        UIAutomation.toggleLyrics()
        await SelfTest.pause(600)
    }

    private static func memory() async {
        if UIAutomation.isLyricsVisible { UIAutomation.toggleLyrics() }
        await SelfTest.pause(1500)
        var readings: [String] = []
        for _ in 0..<3 {
            let closed = MemoryProbe.footprintMB()
            UIAutomation.toggleLyrics()
            await SelfTest.pause(600)
            // Recorrerla entera, para que se creen todas las líneas.
            for second in stride(from: 10.0, to: 190, by: 15) {
                seek(to: second)
                await SelfTest.pause(120)
            }
            await SelfTest.pause(800)
            let open = MemoryProbe.footprintMB()
            UIAutomation.toggleLyrics()
            await SelfTest.pause(1500)
            readings.append("\(format(closed)) → \(format(open)) → \(format(MemoryProbe.footprintMB()))")
        }
        print("  memoria, cerrada → abierta y recorrida → cerrada (MB): \(readings.joined(separator: "; "))")
    }

    private static func fullScreen() async {
        if !UIAutomation.isLyricsVisible { UIAutomation.toggleLyrics() }
        await SelfTest.pause(600)
        let closed = MemoryProbe.footprintMB()
        let paints = count("page.paint")
        BodyCount.reset()
        // El botón de la esquina del panel.
        SelfTest.click(x: 1301, y: 725)
        await SelfTest.pause(1500)
        SelfTest.check("el botón del panel abre la pantalla completa", UIAutomation.isLyricsFullScreen && lines != nil)
        SelfTest.check("sin volver a cargar la página ni repintar sus filas", count("page.paint") == paints && pageViews.filter { $0 != "DetailPage" }.allSatisfy { BodyCount.counts[$0] == nil })
        SelfTest.checkFewBodies("DetailPage", atMost: 30, "retirar el panel repinta la página lo de siempre")
        report("abrir la pantalla completa")
        print("  abrir la pantalla completa, hasta la letra pintada: \(format(times("lyrics.paint").last ?? -1)) ms")
        print("  memoria a pantalla completa: \(format(closed)) → \(format(MemoryProbe.footprintMB())) MB")
        SelfTest.shot("pantalla-completa")
        // Pulsar la línea de progreso a un cuarto: un solo salto, al soltar.
        let seeks = player.log.filter { $0.hasPrefix("seek") }.count
        SelfTest.click(x: 56 + 500 * 0.25, y: 690)
        await SelfTest.pause(400)
        let jumps = player.log.filter { $0.hasPrefix("seek") }.dropFirst(seeks)
        SelfTest.check("la línea de progreso salta una vez (\(Array(jumps)))", jumps.count == 1 && abs((Double(jumps.first?.split(separator: " ").last ?? "") ?? 0) - 0.25) < 0.02)

        // La barra lateral queda debajo: ahí no se puede pulsar nada.
        let content = SelfTest.window.contentView!
        let hit = content.hitTest(CGPoint(x: 80, y: content.bounds.height - 101))
        var view = hit
        while let current = view, !(current is NSTableView) { view = current.superview }
        SelfTest.check("tapa la barra lateral (\(hit.map { String(describing: type(of: $0)) } ?? "-"))", view == nil)

        for (name, isPlaying) in [("a pantalla completa", true), ("a pantalla completa en pausa", false)] {
            if now?.isPlaying != isPlaying { model.actions.togglePlayPause?() }
            await SelfTest.pause(800)
            BodyCount.reset()
            let start = cpuSeconds()
            await SelfTest.pause(10_000)
            print("  procesador \(name): \(format((cpuSeconds() - start) / 10 * 1000)) ms por segundo")
            if !isPlaying, BodyCount.isEnabled { SelfTest.check("en pausa no se repinta nada", BodyCount.counts.isEmpty) }
        }
        // Lo que oye alguien con VoiceOver en la línea de progreso: el tiempo, no un tanto por uno.
        let spoken = SelfTest.accessibleElements().filter { $0.role == kAXSliderRole && $0.frame.minY > 600 }.map(\.value)
        SelfTest.check("la línea de progreso dice por dónde va (\(spoken))", spoken.contains { $0.wholeMatch(of: /\d+:\d\d/) != nil })
        model.actions.togglePlayPause?()
        await SelfTest.pause(300)

        // Esc.
        SelfTest.key("\u{1B}", code: 53)
        await SelfTest.pause(600)
        if UIAutomation.isLyricsFullScreen {
            print("  (Esc no ha llegado, con la app sin activar; se cierra con el botón)")
            SelfTest.click(x: 234, y: 26)
            await SelfTest.pause(600)
        }
        SelfTest.check("se cierra y vuelve el panel", !UIAutomation.isLyricsFullScreen && UIAutomation.isLyricsVisible && lines != nil)
        UIAutomation.toggleLyrics()
        await SelfTest.pause(1500)
        print("  memoria con todo cerrado: \(format(MemoryProbe.footprintMB())) MB")
    }

    // MARK: Ayudas

    private static var lines: Lyrics.Lines? {
        if case .ready(let lyrics) = model.lyrics.state { lyrics.lines } else { nil }
    }

    private static var state: String {
        switch model.lyrics.state {
        case .loading: "loading"
        case .unavailable: "unavailable"
        case .failed: "failed"
        case .ready(let lyrics): lyrics.timing == .unsynced ? "static" : lyrics.timing == .line ? "line" : "word"
        }
    }

    private static func seek(to seconds: TimeInterval) {
        guard var song = now, let duration = song.duration else { return }
        song.position = seconds
        song.positionDate = .now
        model.nowPlaying = song
        model.actions.seek?(seconds / duration)
    }

    private static var scroll: NSScrollView? {
        func all(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        // La cola, recién cerrada, sigue creada debajo: la letra es la de encima.
        return all(SelfTest.window.contentView!).last { abs($0.frame.width - 270) < 2 }
    }

    /// Gira la rueda sobre la lista. El evento va directo a ella: por la aplicación, una ventana
    /// sin componer no desplaza con eventos fabricados.
    private static func wheel(_ scroll: NSScrollView, delta: Int32) async {
        for _ in 0..<6 {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -delta / 6, wheel2: 0, wheel3: 0),
                  let event = NSEvent(cgEvent: cg) else { return }
            scroll.scrollWheel(with: event)
            await SelfTest.pause(16)
        }
    }

    private static func count(_ name: String) -> Int { Metrics.recent.filter { $0.name == name }.count }
    private static func times(_ name: String) -> [Double] { Metrics.recent.filter { $0.name == name }.map(\.milliseconds) }
    private static func format(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }

    private static func report(_ action: String) {
        guard BodyCount.isEnabled else { return }
        print("  body evaluados al \(action): \(BodyCount.counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
    }

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }
}
