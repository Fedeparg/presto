import AppKit
import AVFoundation
import Darwin
import Foundation
import Metrics
import PrestoUI

/// Lo que gasta la app delante y sin tocar nada: instrucciones y tiempo de procesador por segundo, y
/// cuántas veces se evalúa cada vista mientras tanto. `PRESTO_SELFTEST_ONLY=reposo`.
///
/// Para comparar dos versiones valen las **instrucciones**: los milisegundos cambian al doble según lo
/// ocupado que esté el Mac y en qué núcleos caiga. `PRESTO_IDLE_ROUNDS` (3) y `PRESTO_IDLE_SECONDS` (5)
/// dicen cuántas tandas y de cuánto; se da la mediana. `PRESTO_IDLE_CASES=vista,inicio,reproductor,barras,letra`
/// elige cuáles, y `PRESTO_IDLE_VARIANTS=1` mide el reproductor a solas (con la canción sonando) con menos
/// vídeos, menos fotogramas, otras resoluciones y sin capa. El análisis, en `docs/fases/fase-8-dieta-reposo.md`.
///
/// La prueba entera lo pasa en corto: una tanda de tres segundos, solo para las comprobaciones.
@MainActor
enum IdleCostSelfTest {
    private static var settings: MotionSettings { .shared }
    private static var model: PlayerBarModel { PreviewPlayer.shared.model }
    private static var isQuick = false
    private static var rounds = 3
    private static var seconds = 5
    /// Los decodificadores de vídeo que ya había al abrir la app: son de otras. Se apuntan entonces y no al
    /// llegar aquí, que en la prueba entera las partes de antes ya han abierto los suyos.
    private static var otherDecoders: Set<pid_t> = []

    /// Al abrir la app, antes de que mueva ningún vídeo.
    static func noteOtherDecoders() { otherDecoders = Set(MemoryProbe.pids(named: "VTDecoderXPCService")) }

    static func run(quick: Bool = false) async {
        let environment = ProcessInfo.processInfo.environment
        isQuick = quick
        rounds = quick ? 1 : environment["PRESTO_IDLE_ROUNDS"].flatMap(Int.init) ?? 3
        seconds = quick ? 3 : environment["PRESTO_IDLE_SECONDS"].flatMap(Int.init) ?? 5
        print(quick ? "\nGasto en reposo (en corto; para las cifras, PRESTO_SELFTEST_ONLY=reposo):" : "\nGasto en reposo (mediana de \(rounds) tandas de \(seconds) s):")
        // Como con la app delante, aunque la ventana esté detrás.
        settings.treatsAppAsActive = true
        UIAutomation.ignoresOcclusion = true
        UIAutomation.isWindowVisible = true
        UIAutomation.isAppActive = true
        settings.lowPowerOverride = false
        settings.endMemoryPause()
        // Siempre la misma canción, con letra por sílabas, se venga de donde se venga.
        PreviewPlayer.shared.prepare(environment: [:])
        PreviewPlayer.shared.lyrics.forced = .word
        defer {
            settings.treatsAppAsActive = false
            settings.lowPowerOverride = nil
            UIAutomation.isAppActive = nil
            PreviewPlayer.shared.lyrics.forced = nil
        }
        _ = await PreviewMotion.video(for: MotionSource(kind: .album, id: PreviewMotion.id))
        _ = await PreviewMotion.video(for: MotionSource(kind: .playlist, id: PreviewMotion.mixPrefix))
        _ = await PreviewMotion.video(for: MotionSource(kind: .playlist, id: PreviewMotion.smallMix))

        let cases = environment["PRESTO_IDLE_CASES"].map { Set($0.split(separator: ",").map(String.init)) }
        func wants(_ name: String) -> Bool { cases?.contains(name) ?? true }
        if wants("vista") { await outOfSight() }
        if wants("inicio") { await home() }
        if wants("reproductor"), !quick { await playerAlone() }
        if wants("barras") { await equalizer() }
        if wants("letra") { await lyrics() }
        play(false)
    }

    // MARK: Casos

    /// Que no se decodifique nada que no se ve, esté Inicio como esté desplazado.
    private static func outOfSight() async {
        guard settings.isEnabled else { return }
        play(false)
        await goHome()
        await wait(8000) { videoLayers().count(where: \.isPlaying) >= 4 }
        SelfTest.check("arriba del todo hay carátulas en marcha (\(videoLayers().count(where: \.isPlaying)))", videoLayers().count(where: \.isPlaying) >= 4)
        func check(_ moment: String) async {
            // Lo que sale de la vista se para en el acto y se suelta a los dos segundos.
            await SelfTest.pause(700)
            await wait(6000) { hiddenVideos().isEmpty }
            SelfTest.check("\(moment), no se mueve ninguna carátula que no se ve (\(videoLayers().count(where: \.isPlaying)) en marcha, ocultas \(hiddenVideos()))", hiddenVideos().isEmpty)
        }
        for offset in [300.0, 700] {
            SelfTest.scrollPage(to: offset)
            await check("bajando \(Int(offset)) puntos")
        }
        SelfTest.scrollPage(to: 0)
        await SelfTest.pause(1000)
        // La fila de recomendaciones, hacia la derecha: las primeras tarjetas quedan bajo la barra lateral.
        func all(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        let shelf = all(SelfTest.window.contentView!).first { $0.frame.height > 200 && $0.frame.height < 600 && $0.frame.width > 600 }
        SelfTest.check("se encuentra la fila de recomendaciones", shelf != nil)
        if let shelf {
            for offset in [600.0, 900] {
                shelf.contentView.scroll(to: CGPoint(x: offset - shelf.contentInsets.left, y: shelf.contentView.bounds.minY))
                shelf.reflectScrolledClipView(shelf.contentView)
                await check("con la fila a \(Int(offset)) puntos")
            }
        }
    }

    private static func home() async {
        play(false)
        // Que los topes a cero de abajo no pasen porque nadie cuente.
        BodyCount.reset()
        await goHome()
        if BodyCount.isEnabled {
            let watched = ["SidebarView", "ContentArea", "AnimatedArtwork"], missing = watched.filter { BodyCount.counts[$0] == nil }
            SelfTest.check("el recuento funciona: cambiar de sección evalúa la barra lateral, la página y las carátulas (faltan: \(missing))", missing.isEmpty)
        }
        // Cuatro mezclas en la fila grande y una en la normal.
        if settings.isEnabled {
            await wait(8000) { settings.videos.count >= 5 && settings.videos.allSatisfy(\.isPlaying) }
        }
        await SelfTest.pause(isQuick ? 1500 : 3000)
        let count = settings.videos.count(where: \.isPlaying)
        let moving = await measure("Inicio, carátulas en marcha, en pausa")
        if settings.isEnabled {
            SelfTest.check("se ha medido con las carátulas en marcha (\(count))", count >= 5)
            SelfTest.check("y se ve lo que gasta su decodificador (\(text(moving.decoder)) ms/s)", moving.decoder > 5)
        }
        play(true)
        rewind()
        await SelfTest.pause(1500)
        let sounding = await measure("Inicio, carátulas en marcha, sonando")
        if !isQuick { await piecemeal(before: rewind) }
        play(false)

        settings.lowPowerOverride = true
        await wait(4000) { settings.videos.isEmpty }
        await SelfTest.pause(isQuick ? 1500 : 3000)
        let still = await measure("Inicio, carátulas quietas, en pausa")
        if !isQuick {
            play(true)
            rewind()
            await SelfTest.pause(1500)
            checkQuiet("con las carátulas quietas y sonando, solo la línea de progreso", await measure("Inicio, carátulas quietas, sonando"), besides: ["PlaybackLine"])
            play(false)
        }
        settings.lowPowerOverride = false

        checkQuiet("con las carátulas en marcha y en pausa no se evalúa nada", moving)
        checkQuiet("con las carátulas en marcha y sonando, solo la línea de progreso", sounding, besides: ["PlaybackLine"])
        checkQuiet("y quietas y en pausa no se evalúa nada", still)
    }

    /// Lo que cuestan los mismos vídeos sin SwiftUI de por medio: solo `AVPlayer` y su capa, en otra
    /// ventana. Es el suelo de las carátulas animadas.
    private static func playerAlone() async {
        settings.lowPowerOverride = true
        await wait(4000) { settings.videos.isEmpty }
        defer { settings.lowPowerOverride = false }
        // Vídeos, fotogramas, lado en píxeles y si tienen capa. Las variantes se miden sonando, como la tabla
        // del documento; el suelo de la primera tabla, en pausa como el resto.
        let wantsVariants = ProcessInfo.processInfo.environment["PRESTO_IDLE_VARIANTS"] == "1"
        let variants: [(Int, Int, Int, Bool)] = wantsVariants
            ? [(1, 30, 486, true), (2, 30, 486, true), (3, 30, 486, true), (5, 30, 486, true), (5, 24, 486, true), (5, 15, 486, true), (5, 30, 360, true), (5, 30, 768, true), (5, 30, 486, false)]
            : [(5, 30, 486, true)]
        if wantsVariants { play(true) }
        defer { play(false) }
        var files: Set<URL> = []
        defer { files.forEach { try? FileManager.default.removeItem(at: $0) } }
        for (count, rate, side, hasLayer) in variants {
            let file = FileManager.default.temporaryDirectory.appending(path: "presto-idle-\(side)-\(rate).mp4")
            if !FileManager.default.fileExists(atPath: file.path) {
                do { try await PreviewMotion.write(size: CGSize(width: side, height: side), to: file, rate: rate) } catch { return print("  sin vídeo de prueba") }
            }
            files.insert(file)
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let content = NSView(frame: CGRect(x: 0, y: 0, width: 900, height: 300))
            content.wantsLayer = true
            window.contentView = content
            var observers: [any NSObjectProtocol] = []
            let players = (0..<count).map { index in
                let item = AVPlayerItem(url: file)
                let player = AVPlayer(playerItem: item)
                player.isMuted = true
                player.preventsDisplaySleepDuringVideoPlayback = false
                player.actionAtItemEnd = .none
                observers.append(NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak player] _ in
                    player?.seek(to: .zero)
                })
                let layer = AVPlayerLayer(player: player)
                layer.frame = CGRect(x: index * 180, y: 0, width: 180, height: 180)
                if hasLayer { content.layer?.addSublayer(layer) }
                player.play()
                return player
            }
            window.orderBack(nil)
            if wantsVariants { rewind() }
            await SelfTest.pause(3000)
            _ = await measure("Solo AVPlayer a \(rate) y \(side) px\(hasLayer ? "" : " sin capa"), vídeos: \(count)")
            for player in players {
                player.pause()
                player.replaceCurrentItem(with: nil)
            }
            observers.forEach(NotificationCenter.default.removeObserver)
            window.close()
            await SelfTest.pause(1500)
        }
    }

    /// El álbum de lo que suena, sin vídeo: las barras de «sonando» en su fila.
    private static func equalizer() async {
        UIAutomation.open(.album(id: "3", library: false))
        play(false)
        await SelfTest.pause(2000)
        if !isQuick { checkQuiet("en el álbum en pausa no se evalúa nada", await measure("Álbum sin vídeo, en pausa")) }
        play(true)
        rewind()
        await SelfTest.pause(1500)
        let isDancing = PlayerSelfTest.equalizerBars.first?.animation(forKey: "dance") != nil
        SelfTest.check("las barras de «sonando» están en marcha", isDancing)
        let playing = await measure("Álbum sin vídeo, barras de «sonando» en marcha")
        if !isQuick { await piecemeal(before: rewind) }
        checkQuiet("con las barras de «sonando» en marcha, solo la línea de progreso", playing, besides: ["PlaybackLine"])
    }

    /// Lo que se mueve con la letra cantando.
    private static let sung: Set<String> = ["PlaybackLine", "LyricRow", "SungText"]

    private static func lyrics() async {
        let disablesAnimations = UIAutomation.disablesAnimations
        UIAutomation.disablesAnimations = false
        defer { UIAutomation.disablesAnimations = disablesAnimations }
        UIAutomation.open(.album(id: "3", library: false))
        play(true)
        if !UIAutomation.isLyricsVisible { UIAutomation.toggleLyrics() }
        await SelfTest.pause(2000)
        rewind()
        await SelfTest.pause(1000)
        let singing = await measure("Álbum con la letra cantando en el panel")
        // El relleno solo se apunta cuando se cuenta.
        if BodyCount.isEnabled { SelfTest.check("se ha medido con la letra rellenándose", singing.draws > 0) }
        if !isQuick {
            await piecemeal(before: rewind)
            UIAutomation.toggleLyricsFullScreen()
            await SelfTest.pause(1500)
            rewind()
            await SelfTest.pause(1000)
            checkQuiet("a pantalla completa solo se evalúa lo que canta", await measure("Letra cantando a pantalla completa"), besides: sung)
            UIAutomation.toggleLyricsFullScreen()
            await SelfTest.pause(1500)
        }
        UIAutomation.toggleLyrics()
        await SelfTest.pause(800)
        play(false)
        checkQuiet("con la letra cantando solo se evalúa lo que canta", singing, besides: sung)
    }

    /// La misma medida quitando una pieza de la ventana cada vez, para saber cuánto pone cada una.
    private static func piecemeal(before: () -> Void) async {
        let videos = settings.videos.count
        await withoutSidebar(before: before)
        for (name, pieces) in [("la cápsula", [.capsule]), ("la página", [.page]), ("la cápsula ni la página", [.capsule, .page])] as [(String, Set<UIAutomation.WindowPiece>)] {
            UIAutomation.removedPieces = pieces
            // Con la página se van sus vídeos, que se sueltan a los dos segundos.
            await SelfTest.pause(3000)
            before()
            await SelfTest.pause(1000)
            let reading = await measure("  lo mismo, sin \(name)")
            if BodyCount.isEnabled, pieces.contains(.capsule) { SelfTest.check("se ha medido sin la cápsula", reading.bodies["PlaybackLine"] == nil) }
            if pieces.contains(.page) { SelfTest.check("se ha medido sin la página", settings.videos.isEmpty && PlayerSelfTest.equalizerBars.isEmpty) }
        }
        UIAutomation.removedPieces = []
        await wait(8000) { settings.videos.count >= videos }
        await SelfTest.pause(1500)
    }

    /// Lo mismo con la barra lateral oculta. La página se ensancha y puede asomar otro vídeo: la fila dice cuántos hay.
    private static func withoutSidebar(before: () -> Void) async {
        toggleSidebar()
        await SelfTest.pause(1500)
        // Sin esto, la fila «sin la barra lateral» podría salir con ella puesta y parecer que no cuesta nada.
        SelfTest.check("la barra lateral se oculta para medir sin ella", isSidebarHidden)
        if isSidebarHidden {
            before()
            await SelfTest.pause(1000)
            _ = await measure("  lo mismo, sin la barra lateral")
        }
        toggleSidebar()
        await SelfTest.pause(1500)
        SelfTest.check("y vuelve a su sitio", !isSidebarHidden)
    }

    // MARK: Medida

    private struct Reading {
        /// Evaluaciones en todo lo medido, por vista.
        var bodies: [String: Int]
        /// Veces que se ha movido el relleno de la letra.
        var draws: Int
        /// Milisegundos por segundo de los decodificadores.
        var decoder: Double
    }

    private static func measure(_ name: String) async -> Reading {
        var instructions: [Double] = [], cpu: [Double] = [], main: [Double] = [], decoder: [Double] = []
        BodyCount.reset()
        LyricsDrawing.reset()
        // Con `PRESTO_PROFILE` y `PRESTO_PROFILE_METRICS=idle.profile`, en qué se va el hilo principal.
        let profile = Metrics.begin("idle.profile", name.trimmingCharacters(in: .whitespaces))
        defer { profile.end() }
        let clock = ContinuousClock()
        for _ in 0..<rounds {
            let start = clock.now, before = usage(), decoderBefore = decoderCPU(), mainBefore = mainThread()
            await SelfTest.pause(seconds * 1000)
            let elapsed = start.duration(to: clock.now) / .seconds(1), after = usage()
            instructions.append(Double(after.ri_instructions &- before.ri_instructions) / elapsed / 1e6)
            cpu.append((milliseconds(after) - milliseconds(before)) / elapsed)
            main.append((mainThread() - mainBefore) / elapsed)
            decoder.append(max(0, decoderCPU() - decoderBefore) / elapsed)
        }
        let reading = Reading(bodies: BodyCount.counts, draws: LyricsDrawing.count, decoder: median(decoder))
        let total = Double(rounds * seconds)
        let counts = reading.bodies.sorted { $0.key < $1.key }.map { "\($0.key) \((Double($0.value) / total).formatted(.number.precision(.fractionLength(0...1))))/s" }.joined(separator: ", ")
        let videos = settings.videos.count(where: \.isPlaying)
        let fill = reading.draws == 0 ? "" : ", relleno \(Int(Double(reading.draws) / total))/s"
        print("  \(name.padding(toLength: 50, withPad: " ", startingAt: 0)) \(text(median(instructions))) M instr/s (\(text(instructions.min() ?? 0))–\(text(instructions.max() ?? 0))), app \(text(median(cpu))) ms/s (hilo principal \(text(median(main)))), decodificador \(text(reading.decoder)) ms/s\(videos == 0 ? "" : ", vídeos \(videos)"), \(text(MemoryProbe.footprintMB())) MB\(counts.isEmpty ? "" : "  [\(counts)]")\(fill)")
        return reading
    }

    /// Todo lo contado que no esté en `moving` es de más: una lista de lo que no puede evaluarse dejaba
    /// fuera la cápsula del reproductor, y lo que se añada después.
    private static func checkQuiet(_ name: String, _ reading: Reading, besides moving: Set<String> = []) {
        // Con `PRESTO_BODY_COUNT=0` no hay nada que juzgar.
        guard BodyCount.isEnabled else { return }
        let strays = reading.bodies.filter { !moving.contains($0.key) }.sorted { $0.key < $1.key }
        SelfTest.check("\(name) (de más: \(strays.map { "\($0.key) \($0.value)" }.joined(separator: ", ")))", strays.isEmpty)
    }

    private static func usage() -> rusage_info_v4 {
        var info = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return info
    }

    private static func milliseconds(_ info: rusage_info_v4) -> Double {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return Double(info.ri_user_time + info.ri_system_time) * Double(base.numer) / Double(base.denom) / 1_000_000
    }

    /// Lo que ha gastado el hilo principal. Solo vale llamado desde él.
    private static func mainThread() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }

    /// Los decodificadores que no estaban al abrir la app. Con otras apps poniendo vídeo a la vez, orientativo.
    private static func decoderCPU() -> Double {
        MemoryProbe.pids(named: "VTDecoderXPCService").filter { !otherDecoders.contains($0) }.reduce(0) { $0 + MemoryProbe.cpuMilliseconds(pid: $1) }
    }

    // MARK: Qué se ve

    private struct VideoLayer {
        /// Desde la esquina superior izquierda de la ventana.
        var frame: CGRect
        var isPlaying: Bool
    }

    private static func videoLayers() -> [VideoLayer] {
        let content = SelfTest.window.contentView!
        func all(_ view: NSView) -> [NSView] { (view.layer is AVPlayerLayer ? [view] : []) + view.subviews.flatMap(all) }
        return all(content).map { view in
            var frame = view.convert(view.bounds, to: content)
            if !content.isFlipped { frame.origin.y = content.bounds.height - frame.maxY }
            return VideoLayer(frame: frame.integral, isPlaying: (view.layer as? AVPlayerLayer)?.player.map { $0.rate != 0 } == true)
        }
    }

    /// Los que se mueven sin que se vea nada de ellos: fuera de la ventana o enteros bajo la barra lateral.
    private static func hiddenVideos() -> [CGRect] {
        let content = SelfTest.window.contentView!
        let sidebar = splitViews().first.flatMap { $0.arrangedSubviews.first }.map { $0.convert($0.bounds, to: content).maxX } ?? 0
        let visible = CGRect(x: sidebar, y: 0, width: content.bounds.width - sidebar, height: content.bounds.height)
        return videoLayers().filter { $0.isPlaying && !$0.frame.intersects(visible) }.map(\.frame)
    }

    // MARK: Ayudas

    private static func goHome() async {
        UIAutomation.select(section: .search)
        await SelfTest.pause(300)
        UIAutomation.select(section: .home)
        SelfTest.window.layoutIfNeeded()
        await SelfTest.pause(800)
        SelfTest.scrollPage(to: 0)
    }

    private static func play(_ isPlaying: Bool) {
        if model.nowPlaying?.isPlaying != isPlaying { model.actions.togglePlayPause?() }
    }

    /// Al segundo 15 de la canción, antes de medir sonando: así no se acaba a media medida (y con ella
    /// cambiaría la cápsula) y las tandas de la letra recorren siempre las mismas líneas.
    private static func rewind() {
        guard var song = model.nowPlaying, let duration = song.duration else { return }
        song.position = 15
        song.positionDate = .now
        model.nowPlaying = song
        model.actions.seek?(15 / duration)
    }

    private static func splitViews() -> [NSSplitView] {
        func all(_ view: NSView) -> [NSSplitView] { ((view as? NSSplitView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return all(SelfTest.window.contentView!)
    }

    private static var sidebarController: NSSplitViewController? { splitViews().compactMap { $0.delegate as? NSSplitViewController }.first }

    private static var isSidebarHidden: Bool { sidebarController?.splitViewItems.first?.isCollapsed == true }

    /// Como «Ver > Ocultar barra lateral».
    private static func toggleSidebar() { sidebarController?.toggleSidebar(nil) }

    private static func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
    private static func text(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(value < 10 ? 1 : 0))) }

    private static func wait(_ milliseconds: Int, until condition: () -> Bool) async {
        for _ in 0..<(milliseconds / 20) where !condition() { await SelfTest.pause(20) }
    }
}
