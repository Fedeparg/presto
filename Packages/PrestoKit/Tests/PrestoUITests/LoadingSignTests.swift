import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Lo que se ve y lo que se dice entre pulsar una canción y que suene.
@MainActor
@Suite("La espera hasta que suena")
struct LoadingSignTests {
    enum Place: CaseIterable { case bar, mini }

    private static func song(_ id: String, isLoading: Bool) -> NowPlaying {
        // Tan larga que la línea de progreso no se mueve ni un punto durante la prueba.
        NowPlaying(id: id, trackIDs: [id], title: "Canción \(id)", artist: "Alguien", isPlaying: true, isLoading: isLoading, duration: 1_000_000)
    }

    /// - Parameter patience: `nil`, la de la app.
    private func mount(_ place: Place, _ player: PlayerBarModel, patience: Duration?, isAccessible: Bool = false) -> Mounted {
        let view: AnyView
        switch place {
        case .bar:
            let root = RootModel(source: EmptySource(), initialRoute: .home, player: player, isDebugPanelVisible: false)
            view = AnyView(PlayerBarView(player: player, root: root).environment(root))
        case .mini:
            view = AnyView(MiniPlayerSong(player: player))
        }
        let size = CGSize(width: 700, height: 60)
        return Mounted(patience.map { AnyView(view.environment(\.loadingPatience, $0)) } ?? view, size: size, isAccessible: isAccessible)
    }

    private struct MiniPlayerSong: View {
        let player: PlayerBarModel
        var body: some View { MiniPlayerText(now: player.nowPlaying, alignment: .leading) }
    }

    private func spins(_ mounted: Mounted) -> Bool {
        mounted.window.contentView?.layoutSubtreeIfNeeded()
        return !mounted.views(NSProgressIndicator.self).isEmpty
    }

    @Test("Si suena enseguida, no gira nada: ni antes ni con la canción ya sonando", arguments: Place.allCases)
    func aShortWaitShowsNothing(place: Place) async {
        let player = PlayerBarModel(nowPlaying: Self.song("1", isLoading: false))
        let mounted = mount(place, player, patience: nil)
        defer { mounted.close() }
        await mounted.settle()
        player.nowPlaying = Self.song("2", isLoading: true)
        await mounted.settle(3)
        #expect(!spins(mounted))
        player.nowPlaying = Self.song("2", isLoading: false)
        // El indicador de antes salía a los 250 ms de pulsar, aunque la canción sonara desde los 100.
        var hasSpun = false
        for _ in 0..<60 {
            hasSpun = hasSpun || spins(mounted)
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(!hasSpun)
    }

    @Test("La carátula se ve igual cargando que sonando")
    func theArtworkIsNotCovered() async throws {
        let player = PlayerBarModel(nowPlaying: Self.song("1", isLoading: true))
        let mounted = mount(.bar, player, patience: .seconds(3600))
        defer { mounted.close() }
        await mounted.settle(20)
        let loading = try mounted.pixels()
        player.nowPlaying = Self.song("1", isLoading: false)
        // Más de lo que dura cualquier fundido.
        await mounted.settle(120)
        #expect(try mounted.pixels() == loading)
    }

    @Test("Si se alarga sale la señal, y se va en cuanto suena, sin fundirse", arguments: Place.allCases)
    func aLongWaitIsSaidUntilItSounds(place: Place) async {
        let player = PlayerBarModel(nowPlaying: Self.song("1", isLoading: false))
        let mounted = mount(place, player, patience: .zero)
        defer { mounted.close() }
        for id in ["2", "3"] {
            await mounted.settle()
            #expect(!spins(mounted))
            player.nowPlaying = Self.song(id, isLoading: true)
            #expect(await mounted.until { spins(mounted) })
            player.nowPlaying = Self.song(id, isLoading: false)
            // Una vuelta para que SwiftUI se entere; el fundido de antes tardaba ocho décimas.
            await mounted.settle(3)
            #expect(!spins(mounted), "ya suena")
        }
    }

    @Test("De la tarjeta pulsada a su primera canción, la espera es la misma")
    func theWaitGoesOnFromTheCardToItsSong() async {
        let player = PlayerBarModel(nowPlaying: Self.song("card:1", isLoading: true))
        let mounted = mount(.bar, player, patience: .zero)
        defer { mounted.close() }
        #expect(await mounted.until { spins(mounted) })
        player.nowPlaying = Self.song("2", isLoading: true)
        for _ in 0..<5 {
            await mounted.settle(1)
            #expect(spins(mounted))
        }
    }

    @Test("En pausa no se espera nada", arguments: Place.allCases)
    func pausedIsNotWaiting(place: Place) async {
        var now = Self.song("1", isLoading: true)
        now.isPlaying = false
        let mounted = mount(place, PlayerBarModel(nowPlaying: now), patience: .zero)
        defer { mounted.close() }
        await mounted.settle(10)
        #expect(!spins(mounted))
    }

    @Test("VoiceOver dice que carga hasta que suena, y no se para en el indicador", arguments: Place.allCases)
    func isSpoken(place: Place) async throws {
        let player = PlayerBarModel(nowPlaying: Self.song("1", isLoading: true))
        let mounted = mount(place, player, patience: .zero, isAccessible: true)
        defer { mounted.close() }
        func value() -> String? { mounted.element("Canción 1, Alguien")?.value }
        #expect(await mounted.until { spins(mounted) && value() == L10n.loading.text }, "\(value() ?? "-")")
        #expect(!mounted.elements.contains { ["AXProgressIndicator", "AXBusyIndicator"].contains($0.role) })
        player.nowPlaying = Self.song("1", isLoading: false)
        #expect(await mounted.until { value() == L10n.playing.text }, "\(value() ?? "-")")
    }
}
