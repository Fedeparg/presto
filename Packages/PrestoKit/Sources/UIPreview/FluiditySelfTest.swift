import AppKit
import Darwin
import IOKit
import Metrics
import PrestoUI
import Synchronization

/// Si la interfaz va a la velocidad de la pantalla: desplazarse por Inicio, por la rejilla de álbumes y por una
/// playlist de mil canciones, y abrir un álbum y volver. `PRESTO_SELFTEST_ONLY=fluidez`; mejor con `Scripts/fluidez.sh`,
/// que lo pasa también sin carátulas, con ellas quietas y sin cristal.
///
/// `PRESTO_FLUID_CASES=inicio,albumes,playlist,canciones,abrir,ir,uso` elige qué, `PRESTO_FLUID_ROUNDS` (3) cuántas veces,
/// `PRESTO_FLUID_SONGS` cuántas hay en Canciones, y `PRESTO_FLUID_MOTION=0` y `PRESTO_FLUID_COVERS=0` quitan los vídeos y las
/// carátulas. `PRESTO_FLUID_JSON=/ruta` guarda las cifras. `PRESTO_FLUID_SPEED` (5000) son los puntos por segundo de cada
/// impulso: una biblioteca larga se recorre a 20.000 o más. No falla por lento: solo si algo no se ha podido medir.
///
/// Los eventos son los de un trackpad, pero el puntero no se mueve: no se ve lo que cueste pasar por encima de cada
/// tarjeta. El método y sus límites, en `docs/fases/fase-10-fluidez.md`.
@MainActor
enum FluiditySelfTest {
    private static let environment = ProcessInfo.processInfo.environment
    private static let rounds = environment["PRESTO_FLUID_ROUNDS"].flatMap(Int.init) ?? 3
    private static let speed = environment["PRESTO_FLUID_SPEED"].flatMap(Double.init) ?? 5000
    private static let monitor = FrameMonitor()
    /// Los millones de instrucciones que hace en un fotograma de 120 Hz el hilo principal de un M1 Pro con este trabajo.
    private static let perFrame = 35.0
    /// Donde está el puntero: encima de una tarjeta y lejos de los bordes.
    private static let place = CGPoint(x: 700, y: 430)
    private static var report: [[String: Any]] = []

    static func run(source: PreviewSource) async {
        MotionSettings.shared.treatsAppAsActive = true
        UIAutomation.isWindowVisible = true
        UIAutomation.isAppActive = true
        MotionSettings.shared.lowPowerOverride = environment["PRESTO_FLUID_MOTION"] == "0"
        for route in [MotionSource(kind: .album, id: PreviewMotion.id), MotionSource(kind: .playlist, id: PreviewMotion.mixPrefix)] { _ = await PreviewMotion.video(for: route) }
        let screen = SelfTest.window.screen
        print("\nFluidez: pantalla de \(screen?.maximumFramesPerSecond ?? 0) Hz, ventana \(SelfTest.wantsFront ? "delante" : "aparcada") (visible para el sistema: \(SelfTest.window.occlusionState.contains(.visible))), \(rounds) vueltas")
        let cases = environment["PRESTO_FLUID_CASES"].map { Set($0.split(separator: ",").map(String.init)) }
        func wants(_ name: String) -> Bool { cases?.contains(name) ?? true }
        source.latency = .milliseconds(5)
        // Con algo sonando, el deslizador del progreso se mueve dos veces por segundo y nada llega a estar quieto.
        PreviewPlayer.shared.prepare(environment: ["PRESTO_PLAYER": "paused"])
        await fillCovers()
        if wants("inicio") { await scroll("Inicio", .home, flicks: 2) }
        if wants("albumes") { await scroll("Álbumes", .libraryAlbums, flicks: 3) }
        if wants("playlist") { await scroll("Playlist", FluidityData.playlist, flicks: 3) }
        if wants("canciones") { await songs() }
        if wants("abrir") { await open(source: source) }
        if wants("ir") { await visit() }
        if wants("uso") { await use(source: source) }
        if wants("peso") { await weight() }
        // Con `PRESTO_PROFILE`.
        MainThreadProfiler.writeReport()
        if let path = environment["PRESTO_FLUID_JSON"], let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: URL(filePath: path)) }
    }

    // MARK: Preparar

    /// La primera vez dibuja las carátulas y las deja en el disco: lo que se mide es leerlas de ahí, como en la app.
    private static func fillCovers() async {
        guard FluidityData.hasCovers else { return }
        let mark = URL.cachesDirectory.appending(components: "app.presto.UIPreview", "Fluidez", "listas-2")
        guard !FileManager.default.fileExists(atPath: mark.path) else { return }
        print("  dibujando las carátulas (solo la primera vez)…")
        for route in [Route.home, .libraryAlbums, FluidityData.playlist, .album(id: "7", library: false)] {
            UIAutomation.open(route)
            await SelfTest.pause(1500)
            var offset = 0.0
            while offset < 9000 {
                SelfTest.scrollPage(to: offset)
                await SelfTest.pause(350)
                offset += 500
            }
        }
        await SelfTest.pause(3000)
        try? Data().write(to: mark)
    }

    /// Una página recién abierta, con las carátulas en el disco y no en la memoria.
    private static func fresh(_ route: Route) async {
        UIAutomation.select(section: .pins)
        await SelfTest.pause(500)
        ArtworkPipeline.purgeMemoryCache()
        if [.home, .libraryAlbums, .librarySongs].contains(route) { UIAutomation.select(section: route) } else { UIAutomation.open(route) }
        await SelfTest.pause(2500)
    }

    // MARK: Desplazarse

    private static func scroll(_ name: String, _ route: Route, flicks: Int) async {
        var slow: [Reading] = [], fast: [Reading] = [], back: [Reading] = []
        for _ in 0..<rounds {
            await fresh(route)
            slow.append(await measure { await ScrollDriver.run(.drag(speed: 500, seconds: 2), at: place, in: SelfTest.window) })
            await SelfTest.pause(700)
            fast.append(await measure { await self.flicks(flicks, isUp: false) })
            await SelfTest.pause(700)
            back.append(await measure { await self.flicks(flicks, isUp: true) })
            await SelfTest.pause(300)
        }
        show(name + ", despacio", slow)
        show(name + ", con impulso, bajar", fast)
        show(name + ", con impulso, volver", back)
    }

    private static func flicks(_ count: Int, isUp: Bool) async -> Double {
        var first: Double?
        for _ in 0..<count {
            let start = await ScrollDriver.run(.flick(speed: speed), at: place, in: SelfTest.window, isUp: isUp)
            first = first ?? start
        }
        return first ?? FrameMonitor.now
    }

    private struct Reading {
        var turns: [FrameMonitor.Turn]
        /// Refrescos de la pantalla mientras se movía, y los que el hilo principal dejó pasar.
        var refreshes: Double
        var missed: Double
        /// Tiempo de más que se ha visto quieto, por segundo (la «hitch time ratio» de Apple).
        var hitch: Double
        /// Del primer evento al primer fotograma movido.
        var response: Double
        var seconds: Double
        var distance: Double
        var system: SystemUse
        var bodies: [String: Int]
        /// Millones de instrucciones del hilo principal.
        var instructions = 0.0
        /// La vuelta más larga del medio segundo siguiente a pararse, en milisegundos: lo que se ha dejado para entonces.
        var settling = 0.0
    }

    private static func measure(_ gesture: () async -> Double) async -> Reading {
        let window = SelfTest.window!
        guard let clip = SelfTest.pageClipView else { fatalError("no hay página que desplazar") }
        clip.postsBoundsChangedNotifications = true
        let token = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { _ in MainActor.assumeIsolated { monitor.moved() } }
        defer { NotificationCenter.default.removeObserver(token) }
        let before = SystemMeter.read(), startOffset = clip.bounds.minY
        let gauge = GPUGauge()
        BodyCount.reset()
        // Con `PRESTO_PROFILE` y `PRESTO_PROFILE_METRICS=fluid.scroll`, en qué se va el hilo principal.
        let profile = Metrics.begin("fluid.scroll")
        monitor.start(in: window)
        let counted = MainInstructions.now
        print("  · midiendo")
        let first = await gesture()
        await SelfTest.pause(120)
        let instructions = MainInstructions.now - counted
        profile.end()
        let gpu = gauge.stop(), after = SystemMeter.read()
        await SelfTest.pause(400)
        monitor.stop()
        let moved = monitor.turns.filter { $0.isMoved && $0.end >= first }
        guard let start = moved.first?.start, let end = moved.last?.end, end > start else {
            SelfTest.check("la página se ha desplazado", false)
            return Reading(turns: [], refreshes: 1, missed: 0, hitch: 0, response: 0, seconds: 1, distance: 0, system: after.since(before, gpu: gpu), bodies: [:])
        }
        let period = monitor.period, turns = monitor.turns.filter { $0.end > start && $0.end <= end }
        // Un fotograma se pierde por cada refresco entero que pasa con el hilo principal ocupado.
        let missed = turns.reduce(0) { $0 + ($1.milliseconds / 1000 / period).rounded(.down) }
        let hitch = turns.reduce(0) { $0 + max(0, $1.end - $1.start - period) } * 1000
        return Reading(
            turns: turns, refreshes: (end - start) / period, missed: missed, hitch: hitch / (end - start), response: (moved[0].end - first) * 1000,
            seconds: end - start, distance: abs(clip.bounds.minY - startOffset), system: after.since(before, gpu: gpu), bodies: BodyCount.counts, instructions: instructions / 1e6,
            settling: monitor.turns.filter { $0.start >= end }.map(\.milliseconds).max() ?? 0
        )
    }

    private static func show(_ name: String, _ readings: [Reading]) {
        let turns = readings.flatMap(\.turns).map(\.milliseconds).filter { $0 > 0.05 }.sorted()
        guard !turns.isEmpty else { return }
        func percentile(_ part: Double) -> Double { turns[min(turns.count - 1, Int(Double(turns.count) * part))] }
        let refreshes = readings.reduce(0) { $0 + $1.refreshes }, missed = readings.reduce(0) { $0 + $1.missed }, seconds = readings.reduce(0) { $0 + $1.seconds }
        let all = readings.flatMap(\.turns)
        let main = all.reduce(0) { $0 + $1.cpu } * 1000 / seconds, busy = all.reduce(0) { $0 + $1.milliseconds } / seconds
        func middle(_ value: (Reading) -> Double) -> Double { let sorted = readings.map(value).sorted(); return sorted[sorted.count / 2] }
        print("  \(name): perdidos \(text(missed / refreshes * 100)) % (\(Int(missed)) de \(Int(refreshes))), tirones \(text(middle(\.hitch))) ms/s; vuelta mediana \(text(percentile(0.5))), p95 \(text(percentile(0.95))), p99 \(text(percentile(0.99))), máx. \(text(turns.last!)) ms; > 8,3 ms: \(turns.count { $0 > 8.33 }), > 16,7: \(turns.count { $0 > 16.7 }), > 33: \(turns.count { $0 > 33 }); responde en \(text(middle(\.response))) ms (peor \(text(readings.map(\.response).max()!)))")
        print("      hilo principal ocupado \(text(busy)) ms/s (procesador \(text(main))); app entera \(text(middle(\.system.app))), decodificador \(text(middle(\.system.decoder))), servidor de ventanas \(text(middle(\.system.server))) ms/s; gráfica \(text(middle(\.system.gpu))) %; \(text(MemoryProbe.footprintMB())) MB, fallos de página \(Int(middle(\.system.faults)))/s, leídos del disco \(Int(middle(\.system.pageIns)))/s; \(Int(middle(\.distance))) pt")
        // Cuántas instrucciones son, que no depende de lo ocupado que esté el Mac, y cuánto pasan de las que caben en un
        // fotograma (`perFrame`), con la misma cuenta que los tirones: para comparar dos compilaciones sin tener el Mac libre.
        let excess = readings.map { reading in reading.turns.reduce(0) { $0 + max(0, $1.instructions - perFrame) } / perFrame * 1000 / 120 / reading.seconds }
        let heavy = readings.flatMap(\.turns).map(\.instructions).sorted()
        print("      peso: \(excess.map(text).joined(separator: " ")) ms/s; \(text(middle(\.instructions))) M de instrucciones, p95 \(text(heavy[heavy.count * 95 / 100])), p99 \(text(heavy[heavy.count * 99 / 100])), máx. \(text(heavy.last ?? 0)) M por vuelta; al pararse, la vuelta más larga \(text(middle(\.settling))) ms")
        let bodies = readings.reduce(into: [String: Int]()) { $0.merge($1.bodies, uniquingKeysWith: +) }
        if !bodies.isEmpty { print("      [\(bodies.sorted { $0.value > $1.value }.prefix(12).map { "\($0.key) \($0.value / readings.count)" }.joined(separator: ", "))]") }
        report.append([
            "caso": name, "peso": excess.sorted()[excess.count / 2], "instrucciones": middle(\.instructions), "pararse": middle(\.settling), "perdidos": missed / refreshes * 100, "tirones": middle(\.hitch), "mediana": percentile(0.5), "p95": percentile(0.95), "p99": percentile(0.99), "max": turns.last!,
            "responde": middle(\.response), "principal": main, "ocupado": busy, "app": middle(\.system.app), "decodificador": middle(\.system.decoder), "servidor": middle(\.system.server),
            "grafica": middle(\.system.gpu), "memoria": MemoryProbe.footprintMB(), "fallos": middle(\.system.faults),
        ])
    }

    // MARK: Canciones

    /// A lo que se recorre de punta a punta una biblioteca: unos 25.000 puntos por segundo.
    private static let rush = ScrollDriver.Gesture.drag(speed: 25_000, seconds: 2)

    /// La página Canciones: lo que tarda en verse, de primeras y al volver, y recorrerla despacio, con impulso y deprisa.
    private static func songs() async {
        UIAutomation.forgetSorts()
        let name = "Canciones (\(FluidityData.songCount))"
        await fillSongCovers()
        var openings: [Opening] = []
        for _ in 0..<max(3, rounds) {
            UIAutomation.select(section: .pins)
            await SelfTest.pause(600)
            openings.append(await opening { UIAutomation.select(section: .librarySongs) })
        }
        show(name + ", abrir la primera vez", Array(openings.prefix(1)))
        show(name + ", volver a abrirla", Array(openings.dropFirst()))
        await scroll(name, .librarySongs, flicks: 3)
        var down: [Reading] = [], up: [Reading] = []
        for _ in 0..<rounds {
            await fresh(.librarySongs)
            down.append(await measure { await ScrollDriver.run(rush, at: place, in: SelfTest.window) })
            await SelfTest.pause(700)
            up.append(await measure { await ScrollDriver.run(rush, at: place, in: SelfTest.window, isUp: true) })
        }
        show(name + ", a 25.000 pt/s, bajar", down)
        show(name + ", a 25.000 pt/s, volver", up)
        await SelfTest.pause(3000)
        print("      tres segundos después, \(text(MemoryProbe.footprintMB())) MB")
    }

    /// Como `fillCovers`, con las de toda la lista.
    private static func fillSongCovers() async {
        guard FluidityData.hasCovers else { return }
        let mark = URL.cachesDirectory.appending(components: "app.presto.UIPreview", "Fluidez", "canciones-\(FluidityData.songCount)")
        guard !FileManager.default.fileExists(atPath: mark.path) else { return }
        UIAutomation.select(section: .librarySongs)
        await SelfTest.pause(1500)
        var offset = 0.0
        while offset < (SelfTest.pageClipView?.documentRect.height ?? 0) {
            SelfTest.scrollPage(to: offset)
            await SelfTest.pause(250)
            offset += 650
        }
        try? Data().write(to: mark)
    }

    // MARK: Abrir

    private static func open(source: PreviewSource) async {
        var cold: [Opening] = [], warm: [Opening] = [], back: [Opening] = []
        // En cada una, otra fila debajo del puntero.
        let places = [0.0, 520, 780, 1040, 1300, 1560]
        for place in places {
            UIAutomation.select(section: .libraryAlbums)
            await SelfTest.pause(1200)
            SelfTest.scrollPage(to: place)
            await SelfTest.pause(900)
            // Sin caché: no se ha abierto nunca. Con ella: se vuelve a pulsar la misma.
            cold.append(await opening { clickCard() })
            await SelfTest.pause(500)
            back.append(await opening { UIAutomation.goBack() })
            await SelfTest.pause(500)
            warm.append(await opening { clickCard() })
            await SelfTest.pause(500)
            back.append(await opening { UIAutomation.goBack() })
            await SelfTest.pause(300)
        }
        show("Abrir un álbum sin caché", cold)
        show("Abrir un álbum con caché", warm)
        show("Volver a la rejilla", back)
    }

    /// Lo que se hace al usar la app: de Inicio a un álbum o a una playlist, y volver.
    private static func visit() async {
        var album: [Opening] = [], playlist: [Opening] = [], home: [Opening] = []
        // Ya pedidas, como al pasar el ratón por encima antes de pulsar.
        for route in [Route.album(id: "40", library: false), .album(id: "41", library: false), FluidityData.playlist] { await fresh(route) }
        UIAutomation.select(section: .home)
        await SelfTest.pause(2500)
        for round in 0..<(rounds * 2) {
            album.append(await opening { UIAutomation.open(.album(id: "\(40 + round % 2)", library: false)) })
            await SelfTest.pause(700)
            home.append(await opening { UIAutomation.goBack() })
            await SelfTest.pause(1500)
            playlist.append(await opening { UIAutomation.open(FluidityData.playlist) })
            await SelfTest.pause(700)
            home.append(await opening { UIAutomation.goBack() })
            await SelfTest.pause(1500)
        }
        show("De Inicio a un álbum", album)
        show("De Inicio a una playlist", playlist)
        show("Volver a Inicio", home)
    }

    /// Like «ir», but one step closer to the real app at a time, to see what weighs: playing, pages never opened before,
    /// choosing Home in the sidebar instead of going back, and another app reading the window through accessibility.
    /// `PRESTO_FLUID_USE` picks which: «sonando», «nuevas», «barra» and «accesible».
    private static func use(source: PreviewSource) async {
        let parts = Set((environment["PRESTO_FLUID_USE"] ?? "sonando,nuevas,barra").split(separator: ",").map(String.init))
        PreviewPlayer.shared.prepare(environment: ["PRESTO_PLAYER": parts.contains("sonando") ? "playing" : "paused"])
        if parts.contains("accesible") {
            // Walking the elements is what makes SwiftUI build its accessibility tree, and it keeps it from then on.
            AccessibleElement.enable()
            print("  elementos: \(AccessibleElement.find(in: SelfTest.window) { _ in true }.count)")
        }
        var times: [String: [Double]] = [:]
        func go(_ name: String, _ action: () -> Void) async {
            let mark = SelfTest.metricsMark
            BodyCount.reset()
            action()
            await SelfTest.pause(1500)
            if let paint = Metrics.recent.last(where: { $0.id > mark && $0.name == "page.paint" && !$0.detail.hasSuffix("abandoned") }) { times[name, default: []].append(paint.milliseconds) }
            if times[name]?.count == 2 { print("  bodies \(name): \(BodyCount.counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))") }
        }
        let isNew = parts.contains("nuevas")
        if !isNew { for route in [Route.album(id: "40", library: false), .playlist(id: "41", library: false), .artist(id: "42", library: false)] { await fresh(route) } }
        UIAutomation.select(section: .home)
        await SelfTest.pause(2500)
        for round in 0..<(rounds * 2) {
            let base = isNew ? 100 + round * 10 : 40
            let pages: [(String, Route)] = [("álbum", .album(id: "\(base)", library: false)), ("playlist", .playlist(id: "\(base + 1)", library: false)), ("artista", .artist(id: "\(base + 2)", library: false))]
            for (name, route) in pages {
                source.prefetch(route)
                await SelfTest.pause(300)
                await go(name) { UIAutomation.open(route) }
                await go("a Inicio") { if parts.contains("barra") { UIAutomation.select(section: .home) } else { UIAutomation.goBack() } }
            }
        }
        if parts.contains("accesible") { SelfTest.check("la ventana se lee por accesibilidad", UIAutomation.isReadByAssistiveApp) }
        for name in ["álbum", "playlist", "artista", "a Inicio"] {
            let values = (times[name] ?? []).sorted()
            guard !values.isEmpty else { SelfTest.check("\(name): se ha medido", false); continue }
            print("  uso [\(parts.sorted().joined(separator: ","))] \(name): mediana \(Int(values[values.count / 2])), peor \(Int(values.last!)) ms, \(values.map { "\(Int($0))" }.joined(separator: " "))")
        }
    }

    /// What the pages kept underneath take up: Home, an artist, one of their albums and a playlist, each one settled.
    private static func weight() async {
        let pages: [Route] = [.artist(id: "42", library: false), .album(id: "40", library: false), FluidityData.playlist]
        for route in pages { await fresh(route) }
        var steps = [[Double]](repeating: [], count: pages.count + 1)
        for _ in 0..<(rounds * 2) {
            UIAutomation.select(section: .home)
            await SelfTest.pause(3000)
            steps[0].append(MemoryProbe.footprintMB())
            for (index, route) in pages.enumerated() {
                UIAutomation.open(route)
                await SelfTest.pause(3000)
                steps[index + 1].append(MemoryProbe.footprintMB())
            }
        }
        for (name, values) in zip(["Inicio", "artista", "su álbum", "una playlist"], steps) {
            print("  peso \(name): \(values.map { "\(Int($0.rounded()))" }.joined(separator: " ")) MB")
        }
    }

    private static func clickCard() { SelfTest.click(x: place.x, y: 330) }

    private struct Opening {
        /// Desde el clic, en milisegundos: el primer fotograma distinto, el contenido, y cuando ya no cambia nada.
        var first: Double
        var content: Double
        var settled: Double
        /// Trabajo del hilo principal hasta cada momento.
        var busyToContent: Double
        var busy: Double
        var longest: Double
        var app: Double
        var faults: Double
        var detail: String
        var bodies: [String: Int]
        /// Las vueltas que no caben en un fotograma: cuánto duran y cuándo acaban, desde el clic.
        var long: String
    }

    private static func opening(_ action: () -> Void) async -> Opening {
        let window = SelfTest.window!, mark = SelfTest.metricsMark, before = SystemMeter.read(), entry = UIAutomation.currentEntry
        BodyCount.reset()
        monitor.start(in: window)
        let profile = Metrics.begin("fluid.open")
        let start = FrameMonitor.now
        action()
        var content: Double?
        // Hasta que lleve 250 ms sin nada que hacer, que es lo que tarda en llegar lo último (las carátulas de las filas).
        for _ in 0..<300 {
            await SelfTest.pause(10)
            if content == nil, SelfTest.hasPainted(since: mark), UIAutomation.currentEntry != entry { content = FrameMonitor.now }
            let last = monitor.turns.last { $0.milliseconds > 1.5 }?.end ?? start
            if content != nil, FrameMonitor.now - max(last, start) > 0.25 { break }
        }
        profile.end()
        monitor.stop()
        let after = SystemMeter.read(), turns = monitor.turns.filter { $0.end > start }
        let paint = Metrics.recent.last { $0.id > mark && $0.name == "page.paint" }
        // La vuelta en la que se pintó: la última que acabó antes de que se apuntara.
        let painted = turns.last { $0.end <= (content ?? start) && $0.milliseconds > 1.5 }?.end ?? content ?? start
        let first = turns.first { $0.milliseconds > 1.5 }?.end ?? painted
        let last = turns.last { $0.milliseconds > 1.5 }?.end ?? painted
        SelfTest.check("se ha abierto \(paint?.detail ?? "-")", paint != nil)
        func busy(until end: Double) -> Double { turns.filter { $0.end <= end + 0.0001 }.reduce(0) { $0 + $1.milliseconds } }
        return Opening(
            first: (first - start) * 1000, content: (painted - start) * 1000, settled: (last - start) * 1000, busyToContent: busy(until: painted), busy: busy(until: last), longest: turns.map(\.milliseconds).max() ?? 0,
            app: after.app - before.app, faults: after.faults - before.faults, detail: paint?.detail ?? "", bodies: BodyCount.counts,
            long: turns.filter { $0.milliseconds > 8.33 }.map { "\(text($0.milliseconds)) a los \(Int(($0.end - start) * 1000))" }.joined(separator: ", ")
        )
    }

    private static func show(_ name: String, _ openings: [Opening]) {
        guard !openings.isEmpty else { return }
        func middle(_ value: (Opening) -> Double) -> Double { let sorted = openings.map(value).sorted(); return sorted[sorted.count / 2] }
        print("  \(name): primer cambio \(text(middle(\.first))), contenido \(text(middle(\.content))) (peor \(text(openings.map(\.content).max()!))), estable \(text(middle(\.settled))) ms; hilo principal ocupado \(text(middle(\.busyToContent))) ms hasta el contenido y \(text(middle(\.busy))) en total, la vuelta más larga \(text(middle(\.longest))) ms; app entera \(text(middle(\.app))) ms de procesador; \(Int(middle(\.faults))) fallos de página; \(text(MemoryProbe.footprintMB())) MB  (\(openings.last!.detail))")
        if let bodies = openings.last?.bodies, !bodies.isEmpty { print("      [\(bodies.sorted { $0.value > $1.value }.prefix(14).map { "\($0.key) \($0.value)" }.joined(separator: ", "))]") }
        print("      vueltas de más de un fotograma: \(openings.last!.long)")
        report.append(["caso": name, "primero": middle(\.first), "contenido": middle(\.content), "estable": middle(\.settled), "ocupadoHastaContenido": middle(\.busyToContent), "ocupado": middle(\.busy), "larga": middle(\.longest), "app": middle(\.app), "fallos": middle(\.faults)])
    }

    private static func text(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(value < 100 ? 1 : 0))) }
}

/// Las instrucciones que ha ejecutado el hilo que lo pregunta. No hay función pública: solo existe en esta app de pruebas.
enum MainInstructions {
    private static let counts: (@convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32)? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "thread_selfcounts").map {
        unsafeBitCast($0, to: (@convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32).self)
    }
    static var now: Double {
        var values = [UInt64](repeating: 0, count: 2)
        guard let counts, counts(1, &values, 16) == 0 else { return 0 }
        return Double(values[0])
    }
}

/// Lo que gastan la app, los decodificadores de vídeo y el servidor de ventanas.
private struct SystemUse {
    /// Milisegundos de procesador por segundo.
    var app = 0.0, decoder = 0.0, server = 0.0
    /// Tanto por ciento.
    var gpu = 0.0
    var faults = 0.0, pageIns = 0.0
}

private struct SystemMeter {
    var date = FrameMonitor.now
    var app = MemoryProbe.cpuMilliseconds()
    var decoder = MemoryProbe.pids(named: "VTDecoderXPCService").reduce(0) { $0 + MemoryProbe.cpuMilliseconds(pid: $1) }
    var server = SystemMeter.windowServer()
    var faults = 0.0, pageIns = 0.0

    static func read() -> SystemMeter {
        var meter = SystemMeter(), info = task_events_info(), count = mach_msg_type_number_t(MemoryLayout<task_events_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_EVENTS_INFO), $0, &count) } }
        if result == KERN_SUCCESS { (meter.faults, meter.pageIns) = (Double(info.faults), Double(info.pageins)) }
        return meter
    }

    func since(_ before: SystemMeter, gpu: Double) -> SystemUse {
        let seconds = max(0.001, date - before.date)
        return SystemUse(app: (app - before.app) / seconds, decoder: max(0, decoder - before.decoder) / seconds, server: max(0, server - before.server) / seconds, gpu: gpu, faults: (faults - before.faults) / seconds, pageIns: (pageIns - before.pageIns) / seconds)
    }

    /// Es de otro usuario y el sistema no se lo dice a la app: se le pregunta a `ps`, que sí puede.
    private static func windowServer() -> Double {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: "/bin/ps")
        process.arguments = ["-axo", "time=,ucomm="]
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return 0 }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard let line = output.split(separator: "\n").first(where: { $0.contains("WindowServer") }), let time = line.split(separator: " ").first else { return 0 }
        return time.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) } * 1000
    }
}

/// Cuánto trabaja la gráfica, de todo el Mac: el sistema lo da como un tanto por ciento.
private final class GPUGauge: Sendable {
    private let state = Mutex((samples: [Double](), isRunning: true))

    init() {
        let thread = Thread { [self] in
            while state.withLock({ $0.isRunning }) {
                if let value = Self.read() { state.withLock { $0.samples.append(value) } }
                usleep(100_000)
            }
        }
        thread.start()
    }

    func stop() -> Double {
        state.withLock { state in
            state.isRunning = false
            return state.samples.isEmpty ? 0 : state.samples.reduce(0, +) / Double(state.samples.count)
        }
    }

    private static func read() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let statistics = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any]
        return (statistics?["Device Utilization %"] as? NSNumber)?.doubleValue
    }
}
