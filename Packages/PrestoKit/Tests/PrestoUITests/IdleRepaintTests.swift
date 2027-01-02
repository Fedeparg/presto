import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Con la ventana delante y sin tocar nada, SwiftUI solo vuelve a evaluar lo que se mueve: sonando, la
/// línea de progreso, y en pausa, nada. El autotest (`PRESTO_SELFTEST_ONLY=reposo`) mira además los vídeos
/// en marcha y la letra, pero necesita la pantalla encendida; esto, no.
@Suite("En reposo no se repinta nada alrededor", .alone)
struct IdleRepaintTests {
    /// En un proceso aparte: el recuento es de todo el proceso, y las demás pruebas montan estas mismas vistas a la vez.
    @Test("Sonando, solo la línea de progreso; en pausa, nada")
    func onlyThePlaybackLineMoves() async {
        await #expect(processExitsWith: .success) { try await IdleWindow().check() }
    }
}

/// La ventana entera con algo de cada cosa que se vigila.
@MainActor
private final class IdleWindow {
    /// Lo que tiene que contar al montarse. Sin esto, a quien se le quitara o cambiara el nombre al contador
    /// de una vista, la prueba seguiría pasando sin vigilarla.
    private static let watched: Set<String> = [
        "RootView", "ContentArea", "PlayerOverlay", "AnimatedArtwork",
        "SidebarView", "SidebarRows", "SidebarLabel", "SidebarPins", "SidebarAccountRow", "SidebarPlaylistRow",
        "PageView", "DetailPage", "TrackRowView", "TrackLeadingCell", "MediaCardView",
        "PlayerBarView", "TransportControls", "PlayingSong", "PanelControls", "PlaybackLine",
    ]
    /// Se nota todo lo que se repinte al menos cada tanto.
    private static let stretch = Duration.seconds(5)

    private let window: ShownWindow
    private let player: PlayerBarModel

    init() {
        _ = NSApplication.shared
        let source = RecordingSource()
        source.sidebar = SidebarContents(
            playlists: [SidebarPlaylist(id: "p1", name: "Lista", route: .playlist(id: "p1", library: true)), SidebarPlaylist(id: "p2", name: "Carpeta", children: [SidebarPlaylist(id: "p3", name: "Otra")])],
            pins: [SidebarPin(id: "f1", title: "Fijado", route: .album(id: "2", library: false))], account: SidebarAccount(name: "Alguien")
        )
        let tracks = (1...3).map { number in TrackRow(id: "\(number)", number: number, title: "Canción", artist: "Alguien", durationMs: 200_000) }
        let card = MediaCard(id: "c1", title: "Otro disco", route: .album(id: "2", library: false), motion: MotionSource(kind: .album, id: "2"))
        source.page = .detail(DetailHeader(title: "Disco"), tracks: tracks, more: [Shelf(id: "s1", title: "Más", items: [card])])
        // Tan larga que no se acaba a media prueba.
        player = PlayerBarModel(nowPlaying: NowPlaying(id: "e1", trackIDs: ["2"], title: "Canción", artist: "Alguien", isPlaying: true, duration: 100_000))
        window = ShownWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 1000), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: RootView(source: source, initialRoute: .album(id: "1", library: false), player: player))
    }

    func check() async throws {
        var missing = Self.watched
        await turns { missing = Self.watched.subtracting(BodyCount.counts.keys); return missing.isEmpty }
        try #require(missing.isEmpty, "vistas que no se cuentan: \(missing.sorted())")

        let playing = await strays(besides: ["PlaybackLine"], ticks: 5)
        #expect(playing.isEmpty, "sonando: \(playing)")
        player.nowPlaying?.isPlaying = false
        let paused = await strays(besides: [], ticks: 0)
        #expect(paused.isEmpty, "en pausa: \(paused)")
    }

    /// Lo que se evalúa sin estar en `moving` en un tramo en el que la línea de progreso avanza al menos `ticks`
    /// veces. Vacío en cuanto un tramo sale limpio; si no sale ninguno, lo del último: al montar la ventana o
    /// pausar, el primero lleva lo que aún se está colocando.
    private func strays(besides moving: Set<String>, ticks: Int) async -> [String: Int] {
        var extra: [String: Int] = [:]
        for _ in 1...4 {
            BodyCount.reset()
            let start = ContinuousClock.now
            let isComplete = await turns { start.duration(to: .now) >= Self.stretch && BodyCount.counts["PlaybackLine", default: 0] >= ticks }
            guard isComplete else { return ["la línea de progreso no avanza": BodyCount.counts["PlaybackLine", default: 0]] }
            extra = BodyCount.counts.filter { !moving.contains($0.key) }
            if extra.isEmpty { break }
        }
        return extra
    }

    /// Espera a que se cumpla. El tope va en turnos del hilo principal y no en segundos: con el Mac cargado se
    /// alarga con todo lo demás. Devuelve si se ha cumplido.
    @discardableResult private func turns(until condition: () -> Bool) async -> Bool {
        for _ in 0..<3000 {
            window.contentView?.layoutSubtreeIfNeeded()
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    /// Una ventana que el sistema da por vista sin estar en la pantalla: el reloj del reproductor solo avanza así.
    private final class ShownWindow: NSWindow {
        override var occlusionState: NSWindow.OcclusionState { .visible }
    }
}
