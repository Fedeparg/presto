import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Con la ventana delante y sin tocar nada, SwiftUI solo vuelve a evaluar lo que se mueve: sonando, la
/// línea de progreso, y en pausa, nada. El autotest (`PRESTO_SELFTEST_ONLY=reposo`) mira además las
/// carátulas animadas y la letra, pero necesita la pantalla encendida; esto, no.
@MainActor
@Suite("En reposo no se repinta nada alrededor")
struct IdleRepaintTests {
    @Test("Sonando, solo la línea de progreso; en pausa, nada")
    func onlyThePlaybackLineMoves() async throws {
        _ = NSApplication.shared
        let tracks = (1...3).map { TrackRow(id: "\($0)", number: $0, title: "Canción", artist: "Alguien", durationMs: 200_000) }
        let source = RecordingSource()
        source.page = .detail(DetailHeader(title: "Disco"), tracks: tracks, more: [])
        // Tan larga que no se acaba a media prueba.
        let player = PlayerBarModel(nowPlaying: NowPlaying(id: "e1", trackIDs: ["2"], title: "Canción", artist: "Alguien", isPlaying: true, duration: 10_000))
        let window = ShownWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        var cells = BodyCount.counts["TrackLeadingCell", default: 0], built = 0
        window.contentView = NSHostingView(rootView: RootView(source: source, initialRoute: .album(id: "1", library: false), player: player))
        defer { window.contentView = nil }
        window.layoutIfNeeded()
        // Con las tres filas puestas, la que suena incluida: su celda es de lo que se mira. Se suman las subidas
        // del recuento, que otra prueba puede poner a cero.
        let limit = ContinuousClock.now + .seconds(60)
        while built < tracks.count, ContinuousClock.now < limit {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
            let now = BodyCount.counts["TrackLeadingCell", default: 0]
            (built, cells) = (built + max(0, now - cells), now)
        }
        #expect(built >= tracks.count)

        let playing = await strays(besides: ["PlaybackLine"], ticks: 2)
        try #require(playing.isEmpty, "sonando: \(playing)")

        player.nowPlaying?.isPlaying = false
        let paused = await strays(besides: [], ticks: 0)
        #expect(paused.isEmpty, "en pausa: \(paused)")
    }

    /// Lo que se evalúa sin parar sin estar en `moving`: lo que aparece en todos los tramos de algo más de un
    /// segundo en los que la línea de progreso avanza al menos `ticks` veces.
    ///
    /// El recuento es de todo el proceso y las pruebas van a la vez: lo que evalúa otra prueba falta en algún
    /// tramo y queda descartado; lo de una vista que se repinta sin parar está en todos. Devuelve vacío en cuanto
    /// no queda sospechosa y, pasado un minuto, las que queden. No pone el recuento a cero, que se lo quitaría
    /// a las demás.
    private func strays(besides moving: Set<String>, ticks: Int) async -> [String: Int] {
        let limit = ContinuousClock.now + .seconds(60), stretch = Duration.milliseconds(1200)
        var suspects = ["ningún tramo completo": 0], hasMeasured = false
        while !suspects.isEmpty, ContinuousClock.now < limit {
            let before = BodyCount.counts, start = ContinuousClock.now
            var seen: [String: Int] = [:], wasReset = false
            repeat {
                try? await Task.sleep(for: .milliseconds(20))
                let now = BodyCount.counts
                wasReset = before.contains { now[$0.key, default: 0] < $0.value }
                seen = now.merging(before) { $0 - $1 }.filter { $0.value > 0 }
            } while !wasReset && ContinuousClock.now < limit && (start.duration(to: .now) < stretch || seen["PlaybackLine", default: 0] < ticks)
            // Un tramo cortado por el plazo no dice nada: sin tiempo para evaluar, parecería limpio.
            guard !wasReset, start.duration(to: .now) >= stretch, seen["PlaybackLine", default: 0] >= ticks else { continue }
            let extra = seen.filter { !moving.contains($0.key) }
            suspects = hasMeasured ? extra.filter { suspects[$0.key] != nil } : extra
            hasMeasured = true
        }
        return suspects
    }

    /// Una ventana que el sistema da por vista sin estar en la pantalla: el reloj del reproductor solo avanza así.
    private final class ShownWindow: NSWindow {
        override var occlusionState: NSWindow.OcclusionState { .visible }
    }
}
