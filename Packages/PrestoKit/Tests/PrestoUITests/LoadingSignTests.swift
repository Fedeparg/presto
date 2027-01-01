import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Lo que se ve y lo que se dice entre pulsar una canción y que suene.
@MainActor
@Suite("La espera hasta que suena", .alone)
struct LoadingSignTests {
    enum Place: CaseIterable { case bar, mini }

    private static func song(_ id: String, isLoading: Bool) -> NowPlaying {
        // Tan larga que la línea de progreso no se mueve ni un punto durante la prueba.
        NowPlaying(id: id, trackIDs: [id], title: "Canción \(id)", artist: "Alguien", isPlaying: true, isLoading: isLoading, duration: 1_000_000)
    }

    /// Una espera que acaba cuando se le dice, y no antes, aunque ya no interese a nadie.
    @MainActor private final class Gate {
        private(set) var waiting: [CheckedContinuation<Void, Never>] = []
        private(set) var finished = 0
        var patience: LoadingPatience {
            LoadingPatience {
                await withCheckedContinuation { self.waiting.append($0) }
                self.finished += 1
            }
        }

        func openFirst() { waiting.removeFirst().resume() }

        func open() {
            for one in waiting { one.resume() }
            waiting = []
        }
    }

    /// Se dice en el acto.
    private static let none = LoadingPatience {}

    private func mount(_ place: Place, _ player: PlayerBarModel, patience: LoadingPatience, isAccessible: Bool = false) -> Mounted {
        let view: AnyView
        switch place {
        case .bar:
            let root = RootModel(source: EmptySource(), initialRoute: .home, player: player, isDebugPanelVisible: false)
            view = AnyView(PlayerBarView(player: player, root: root).environment(root))
        case .mini:
            view = AnyView(MiniPlayerSong(player: player))
        }
        return Mounted(view.environment(\.loadingPatience, patience), size: CGSize(width: 700, height: 60), isAccessible: isAccessible)
    }

    private struct MiniPlayerSong: View {
        let player: PlayerBarModel
        var body: some View { MiniPlayerText(now: player.nowPlaying) }
    }

    private func spins(_ mounted: Mounted) -> Bool {
        mounted.window.contentView?.layoutSubtreeIfNeeded()
        return !mounted.views(NSProgressIndicator.self).isEmpty
    }

    @Test("Si suena enseguida, no gira nada: ni antes ni con la canción ya sonando", arguments: Place.allCases)
    func aShortWaitShowsNothing(place: Place) async {
        let player = PlayerBarModel(nowPlaying: Self.song("1", isLoading: false))
        let gate = Gate()
        let mounted = mount(place, player, patience: gate.patience)
        defer { mounted.close() }
        player.nowPlaying = Self.song("2", isLoading: true)
        #expect(await mounted.until { !gate.waiting.isEmpty })
        #expect(!spins(mounted))
        player.nowPlaying = Self.song("2", isLoading: false)
        // La espera acaba con la canción ya sonando: antes, la rueda salía entonces.
        gate.open()
        #expect(await mounted.until { gate.finished == 1 })
        for _ in 0..<5 {
            await mounted.settle(1)
            #expect(!spins(mounted))
        }
        // Una espera que ya no vale acaba mientras carga la siguiente canción: esa cuenta la suya.
        player.nowPlaying = Self.song("3", isLoading: true)
        #expect(await mounted.until { gate.waiting.count == 1 })
        player.nowPlaying = Self.song("3", isLoading: false)
        await mounted.settle()
        player.nowPlaying = Self.song("4", isLoading: true)
        #expect(await mounted.until { gate.waiting.count == 2 })
        gate.openFirst()
        #expect(await mounted.until { gate.finished == 2 })
        for _ in 0..<5 {
            await mounted.settle(1)
            #expect(!spins(mounted))
        }
        gate.open()
        #expect(await mounted.until { spins(mounted) })
    }

    @Test("La carátula se ve igual cargando que sonando")
    func theArtworkIsNotCovered() async throws {
        let player = PlayerBarModel(nowPlaying: Self.song("1", isLoading: true))
        let gate = Gate()
        let mounted = mount(.bar, player, patience: gate.patience)
        defer {
            gate.open()
            mounted.close()
        }
        await mounted.settle(20)
        let loading = try mounted.pixels()
        player.nowPlaying = Self.song("1", isLoading: false)
        #expect(await mounted.until { (try? mounted.pixels()) == loading })
    }

    /// Solo la mitad izquierda: la señal sale a la derecha del título.
    private func leftHalf(_ mounted: Mounted) throws -> [HexColor] {
        let pixels = try mounted.pixels(), view = mounted.window.contentView!
        let wide = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds)).pixelsWide
        let perRow = (wide + 2) / 3
        return pixels.enumerated().filter { $0.offset % perRow < perRow / 2 }.map(\.element)
    }

    @Test("En el minirreproductor, la señal no mueve ni tapa un título corto, tampoco con la letra ampliada", arguments: [true, false], [1, 1.1, 1.5, 2])
    func theTitleStaysStill(isLarge: Bool, textScale: CGFloat) async throws {
        let player = PlayerBarModel(nowPlaying: Self.song("1", isLoading: false))
        let mounted = Mounted(Song(player: player, isLarge: isLarge).environment(\.textScale, textScale).environment(\.loadingPatience, Self.none), size: CGSize(width: 272, height: 90))
        defer { mounted.close() }
        await mounted.settle(10)
        let before = try leftHalf(mounted)
        #expect(Set(before.map { "\($0)" }).count > 1, "el título se pinta")
        player.nowPlaying = Self.song("1", isLoading: true)
        #expect(await mounted.until { spins(mounted) })
        // Mientras entra y cuando ya está.
        for _ in 0..<30 {
            await mounted.settle(1)
            #expect(try leftHalf(mounted) == before)
        }
        player.nowPlaying = Self.song("1", isLoading: false)
        await mounted.settle(3)
        #expect(try !spins(mounted) && leftHalf(mounted) == before)
    }

    private struct Song: View {
        let player: PlayerBarModel
        let isLarge: Bool
        var body: some View { MiniPlayerText(now: player.nowPlaying, isLarge: isLarge) }
    }

    @Test("Si se alarga sale la señal, y se va en cuanto suena, sin fundirse", arguments: Place.allCases)
    func aLongWaitIsSaidUntilItSounds(place: Place) async {
        let player = PlayerBarModel(nowPlaying: Self.song("1", isLoading: false))
        let mounted = mount(place, player, patience: Self.none)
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
        let mounted = mount(.bar, player, patience: Self.none)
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
        let mounted = mount(place, PlayerBarModel(nowPlaying: now), patience: Self.none)
        defer { mounted.close() }
        await mounted.settle(10)
        #expect(!spins(mounted))
    }

    @Test("VoiceOver dice que carga hasta que suena, y no se para en el indicador", arguments: Place.allCases)
    func isSpoken(place: Place) async throws {
        let player = PlayerBarModel(nowPlaying: Self.song("1", isLoading: true))
        let mounted = mount(place, player, patience: Self.none, isAccessible: true)
        defer { mounted.close() }
        func value() -> String? { mounted.element("Canción 1, Alguien")?.value }
        #expect(await mounted.until { spins(mounted) && value() == L10n.loading.text }, "\(value() ?? "-")")
        #expect(!mounted.elements.contains { ["AXProgressIndicator", "AXBusyIndicator"].contains($0.role) })
        player.nowPlaying = Self.song("1", isLoading: false)
        #expect(await mounted.until { value() == L10n.playing.text }, "\(value() ?? "-")")
    }
}
