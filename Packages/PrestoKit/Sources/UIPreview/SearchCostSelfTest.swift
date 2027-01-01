import AppKit
import Metrics
import PrestoUI

/// Lo que le cuesta al hilo principal abrir Buscar y cada letra que se escribe en él, para comparar una versión con
/// otra. Con `PRESTO_SELFTEST_ONLY=search-cost`. Los resultados, en `docs/fases/fase-10-busqueda.md`.
@MainActor
enum SearchCostSelfTest {
    private static let words = ["marea", "azotea", "ciudad", "verano"]

    static func run() async {
        print("\nLo que cuesta Buscar:")
        // La biblioteca de mentira se prepara al usarla la primera vez.
        _ = PreviewSearch.shared.searchLibrary("x", limitPerKind: 1)
        let wasSearchingLibrary = UIAutomation.isSearchingLibrary
        defer { UIAutomation.isSearchingLibrary = wasSearchingLibrary }
        UIAutomation.isSearchingLibrary = false
        await opening("")
        PreviewSearch.shared.rememberSome()
        await opening(", con búsquedas recientes")
        await typing("catálogo, deprisa (sin esperar a las sugerencias)", milliseconds: 120)
        await typing("catálogo, despacio (llegan con cada letra)", milliseconds: 420)
        UIAutomation.isSearchingLibrary = true
        await typing("biblioteca", milliseconds: 120)
    }

    private static func opening(_ name: String) async {
        var paints: [Double] = [], turns: [FrameMonitor.Turn] = [], longest: [Double] = [], work: [Double] = []
        for round in 0..<9 {
            UIAutomation.select(section: .home)
            await SelfTest.pause(900)
            let monitor = FrameMonitor(), mark = SelfTest.metricsMark
            monitor.start(in: SelfTest.window)
            UIAutomation.select(section: .search)
            await SelfTest.pause(600)
            monitor.stop()
            guard round > 0 else { continue }
            turns = monitor.turns
            longest.append(turns.map(\.milliseconds).max() ?? 0)
            work.append(turns.reduce(0) { $0 + $1.instructions })
            if let paint = Metrics.recent.first(where: { $0.id > mark && $0.name == "page.paint" }) { paints.append(paint.milliseconds) }
        }
        print("  abrir Buscar\(name): \(summary(paints)) ms hasta pintarse; la vuelta más larga, \(summary(longest)) ms; \(summary(work)) millones de instrucciones")
    }

    private static func typing(_ name: String, milliseconds: Int) async {
        UIAutomation.showSearch()
        UIAutomation.search("")
        await SelfTest.pause(600)
        var longest: [Double] = [], cpu: [Double] = [], work: [Double] = [], first: [Double] = []
        for (round, word) in ([words[0]] + words).enumerated() {
            BodyCount.reset()
            for (index, letter) in word.enumerated() {
                let monitor = FrameMonitor()
                monitor.start(in: SelfTest.window)
                SelfTest.key(String(letter), code: 0)
                await SelfTest.pause(milliseconds)
                monitor.stop()
                guard round > 0 else { continue }
                let slowest = monitor.turns.map(\.milliseconds).max() ?? 0
                if index == 0 { first.append(slowest) } else { longest.append(slowest) }
                cpu.append(monitor.turns.reduce(0) { $0 + $1.cpu } * 1000)
                work.append(monitor.turns.reduce(0) { $0 + $1.instructions })
            }
            await SelfTest.pause(500)
            SelfTest.check("\(name): queda escrito «\(word)»", UIAutomation.searchText == word)
            if round == words.count { print("  evaluaciones en la última palabra: \(BodyCount.counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))") }
            UIAutomation.search("")
            await SelfTest.pause(500)
        }
        print("  \(name): vuelta más larga por letra, \(summary(longest)) ms; la primera letra, \(summary(first)) ms; hilo principal por letra, \(summary(cpu)) ms y \(summary(work)) millones de instrucciones")
    }

    /// Mediana y peor.
    private static func summary(_ values: [Double]) -> String {
        guard !values.isEmpty else { return "-" }
        let sorted = values.sorted()
        func text(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }
        return "\(text(sorted[sorted.count / 2])) (peor \(text(sorted[sorted.count - 1])))"
    }
}
