// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import AppKit
import Metrics
import PrestoUI

/// Recorrido de medición: abre la app, pasa por un guion fijo de pantallas y deja en un
/// fichero JSON los tiempos y la memoria. Lo lanza `Scripts/measure.sh` con `PRESTO_MEASURE=/ruta.json`.
///
/// El guion es siempre el mismo para que las cifras de dos versiones se puedan comparar.
@MainActor
enum MeasureRun {
    struct Report: Codable {
        struct Launch: Codable {
            /// Desde que nace el proceso hasta que empieza el código de la app.
            var processMs: Double?
            /// Abrir la base de datos y montar la fuente de páginas.
            var environmentMs: Double?
            /// Desde que nace el proceso hasta que la ventana es visible.
            var windowMs: Double?
            /// Desde que nace el proceso hasta que hay contenido real pintado.
            var firstContentMs: Double?
            /// De dónde salió ese contenido: `cache` o `waited` (red).
            var firstContentOrigin: String?
        }

        struct Step: Codable {
            var action: String
            var route: String
            /// `retained` (seguía en memoria), `cache` (leída del disco) o `waited` (hubo que esperar a la red).
            var origin: String
            var paintMs: Double
            /// Segundos desde que nació el proceso.
            var at: Double
        }

        struct Timing: Codable {
            var name: String
            var detail: String
            var ms: Double
        }

        struct Memory: Codable {
            var appMB: Double
            var audioServiceMB: Double
            var totalMB: Double
        }

        /// Sincronización de la biblioteca: tiempos y recuentos, sin nada que diga qué hay en ella.
        struct Sync: Codable {
            /// Es la lectura inicial, o la continuación de una que se quedó a medias.
            var isInitial: Bool
            var outcome: String
            var ms: Double
            var requests: Int
            /// Desde que nace el proceso hasta que acaba.
            var finishedAtMs: Double
            var albums = 0
            var songs = 0
            var artists = 0
            var playlists = 0
            var playlistTracks = 0
        }

        var launch = Launch()
        var steps: [Step] = []
        /// Lecturas de página desde la caché en disco (decodificación incluida).
        var cacheReads: [Timing] = []
        /// Lecturas de página desde la biblioteca local, con la traducción a lo que se pinta incluida.
        var libraryReads: [Timing] = []
        var sync: Sync?
        /// Cargas completas de página desde la red.
        var networkLoads: [Timing] = []
        var apiRequestCount = 0
        var apiRequestMedianMs: Double?
        var memoryAfterLaunch: Memory?
        var memoryAfterNavigation: Memory?
        var memoryAfterPurge: Memory?
        var screenLocked = false
        var notes: [String] = []
    }

    static func run(output: URL) async -> Never {
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Medición")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        var report = Report()
        report.screenLocked = PrestoAppDelegate.isScreenLocked
        // Por si algo se queda colgado: el guion de medición no debe dejar la app abierta.
        Task.detached {
            try? await Task.sleep(for: .seconds(240))
            exit(2)
        }

        let samples = SampleLog()
        guard await waitForPaint(after: 0, timeout: .seconds(30)) != nil else {
            report.notes.append("La primera página no llegó a pintarse en 30 s.")
            finish(report, output: output, code: 1)
        }
        await settle()
        report.launch = launch()
        report.memoryAfterLaunch = memory()

        // Primera visita a cada sección de la biblioteca, luego vuelta por las ya visitadas.
        let sections: [Route] = [.recentlyAdded, .libraryAlbums, .librarySongs, .libraryArtists]
        for route in sections { await visit(route, action: "primera visita", into: &report) }
        await settle()
        for route in [Route.home] + sections + [.home] { await visit(route, action: "sección ya visitada", into: &report) }

        // Abrir un álbum de la biblioteca y volver.
        if case .grid(_, let cards) = AppEnvironment.shared.pages.cachedState(for: .libraryAlbums)?.content, let album = cards.lazy.compactMap(\.route).first {
            await visit(.libraryAlbums, action: "sección ya visitada", into: &report)
            await step(action: "abrir álbum", route: album, into: &report) { UIAutomation.open(album) }
            await settle()
            await step(action: "volver atrás", route: .libraryAlbums, into: &report) { UIAutomation.goBack() }
            await step(action: "abrir álbum otra vez", route: album, into: &report) { UIAutomation.open(album) }
        } else {
            report.notes.append("No había álbumes en la biblioteca: sin medir la página de álbum.")
        }
        await settle()
        // La lectura inicial dura unos 30 s y el recorrido se hace a la vez, como le pasaría a alguien.
        report.sync = await waitForSync(timeout: .seconds(120))
        if report.sync == nil { report.notes.append("La sincronización de la biblioteca no terminó en 120 s.") }
        report.memoryAfterNavigation = memory()

        ArtworkPipeline.purgeMemoryCache()
        try? await Task.sleep(for: .milliseconds(500))
        report.memoryAfterPurge = memory()

        let all = samples.finish()
        report.libraryReads = all.filter { $0.name == "page.fromLibrary" }.map { .init(name: $0.name, detail: anonymous($0.detail), ms: $0.milliseconds) }
        report.cacheReads = all.filter { $0.name == "page.fromCache" }.map { .init(name: $0.name, detail: anonymous($0.detail), ms: $0.milliseconds) }
        report.networkLoads = all.filter { $0.name == "page.fromNetwork" || $0.name == "sidebar.fromNetwork" }.map { .init(name: $0.name, detail: anonymous($0.detail), ms: $0.milliseconds) }
        let requests = all.filter { $0.name == "api.request" }.map(\.milliseconds).sorted()
        report.apiRequestCount = requests.count
        report.apiRequestMedianMs = requests.isEmpty ? nil : requests[requests.count / 2]
        finish(report, output: output, code: 0)
    }

    // MARK: Pasos

    private static func visit(_ route: Route, action: String, into report: inout Report) async {
        await step(action: action, route: route, into: &report) { UIAutomation.select(section: route) }
    }

    private static func step(action: String, route: Route, into report: inout Report, _ perform: () -> Void) async {
        let before = Metrics.recent.last?.id ?? 0
        perform()
        guard let paint = await waitForPaint(after: before, timeout: .seconds(20)) else {
            report.notes.append("«\(action)» en \(route.name): no se pintó en 20 s.")
            return
        }
        // El detalle de la medida es «ruta · origen».
        let origin = paint.detail.split(separator: " · ").last.map(String.init) ?? ""
        report.steps.append(.init(action: action, route: Self.anonymous(route), origin: origin, paintMs: paint.milliseconds, at: AppBootstrap.millisecondsSinceProcessStart() / 1000))
        try? await Task.sleep(for: .milliseconds(150))
    }

    /// Los identificadores de la biblioteca son datos de la cuenta: no salen en el informe.
    private static func anonymous(_ route: Route) -> String {
        route.name.split(separator: ":").first.map(String.init) ?? route.name
    }

    /// «library-album:l.abc · hit» → «library-album · hit».
    private static func anonymous(_ detail: String) -> String {
        detail.replacing(/:[^ ]+/, with: "")
    }

    private static func waitForPaint(after id: UInt64, timeout: Duration) async -> Metrics.Sample? {
        let start = ContinuousClock.now
        while start.duration(to: .now) < timeout {
            if let sample = Metrics.recent.first(where: { $0.id > id && $0.name == "page.paint" && !$0.detail.hasSuffix("abandoned") }) { return sample }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return nil
    }

    /// Espera a que no quede ninguna página cargando y no haya medidas nuevas durante un rato. Las de
    /// la sincronización no cuentan: va en segundo plano.
    private static func settle(quiet: Duration = .milliseconds(1500), timeout: Duration = .seconds(60)) async {
        let start = ContinuousClock.now
        func latest() -> UInt64 {
            Metrics.recent.last { sample in !["library.", "api.", "music.", "page.fromLibrary"].contains { sample.name.hasPrefix($0) } }?.id ?? 0
        }
        var last = latest()
        var lastChange = ContinuousClock.now
        while start.duration(to: .now) < timeout {
            try? await Task.sleep(for: .milliseconds(100))
            let current = latest()
            if current != last || AppEnvironment.shared.pages.isLoading {
                last = current
                lastChange = .now
            } else if lastChange.duration(to: .now) >= quiet {
                return
            }
        }
    }

    private static func waitForSync(timeout: Duration) async -> Report.Sync? {
        let library = AppEnvironment.shared.library
        let start = ContinuousClock.now
        while start.duration(to: .now) < timeout {
            guard let last = library.lastSync else {
                try? await Task.sleep(for: .milliseconds(50))
                continue
            }
            var sync = Report.Sync(isInitial: last.isInitial, outcome: last.outcome.rawValue, ms: last.milliseconds, requests: last.requests, finishedAtMs: last.finishedAt)
            sync.albums = (try? library.store.count(of: .albums(.title))) ?? 0
            sync.songs = (try? library.store.count(of: .songs(.title))) ?? 0
            sync.artists = (try? library.store.count(of: .artists)) ?? 0
            let playlists = (try? library.store.recentlyAddedPlaylists(limit: .max)) ?? []
            sync.playlists = playlists.count
            sync.playlistTracks = playlists.reduce(0) { $0 + ($1.trackCount ?? 0) }
            return sync
        }
        return nil
    }

    // MARK: Lecturas

    private static func launch() -> Report.Launch {
        let samples = Metrics.recent
        func first(_ name: String) -> Metrics.Sample? { samples.first { $0.name == name } }
        let content = first("launch.firstContent")
        return .init(
            processMs: first("launch.process")?.milliseconds,
            environmentMs: first("launch.environment")?.milliseconds,
            windowMs: first("launch.window")?.milliseconds,
            firstContentMs: content?.milliseconds,
            firstContentOrigin: content?.detail
        )
    }

    private static func memory() -> Report.Memory {
        let reading = MemoryProbe.read()
        return .init(appMB: reading.appMB, audioServiceMB: reading.audioServiceMB, totalMB: reading.totalMB)
    }

    /// Copia de todas las medidas. `Metrics` solo recuerda las 300 últimas y la lectura inicial de la
    /// biblioteca hace más del doble.
    @MainActor
    private final class SampleLog {
        private var samples: [Metrics.Sample] = []
        private var task: Task<Void, Never>?

        init() {
            task = Task { [weak self] in
                while !Task.isCancelled {
                    self?.collect()
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }

        func finish() -> [Metrics.Sample] {
            task?.cancel()
            collect()
            return samples
        }

        private func collect() {
            let last = samples.last?.id ?? 0
            samples += Metrics.recent.filter { $0.id > last }
        }
    }

    private static func finish(_ report: Report, output: URL, code: Int32) -> Never {
        MainThreadProfiler.writeReport()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(report).write(to: output)
        try? AppEnvironment.shared.store.flushBlocking()
        exit(code)
    }
}
#endif
