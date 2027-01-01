import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

@Suite("Las líneas que se desplazan")
struct MarqueeRunTests {
    private func run(_ length: CGFloat, room: CGFloat = 200, isAllowed: Bool = true) -> MarqueeRun { MarqueeRun(text: "a", length: length, room: room, isAllowed: isAllowed) }

    @Test("Solo se mueve lo que no cabe, y nunca con «Reducir movimiento»")
    func movesOnlyWhenNeeded() {
        #expect(run(150).distance == nil && run(200).distance == nil && run(200.3).distance == nil, "cabe, o le sobra un redondeo")
        #expect(run(300).distance == 300 + MarqueeRun.gap)
        #expect(run(300, isAllowed: false).distance == nil)
        #expect(run(300, room: 0).distance == nil, "aún sin medir")
    }

    @Test("Siempre a la misma velocidad")
    func steadySpeed() {
        #expect(run(300).duration == Double((300 + MarqueeRun.gap) / MarqueeRun.speed) && run(150).duration == 0)
    }

    @Test("Empieza por la derecha lo que empieza en árabe o en hebreo, lleve lo que lleve delante o detrás", arguments: [
        ("أغنية بعنوان", true), ("שיר", true), ("«12» שיר", true), ("أغنية (Remix)", true), ("Song (أغنية)", false), ("Canción", false), ("夜に駆ける", false), ("123", false), ("", false),
    ])
    func startsAtRight(text: String, atRight: Bool) {
        #expect(MarqueeRun(text: text, length: 300, room: 200, isAllowed: true).startsAtRight == atRight)
    }
}

/// Montadas, y con las esperas en manos de la prueba.
@MainActor
@Suite("Una línea que se desplaza", .alone)
struct MarqueeTextTests {
    @MainActor private final class Gate {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private(set) var asked: [Duration] = []
        var pace: MarqueePace {
            MarqueePace { time in
                self.asked.append(time)
                await withCheckedContinuation { self.waiting.append($0) }
            }
        }

        func open() {
            let all = waiting
            waiting = []
            for one in all { one.resume() }
        }
    }

    private static let long = "Una canción con un título que no cabe de ninguna manera"

    /// Lo que se le ha pedido: en una ventana que no se enseña, Core Animation no guarda la animación. Que la haya lo mira
    /// la autoprueba, en una de verdad.
    private func isMoving(_ mounted: Mounted) -> Bool { mounted.views(MarqueeTrack.self).contains(where: \.isMoving) }

    @Test("Espera, se mueve, da dos vueltas y se para")
    func twoLaps() async throws {
        let gate = Gate()
        let mounted = Mounted(MarqueeText(text: Self.long).environment(\.marqueePace, gate.pace), size: CGSize(width: 120, height: 20))
        defer {
            gate.open()
            mounted.close()
        }
        #expect(await mounted.until { gate.asked == [MarqueeRun.rest] })
        await mounted.settle()
        let still = try mounted.pixels()
        #expect(Set(still.map { "\($0)" }).count > 1 && !isMoving(mounted), "quieta al salir, y se ve")
        #expect(mounted.views(MarqueeTrack.self).allSatisfy { $0.frame.width <= 120 && $0.host.frame.width > 240 }, "mide lo que se ve, y el resto asoma")
        for lap in 1...MarqueeRun.laps {
            gate.open()
            #expect(await mounted.until { gate.asked.count == lap * 2 && isMoving(mounted) })
            #expect(try #require(gate.asked.last) > .seconds(5))
            gate.open()
            if lap < MarqueeRun.laps { #expect(await mounted.until { gate.asked.count == lap * 2 + 1 }) }
        }
        #expect(await mounted.until { (try? mounted.pixels()) == still }, "acaba como empezó")
        await mounted.settle(20)
        #expect(gate.asked.count == MarqueeRun.laps * 2, "y no vuelve a empezar")
    }

    /// En la fila pequeña del minirreproductor el título está arriba del todo, debajo de la barra de título.
    @Test("Debajo de la barra de título se ve en su sitio")
    func underTheTitleBar() async throws {
        let gate = Gate()
        func lines(_ text: String) async throws -> Set<Int> {
            let view = VStack(spacing: 0) { MarqueeText(text: text); Spacer(minLength: 0) }.ignoresSafeArea().environment(\.marqueePace, gate.pace)
            let mounted = Mounted(view, size: CGSize(width: 120, height: 90), styleMask: [.titled, .fullSizeContentView])
            defer { mounted.close() }
            await mounted.settle(10)
            #expect(mounted.views(MarqueeTrack.self).isEmpty == (text == "Uno"))
            return try mounted.inkedRows(in: CGRect(x: 0, y: 0, width: 24, height: 60))
        }
        // «U» sale en los dos: la misma letra, a la misma altura.
        let still = try await lines("Uno"), moving = try await lines("Uno " + Self.long)
        #expect(!still.isEmpty && still == moving, "\(still.sorted()) \(moving.sorted())")
        gate.open()
    }

    @Test("El título de la canción siguiente sale parado y desde el principio, aunque el de antes estuviera en marcha")
    func theNextTextStartsStill() async {
        let gate = Gate(), player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: Self.long + " 1", artist: "A", isPlaying: true))
        // Los dos miden lo mismo: la línea nueva es una sola, sin otra de paso hasta que se vuelve a medir.
        let mounted = Mounted(Digits(player: player).environment(\.marqueePace, gate.pace), size: CGSize(width: 180, height: 48))
        defer {
            gate.open()
            mounted.close()
        }
        #expect(await mounted.until { gate.asked.count == 1 })
        gate.open()
        #expect(await mounted.until { isMoving(mounted) })
        let before = mounted.views(MarqueeTrack.self)
        player.nowPlaying?.title = Self.long + " 2"
        func new() -> [MarqueeTrack] { mounted.views(MarqueeTrack.self).filter { !before.contains($0) } }
        #expect(await mounted.until { !new().isEmpty && gate.asked.count == 3 })
        await mounted.settle()
        // Que ahora esté parada no basta: con la vuelta ya pedida, se vería arrancar a medias y saltar.
        #expect(new().count == 1 && new().allSatisfy { !$0.isMoving && $0.travel == nil })
        gate.open()
        #expect(await mounted.until { new().contains { $0.isMoving && $0.travel != nil } })
    }

    private struct Digits: View {
        let player: PlayerBarModel
        var body: some View { MarqueeText(text: player.nowPlaying?.title ?? "").monospacedDigit() }
    }

    @Test("En árabe se ve el principio, que está a la derecha, y se mueve hacia allí; en español, al revés", arguments: [true, false])
    func bothDirections(isArabic: Bool) async throws {
        let gate = Gate(), text = isArabic ? "أغنية بعنوان طويل جدا لا يتسع في هذا السطر أبدا" : Self.long
        let mounted = Mounted(MarqueeText(text: text).environment(\.marqueePace, gate.pace), size: CGSize(width: 120, height: 20))
        defer {
            gate.open()
            mounted.close()
        }
        #expect(await mounted.until { gate.asked.count == 1 })
        await mounted.settle()
        let track = try #require(mounted.views(MarqueeTrack.self).first)
        #expect(track.host.frame.width > 240 && track.bounds.width <= 120)
        #expect(isArabic ? abs(track.host.frame.maxX - track.bounds.maxX) < 0.5 : track.host.frame.minX == 0, "\(track.host.frame) en \(track.bounds)")
        // El borde por el que sigue está fundido, y el del principio se ve entero.
        func ink(_ columns: Range<Int>) throws -> Double { try mounted.ink(in: CGRect(x: columns.lowerBound, y: 0, width: columns.count, height: 20)) }
        #expect(try isArabic ? ink(0..<3) < 0.3 && ink(108..<120) > 0.5 : ink(117..<120) < 0.3 && ink(0..<12) > 0.5)
        gate.open()
        #expect(await mounted.until { track.isMoving })
        #expect(try #require(track.travel) * (isArabic ? 1 : -1) > 240)
    }

    private struct Line: View {
        let window: RootModel
        var body: some View { MarqueeText(text: MarqueeTextTests.long).environment(\.isWindowShown, window.isWindowVisible) }
    }

    @Test("Con la ventana tapada no se mueve, y al volver a verse empieza otra vez")
    func onlyWhileItIsSeen() async {
        let gate = Gate(), root = RootModel(source: EmptySource(), initialRoute: .home, isDebugPanelVisible: false)
        let mounted = Mounted(Line(window: root).environment(\.marqueePace, gate.pace), size: CGSize(width: 120, height: 20))
        defer {
            gate.open()
            mounted.close()
        }
        #expect(await mounted.until { gate.asked.count == 1 })
        gate.open()
        #expect(await mounted.until { isMoving(mounted) })
        root.isWindowVisible = false
        #expect(await mounted.until { mounted.views(MarqueeTrack.self).isEmpty })
        gate.open()
        await mounted.settle(20)
        #expect(gate.asked.count == 2, "tapada no espera a nada")
        root.isWindowVisible = true
        #expect(await mounted.until { gate.asked.count == 3 && !mounted.views(MarqueeTrack.self).isEmpty })
        gate.open()
        #expect(await mounted.until { isMoving(mounted) })
    }

    @Test("La señal de carga no le quita ancho: ni al salir ni al irse vuelve a empezar")
    func theLoadingSignDoesNotRestartIt() async {
        let gate = Gate(), player = PlayerBarModel(nowPlaying: nil)
        func song(isLoading: Bool) -> NowPlaying { NowPlaying(id: "1", trackIDs: ["1"], title: Self.long, artist: "A", isPlaying: true, isLoading: isLoading, duration: 1_000_000) }
        player.nowPlaying = song(isLoading: false)
        let mounted = Mounted(
            Title(player: player).environment(\.marqueePace, gate.pace).environment(\.loadingPatience, LoadingPatience {}), size: CGSize(width: 180, height: 48)
        )
        defer {
            gate.open()
            mounted.close()
        }
        #expect(await mounted.until { gate.asked.count == 1 })
        gate.open()
        #expect(await mounted.until { gate.asked.count == 2 })
        for isLoading in [true, false] {
            player.nowPlaying = song(isLoading: isLoading)
            #expect(await mounted.until { mounted.views(NSProgressIndicator.self).isEmpty != isLoading })
            await mounted.settle(20)
            #expect(gate.asked.count == 2 && isMoving(mounted))
        }
    }

    private struct Title: View {
        let player: PlayerBarModel
        var body: some View { MiniPlayerText(now: player.nowPlaying, isLarge: true) }
    }
}
