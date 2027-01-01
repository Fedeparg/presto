import AppKit
import Metrics
import PrestoUI

/// Lo que ocupa la app según se usa, y qué se queda al dejarlo: la misma vuelta varias veces por Inicio, la rejilla de
/// álbumes y la lista de canciones enteras, una playlist, un álbum, la letra y el minirreproductor.
/// `PRESTO_SELFTEST_ONLY=memoria`, con `Scripts/memoria.sh`.
///
/// `PRESTO_MEMORY_STEPS=inicio,albumes,canciones,playlist,letra,mini` elige qué; con `filas`, además, si Canciones suelta
/// algo al quedarse quieta y al volver arriba. `PRESTO_MEMORY_ROUNDS` (5) dice cuántas vueltas, `PRESTO_MEMORY_MOTION=1` mueve las carátulas animadas y
/// `PRESTO_MEMORY_OUT=/carpeta` guarda ahí, en los momentos que importan, lo que dicen `footprint`, `vmmap` y `heap`.
/// El método y las cifras, en `docs/fases/fase-10-memoria.md`.
@MainActor
enum MemorySelfTest {
    private static let environment = ProcessInfo.processInfo.environment
    private static let rounds = environment["PRESTO_MEMORY_ROUNDS"].flatMap(Int.init) ?? 5
    private static let folder = environment["PRESTO_MEMORY_OUT"]
    private static let steps = environment["PRESTO_MEMORY_STEPS"].map { Set($0.split(separator: ",").map(String.init)) }
    private static func wants(_ step: String) -> Bool { steps?.contains(step) ?? true }

    static func run(source: PreviewSource) async {
        MotionSettings.shared.treatsAppAsActive = true
        UIAutomation.isWindowVisible = true
        UIAutomation.isAppActive = true
        MotionSettings.shared.lowPowerOverride = environment["PRESTO_MEMORY_MOTION"] != "1"
        source.latency = .milliseconds(5)
        PreviewPlayer.shared.prepare(environment: ["PRESTO_PLAYER": "paused"])
        print("\nMemoria, \(rounds) vueltas, asignador \(environment["MallocSpaceEfficient"] == "1" ? "compacto" : "normal"):")
        await SelfTest.pause(2000)
        await note("al abrir", tools: true)
        for round in 1...max(1, rounds) {
            print(" vuelta \(round)")
            let isLast = round == rounds
            if wants("inicio") {
                UIAutomation.select(section: .home)
                await scrollThrough(step: 400)
                await note("Inicio")
            }
            if wants("albumes") {
                UIAutomation.select(section: .libraryAlbums)
                await scrollThrough(step: 700)
                await note("Álbumes, hasta el final", tools: round == 1)
            }
            if wants("canciones") {
                UIAutomation.select(section: .librarySongs)
                await scrollThrough(step: 1500)
                await note("Canciones, hasta el final", tools: round == 1)
                if steps?.contains("filas") == true {
                    await SelfTest.pause(10_000)
                    await note("Canciones, diez segundos quieta al final")
                    SelfTest.scrollPage(to: 0)
                    await SelfTest.pause(5000)
                    await note("Canciones, otra vez arriba", tools: true)
                }
            }
            if wants("playlist") {
                UIAutomation.open(FluidityData.playlist)
                await scrollThrough(step: 1000)
                await note("una playlist, hasta el final")
                UIAutomation.goBack()
                await SelfTest.pause(800)
            }
            if wants("albumes") {
                UIAutomation.select(section: .libraryAlbums)
                await SelfTest.pause(600)
                for number in 0..<8 {
                    UIAutomation.open(.album(id: "\(round * 40 + number)", library: false))
                    await SelfTest.pause(500)
                    UIAutomation.goBack()
                    await SelfTest.pause(300)
                }
                await note("ocho álbumes abiertos y vuelta")
            }
            if wants("letra") {
                UIAutomation.toggleLyrics()
                await SelfTest.pause(2000)
                await note("la letra, abierta")
                UIAutomation.toggleLyrics()
                await SelfTest.pause(1000)
                UIAutomation.toggleLyricsFullScreen()
                await SelfTest.pause(2000)
                await note("la letra a toda la ventana")
                UIAutomation.toggleLyricsFullScreen()
                await SelfTest.pause(1000)
                await note("la letra, cerrada", tools: round == 1)
            }
            if wants("mini") {
                await MiniPlayerSelfTest.toggle()
                await SelfTest.pause(1200)
                for panel in ["lyrics", "queue"] {
                    UIAutomation.toggleMiniPlayerPanel(panel)
                    await SelfTest.pause(1000)
                }
                await note("el minirreproductor, abierto")
                UIAutomation.trackMiniPlayer()
                await MiniPlayerSelfTest.toggle()
                await SelfTest.pause(1500)
                await note("el minirreproductor, cerrado (vivo: \(UIAutomation.isMiniPlayerAlive))")
            }
            UIAutomation.select(section: .home)
            await SelfTest.pause(2500)
            await note("de vuelta en Inicio", tools: round == 1 || isLast)
        }
        await SelfTest.pause(20_000)
        await note("veinte segundos después, sin tocar nada", tools: true)
        ArtworkPipeline.purgeMemoryCache()
        await SelfTest.pause(1500)
        await note("sin carátulas ni textos guardados", tools: true)
    }

    /// De arriba abajo, sin saltarse nada: cada fila llega a montarse.
    private static func scrollThrough(step: Double) async {
        await SelfTest.pause(900)
        var offset = 0.0
        while let clip = SelfTest.pageClipView, let height = clip.documentView?.frame.height, offset < height - clip.bounds.height {
            SelfTest.scrollPage(to: offset)
            await SelfTest.pause(45)
            offset += step
        }
        await SelfTest.pause(900)
    }

    private static var number = 0

    private static func note(_ name: String, tools: Bool = false) async {
        print("  \(MemoryProbe.footprintMB().formatted(.number.precision(.fractionLength(1)))) MB  \(name)")
        guard let folder else { return }
        number += 1
        let prefix = "\(folder)/\(number < 10 ? "0" : "")\(number)-\(name.prefix { $0 != "," }.replacing(" ", with: "-"))", pid = "\(getpid())"
        await tool("/usr/bin/footprint", [pid], to: prefix + ".footprint.txt")
        guard tools else { return }
        await tool("/usr/bin/vmmap", ["-summary", pid], to: prefix + ".vmmap.txt")
        await tool("/usr/bin/heap", ["-s", "-H", pid], to: prefix + ".heap.txt")
    }

    /// Fuera del hilo principal: mientras miran, el sistema para el proceso a ratos.
    @concurrent
    private static func tool(_ path: String, _ arguments: [String], to output: String) async {
        FileManager.default.createFile(atPath: output, contents: nil)
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle(forWritingAtPath: output)
        process.standardError = process.standardOutput
        await withCheckedContinuation { done in
            process.terminationHandler = { _ in done.resume() }
            if (try? process.run()) == nil { process.terminationHandler = nil; done.resume() }
        }
    }
}
