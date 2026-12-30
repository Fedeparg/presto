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

        var launch = Launch()
        var steps: [Step] = []
        /// Lecturas de página desde la caché en disco (decodificación incluida).
        var cacheReads: [Timing] = []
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
        var report = Report()
        report.screenLocked = PrestoAppDelegate.isScreenLocked
        // Por si algo se queda colgado: el guion de medición no debe dejar la app abierta.
        Task.detached {
            try? await Task.sleep(for: .seconds(240))
            exit(2)
        }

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
        report.memoryAfterNavigation = memory()

        ArtworkPipeline.purgeMemoryCache()
        try? await Task.sleep(for: .milliseconds(500))
        report.memoryAfterPurge = memory()

        let samples = Metrics.recent
        report.cacheReads = samples.filter { $0.name == "page.fromCache" }.map { .init(name: $0.name, detail: anonymous($0.detail), ms: $0.milliseconds) }
        report.networkLoads = samples.filter { $0.name == "page.fromNetwork" || $0.name == "sidebar.fromNetwork" }.map { .init(name: $0.name, detail: anonymous($0.detail), ms: $0.milliseconds) }
        let requests = samples.filter { $0.name == "api.request" }.map(\.milliseconds).sorted()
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
        report.steps.append(.init(action: action, route: Self.anonymous(route), origin: origin, paintMs: paint.milliseconds))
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

    /// Espera a que no quede ninguna carga de red en marcha (ninguna medida nueva durante un rato).
    private static func settle(quiet: Duration = .milliseconds(1500), timeout: Duration = .seconds(60)) async {
        let start = ContinuousClock.now
        var last = Metrics.recent.last?.id ?? 0
        var lastChange = ContinuousClock.now
        while start.duration(to: .now) < timeout {
            try? await Task.sleep(for: .milliseconds(100))
            let current = Metrics.recent.last?.id ?? 0
            if current != last {
                last = current
                lastChange = .now
            } else if lastChange.duration(to: .now) >= quiet {
                return
            }
        }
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

    private static func finish(_ report: Report, output: URL, code: Int32) -> Never {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(report).write(to: output)
        try? AppEnvironment.shared.store.flushBlocking()
        exit(code)
    }
}
