import AVFoundation
import Foundation
import Network
import Synchronization
import Testing
@testable import PrestoUI

private func variant(_ width: Int, _ height: Int, kbps: Double, hevc: Bool = true, hdr: Bool = false) -> MotionVariant {
    MotionVariant(url: URL(string: "https://example.com/\(width)x\(height)-\(Int(kbps))-\(hevc)")!, width: width, height: height, bitRate: kbps * 1000, isHEVC: hevc, isHDR: hdr)
}

@Suite("Elección de la resolución")
struct MotionVariantTests {
    /// Las de un álbum de verdad.
    let square = [
        variant(360, 360, kbps: 262, hevc: false), variant(360, 360, kbps: 139), variant(456, 456, kbps: 213), variant(486, 486, kbps: 248),
        variant(486, 486, kbps: 666, hevc: false), variant(768, 768, kbps: 547), variant(960, 960, kbps: 864), variant(1080, 1080, kbps: 1054),
        variant(2160, 2160, kbps: 4088),
    ]
    /// Las de la cabecera de un artista de verdad.
    let wide = [
        variant(480, 270, kbps: 217), variant(768, 432, kbps: 759), variant(1024, 576, kbps: 1460), variant(1024, 576, kbps: 2000, hevc: false),
        variant(1280, 720, kbps: 2065), variant(1920, 1080, kbps: 2663), variant(3840, 2160, kbps: 6876),
    ]

    @Test("La más pequeña que se ve bien a cada tamaño")
    func smallestThatLooksGood() {
        // 270 puntos en Retina; con 486 se amplía un 11 %.
        #expect(MotionVariant.best(for: CGSize(width: 540, height: 540), among: square)?.width == 486)
        // 190 puntos en Retina, y 270 en una pantalla normal.
        #expect(MotionVariant.best(for: CGSize(width: 380, height: 380), among: square)?.width == 360)
        #expect(MotionVariant.best(for: CGSize(width: 270, height: 270), among: square)?.width == 360)
        #expect(MotionVariant.best(for: CGSize(width: 800, height: 800), among: square)?.width == 768)
    }

    @Test("Nunca pasa del tope, aunque se quede corta")
    func neverOverTheLimit() {
        #expect(MotionVariant.best(for: CGSize(width: 2200, height: 800), among: wide)?.width == 1024)
        #expect(MotionVariant.best(for: CGSize(width: 1600, height: 1600), among: square)?.width == 768)
        #expect(MotionVariant.best(for: CGSize(width: 540, height: 540), among: [variant(1080, 1080, kbps: 100)]) == nil)
        #expect(MotionVariant.best(for: CGSize(width: 540, height: 540), among: []) == nil)
    }

    @Test("Cuenta el lado que se queda corto al llenar el hueco")
    func coversBothSides() {
        // Hueco apaisado estrecho: manda el ancho. Hueco cuadrado: manda el alto.
        #expect(MotionVariant.best(for: CGSize(width: 800, height: 200), among: wide)?.width == 768)
        #expect(MotionVariant.best(for: CGSize(width: 432, height: 432), among: wide)?.width == 768)
    }

    @Test("A igual tamaño, HEVC y la que menos descarga; nunca HDR")
    func prefersEfficientOnes() {
        let options = [variant(486, 486, kbps: 100, hevc: false), variant(486, 486, kbps: 500), variant(486, 486, kbps: 300), variant(486, 486, kbps: 50, hdr: true)]
        let best = MotionVariant.best(for: CGSize(width: 540, height: 540), among: options)
        #expect(best?.isHEVC == true && best?.bitRate == 300_000)
        // Sin HEVC vale H.264, como en las playlists de Apple.
        #expect(MotionVariant.best(for: CGSize(width: 540, height: 540), among: [variant(480, 480, kbps: 0, hevc: false)])?.width == 480)
    }
}

@Suite("Cuándo se mueve una carátula")
struct MotionConditionsTests {
    private func plan(_ change: (inout MotionConditions) -> Void) -> MotionPlan {
        var conditions = MotionConditions()
        change(&conditions)
        return conditions.plan
    }

    @Test("A la vista y sin impedimentos, se mueve")
    func plays() { #expect(plan { _ in } == .play) }

    @Test("Lo que la apaga del todo")
    func off() {
        #expect(plan { $0.hasVideo = false } == .off)
        #expect(plan { $0.isEnabled = false } == .off)
        #expect(plan { $0.accessibility.reducesMotion = true } == .off)
        #expect(plan { $0.accessibility.autoplaysAnimatedImages = false } == .off)
        #expect(plan { $0.accessibility.dimsFlashingLights = true } == .off)
        #expect(plan { $0.isLowPower = true } == .off)
        #expect(plan { $0.isMemoryShort = true } == .off)
    }

    @Test("Si no se ve, se para al momento y se suelta enseguida")
    func hidden() {
        #expect(plan { $0.isOnScreen = false } == .pause(releaseAfter: MotionConditions.hiddenGrace))
        #expect(plan { $0.isWindowVisible = false } == .pause(releaseAfter: MotionConditions.hiddenGrace))
        // Con otra app delante y además tapada, manda lo más estricto.
        #expect(plan { $0.isWindowVisible = false; $0.isAppActive = false } == .pause(releaseAfter: MotionConditions.hiddenGrace))
    }

    @Test("Con otra app delante frena enseguida")
    func inactive() {
        #expect(plan { $0.isAppActive = false } == .brake(releaseAfter: MotionConditions.inactiveGrace))
        #expect(plan { $0.isAppActive = false; $0.isLowPower = true } == .off)
    }
}

@Suite("Accesibilidad de las carátulas")
struct ArtworkAccessibilityTests {
    /// Contraste del blanco sobre un fotograma blanco oscurecido (fórmula de WCAG).
    private func ratio(_ opacity: Double) -> Double {
        let level = 1 - opacity
        let luminance = level <= 0.04045 ? level / 12.92 : pow((level + 0.055) / 1.055, 2.4)
        return 1.05 / (luminance + 0.05)
    }

    @Test("El nombre del artista se lee hasta sobre un fotograma blanco")
    func contrast() {
        #expect(ratio(HeroTextScrim.opacity(.standard)) >= 3)
        #expect(ratio(HeroTextScrim.opacity(.increased)) >= 7)
    }

    @Test("La carátula dice de qué es")
    func label() {
        #expect(L10n.artworkOf.text("Ámbar").contains("Ámbar"))
        #expect(L10n.artworkOf.text("Ámbar") != "Ámbar")
    }
}

/// El modo de bajo consumo del Mac, sin tocar el de verdad.
@MainActor
final class PretendMac {
    var isLowPower: Bool
    init(isLowPower: Bool) { self.isLowPower = isLowPower }
}

@MainActor
@Suite("Ajustes comunes de las carátulas animadas")
struct MotionSettingsTests {
    @Test("El interruptor")
    func environmentSwitch() {
        #expect(MotionSettings(environment: [:]).isEnabled)
#if !PRESTO_PUBLICA
        #expect(MotionSettings(environment: ["PRESTO_ANIMATED_ARTWORK": "1"]).isEnabled)
        #expect(!MotionSettings(environment: ["PRESTO_ANIMATED_ARTWORK": "0"]).isEnabled)
#endif
    }

    /// Sin ninguna carátula en pantalla: antes lo escuchaba la vista, y este aviso se perdía.
    @Test("Sigue el modo de bajo consumo por el aviso del sistema, aunque no haya ninguna carátula")
    func lowPower() {
        let center = NotificationCenter()
        let mac = PretendMac(isLowPower: false)
        let settings = MotionSettings(environment: [:], notifications: center, readLowPower: { mac.isLowPower })
        #expect(!settings.isLowPower)
        mac.isLowPower = true
        center.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        #expect(settings.isLowPower)
        mac.isLowPower = false
        center.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        #expect(!settings.isLowPower)
    }

    /// Lo que usan las demás pruebas para no depender del Mac.
    @Test("Fijado por una prueba, no hace caso al Mac, y al soltarlo vuelve a mirarlo")
    func lowPowerOverride() {
        let center = NotificationCenter(), mac = PretendMac(isLowPower: true)
        let settings = MotionSettings(environment: [:], notifications: center, readLowPower: { mac.isLowPower })
        settings.lowPowerOverride = false
        #expect(!settings.isLowPower)
        center.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        #expect(!settings.isLowPower)
        settings.lowPowerOverride = nil
        #expect(settings.isLowPower)
    }

    /// Con todos los sitios ocupados.
    private func full() -> (MotionSettings, [MotionPlayer]) {
        let settings = MotionSettings(environment: [:]), players = (0..<settings.maximumVideos).map { _ in MotionPlayer() }
        #expect(players.allSatisfy { settings.claim($0) } && settings.claim(players[0]))
        return (settings, players)
    }

    @Test("Pasado el tope, si se ven igual, el hueco es para quien más tiempo lleva esperando")
    func queue() throws {
        let (settings, players) = full()
        try #require(players.count > 3)
        let first = MotionPlayer(), second = MotionPlayer(), third = MotionPlayer()
        #expect([first, second, third].allSatisfy { !settings.claim($0) })
        // Volver a pedirlo no lo manda al final.
        #expect(!settings.claim(first))
        settings.leave(players[3])
        #expect([first, second, third].map(\.turn) == [1, 0, 0])
        // El sitio ya es suyo aunque otro lo pida antes de que arranque.
        #expect(!settings.claim(third) && settings.claim(first))
        // Quien deja de verse sale de la cola.
        settings.leave(second)
        settings.leave(players[1])
        #expect([first, second, third].map(\.turn) == [1, 0, 1])
        settings.leave(players[0])
        #expect(settings.places == settings.maximumVideos - 1, "nadie esperaba")
    }

    @Test("Se mueven seis como mucho, y se puede cambiar para medir")
    func maximum() {
        #expect(MotionSettings(environment: [:]).maximumVideos == 6)
#if !PRESTO_PUBLICA
        #expect(MotionSettings(environment: ["PRESTO_MOTION_MAXIMUM": "2"]).maximumVideos == 2)
#endif
    }

    private final class Window {}

    private func player(_ window: Window, x: CGFloat = 0, y: CGFloat, _ visibility: MotionSpot.Visibility = .mostly) -> MotionPlayer {
        MotionPlayer(spot: MotionSpot(window: ObjectIdentifier(window), isOnScreen: visibility != .hidden, isMostlyOnScreen: visibility == .mostly, origin: CGPoint(x: x, y: y)))
    }

    @Test("El tope es de cada ventana")
    func perWindow() {
        let settings = MotionSettings(environment: [:]), windows = [Window(), Window()]
        let taken = windows.map { window in (0..<8).map { player(window, y: CGFloat($0)) }.count { settings.claim($0) } }
        #expect(taken == [6, 6] && settings.places == 12)
    }

    @Test("Los sitios son para las que más se ven, empezando por arriba, lleguen en el orden que lleguen")
    func fromTheTop() async {
        let settings = MotionSettings(environment: [:], gathering: .milliseconds(1)), window = Window()
        let peeking = [player(window, y: 0, .peeking), player(window, x: 200, y: 0, .peeking)]
        let rows = [300, 600, 900].map { y in [0, 200, 400].map { player(window, x: $0, y: y) } }
        let all = (peeking + rows.flatMap(\.self)).reversed().map(\.self)
        #expect(all.allSatisfy { !settings.claim($0) })
        #expect(await eventually { settings.places == 6 })
        #expect(rows.map { $0.map(\.turn) } == [[1, 1, 1], [1, 1, 1], [0, 0, 0]] && peeking.map(\.turn) == [0, 0])
        #expect(rows[0].allSatisfy { settings.claim($0) })
        withExtendedLifetime(all) {}
    }

    @Test("Al desplazar la página siguen las que aún se ven; solo deja el sitio la que se ha quedado asomando")
    func keepsWhatIsStillThere() async {
        let settings = MotionSettings(environment: [:]), window = Window()
        let moving = (0..<6).map { player(window, y: CGFloat(300 + $0)) }
        for one in moving { await one.start(target: .zero, settings: settings) { URL(filePath: "/nada.m3u8") } }
        for one in moving { #expect(settings.claim(one)) }
        // Más arriba, pero todos los sitios son de otras que se ven igual.
        let above = [player(window, y: 0), player(window, y: 1)]
        #expect(above.allSatisfy { !settings.claim($0) })
        settings.spotChanged()
        #expect(above.map(\.turn) == [0, 0])
        // Dos dejan de verse enteras; sin sitio se queda la que menos se ve, y el hueco es de la de más arriba.
        moving[1].spot.isMostlyOnScreen = false
        settings.leave(above[1])
        settings.spotChanged()
        #expect(above[0].turn == 1 && settings.claim(above[0]) && settings.places == 6)
        #expect(!settings.claim(moving[1]) && settings.claim(moving[0]))
        // Y si nadie lo quiere, lo conserva.
        settings.leave(moving[1])
        moving[2].spot.isMostlyOnScreen = false
        settings.spotChanged()
        #expect(settings.claim(moving[2]) && settings.places == 6)
    }

    @Test("Arrancan de una en una, y la primera sin esperar")
    func stagger() {
        let settings = MotionSettings(environment: [:]), now = ContinuousClock.now, step = MotionSettings.stagger
        #expect((0..<4).map { _ in settings.nextTurn(after: now) } == [now, now + step, now + step * 2, now + step * 3])
        // La siguiente, un rato después, tampoco espera.
        #expect(settings.nextTurn(after: now + .seconds(5)) == now + .seconds(5))
    }

    @Test("Mientras la página se desplaza no arranca nada")
    func settles() async {
        let settings = MotionSettings(environment: [:]), motion = MotionPlayer(), clock = ContinuousClock()
        var asked: ContinuousClock.Instant?
        settings.scrolled()
        let task = Task { await motion.start(target: .zero, settings: settings) { asked = clock.now; return nil } }
        var last = clock.now
        // Con el Mac cargado una pausa puede alargarse hasta parecer que se ha parado: también vale.
        for _ in 0..<8 where asked == nil {
            last = clock.now
            settings.scrolled()
            try? await Task.sleep(for: .milliseconds(50))
        }
        await task.value
        #expect(asked.map { last.duration(to: $0) >= MotionSettings.settling } == true)
        // Si entretanto sale de la pantalla, ni se pregunta.
        asked = nil
        settings.scrolled()
        let gone = Task { await motion.start(target: .zero, settings: settings) { asked = clock.now; return nil } }
        try? await Task.sleep(for: .milliseconds(20))
        let left = clock.now
        gone.cancel()
        await gone.value
        // Lo que no puede es preguntar después de irse; si la pausa se ha alargado, pudo hacerlo antes.
        #expect(asked.map { $0 <= left } ?? true)
    }

    @Test("Quien desaparece o se para mientras espera no se queda con el sitio")
    func leavesTheQueue() async {
        let (settings, players) = full()
        var gone: MotionPlayer? = MotionPlayer()
        #expect(!settings.claim(gone!))
        gone = nil
        let hidden = MotionPlayer(), inactive = MotionPlayer(), off = MotionPlayer(), last = MotionPlayer()
        for player in [hidden, inactive, off, last] {
            await player.start(target: .zero, settings: settings) { URL(filePath: "/nada.mp4") }
        }
        await hidden.pause(releaseAfter: .zero)
        await inactive.brake(releaseAfter: .zero)
        off.fadeOut()
        settings.leave(players[0])
        #expect([hidden, inactive, off, last].map(\.turn) == [0, 0, 0, 1])
    }

    @Test("Con falta de memoria nadie ocupa los huecos")
    func memoryEmptiesTheQueue() {
        let (settings, _) = full()
        let waiting = MotionPlayer()
        #expect(!settings.claim(waiting))
        settings.relieveMemory()
        #expect(waiting.turn == 0)
    }

    @Test("Un aviso de memoria la apaga un tiempo")
    func memory() async throws {
        let settings = MotionSettings(environment: [:], memoryPause: .milliseconds(60))
        settings.relieveMemory()
        #expect(settings.isMemoryShort)
        for _ in 0..<200 where settings.isMemoryShort { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!settings.isMemoryShort)
    }
}

@Suite("Velocidad al frenar y al arrancar")
struct MotionRampTests {
    /// Los que usan los vídeos de Apple.
    static let frameRates = [23.976, 24, 25, 29.97, 30]
    let ramp = MotionRamp()

    @Test("Al frenar nunca se ve a saltos, caiga donde caiga", arguments: frameRates)
    func braking(frameRate: Double) {
        for phase in stride(from: 0.0, to: 1, by: 0.05) {
            let position = 2 + phase / frameRate
            let steps = ramp.braking(from: 1, position: position, frameRate: frameRate)
            #expect(zip(steps, steps.dropFirst()).allSatisfy { $0.speed > $1.speed })
            let times = MotionRamp.frameTimes(steps, position: position, frameRate: frameRate)
            #expect(zip(times, times.dropFirst()).allSatisfy { $1 - $0 <= 1 / ramp.minimumFrameRate + 0.001 })
            // Se para con el último fotograma: después no queda un rato en el que ya no se mueve nada.
            let length = steps.reduce(0) { $0 + $1.seconds }
            #expect(abs(length - (times.last ?? 0)) < 0.001)
            #expect((0.3...0.5).contains(length) && times.count >= 6, "\(length) s, \(times.count) fotogramas")
        }
    }

    @Test("Cae despacio al principio y rápido al final")
    func shape() throws {
        let speeds = ramp.braking(from: 1, position: 0, frameRate: 30).map(\.speed)
        try #require(speeds.count >= 2)
        #expect(speeds[speeds.count / 2] > 0.7)
        #expect(speeds[0] - speeds[1] < speeds[speeds.count - 2] - speeds[speeds.count - 1])
    }

    @Test("Arranca ya con fotogramas suficientes y sube siempre", arguments: frameRates)
    func starting(frameRate: Double) throws {
        let speeds = ramp.starting(from: 0, frameRate: frameRate).map(\.speed)
        #expect(try #require(speeds.first) * frameRate >= ramp.minimumFrameRate)
        #expect(zip(speeds, speeds.dropFirst()).allSatisfy { $0 < $1 } && (speeds.last ?? 1) < 1 && speeds.count >= 8)
    }

    @Test("A medias sigue desde la velocidad que lleve")
    func interrupted() {
        #expect(ramp.braking(from: 0.7, position: 0, frameRate: 30).allSatisfy { $0.speed < 0.7 })
        #expect(ramp.starting(from: 0.7, frameRate: 30).allSatisfy { $0.speed > 0.7 })
        #expect(ramp.braking(from: 0, position: 0, frameRate: 30).isEmpty && ramp.starting(from: 1, frameRate: 30).isEmpty)
        // Tan despacio que el siguiente fotograma ya no llega a tiempo: se para sin más.
        #expect(ramp.braking(from: 0.2, position: 0, frameRate: 24).isEmpty)
    }

    @Test("Cuándo aparece cada fotograma")
    func frames() {
        let steps = [MotionRamp.Step(speed: 1, seconds: 0.1), .init(speed: 0.5, seconds: 0.2)]
        for (position, expected) in [(0, [0.1, 0.3]), (0.05, [0.05, 0.2])] {
            let times = MotionRamp.frameTimes(steps, position: position, frameRate: 10)
            #expect(times.count == expected.count && zip(times, expected).allSatisfy { abs($0 - $1) < 0.001 })
        }
    }

#if !PRESTO_PUBLICA
    @Test("El modo de parar, y qué pasa si no se entiende")
    func mode() {
        #expect(MotionBrake([:]) == .rate && MotionBrake(["PRESTO_MOTION_BRAKE": "nada"]) == .rate)
        #expect(MotionBrake(["PRESTO_MOTION_BRAKE": "fade"]) == .fade && MotionBrake(["PRESTO_MOTION_BRAKE": "cut"]) == .cut)
    }
#endif
}

/// Con un vídeo de verdad, diminuto y generado en el momento.
@MainActor
@Suite("Reproductor de carátulas", .serialized)
struct MotionPlayerTests {
    static func movie(seconds: Double = 0.5) async throws -> URL {
        let file = FileManager.default.temporaryDirectory.appending(path: "presto-test-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64,
        ])
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<Int(seconds * 30) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try #require(adaptor.pixelBufferPool), &buffer)
            adaptor.append(try #require(buffer), withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        try #require(writer.status == .completed)
        return file
    }

    /// Para lo que no se debe soltar mientras se mira. Treinta segundos no bastaban: con el Mac muy cargado se acababan
    /// antes de que la prueba llegara a mirar.
    private static let never = Duration.seconds(3600)
    /// Sin una vista que avise del primer fotograma, la app lo suelta a los quince segundos, y tampoco bastaban.
    private static let patience: @MainActor () async -> Void = { try? await Task.sleep(for: never) }

    private func wait(at place: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async throws {
        #expect(await eventually(condition), "no ha llegado a pasar", sourceLocation: place)
    }

    @Test("Sin vídeo no crea nada")
    func withoutVideo() async {
        let player = MotionPlayer(), settings = MotionSettings(environment: [:])
        await player.start(target: CGSize(width: 100, height: 100), settings: settings) { nil }
        #expect(player.player == nil && !player.isShowing && settings.videos.isEmpty)
    }

    @Test("Avanza, vuelve a empezar y al soltarlo no queda nada")
    func playsAndLoops() async throws {
        let file = try await Self.movie()
        defer { try? FileManager.default.removeItem(at: file) }
        let motion = MotionPlayer(patience: Self.patience), settings = MotionSettings(environment: [:])
        let task = Task { await motion.start(target: CGSize(width: 64, height: 64), settings: settings) { file } }
        try await wait { (motion.status?.seconds ?? 0) > 0.1 }
        #expect(motion.player?.isMuted == true)
        #expect(motion.player?.preventsDisplaySleepDuringVideoPlayback == false)
        var last = 0.0, wraps = 0
        try await wait {
            let now = motion.status?.seconds ?? 0
            if now < last - 0.1 { wraps += 1 }
            last = now
            return wraps >= 2
        }
        #expect(wraps >= 2)
        // Parado y soltado, cada uno con su plazo: con uno corto, el Mac ocupado ya lo había soltado al ir a mirarlo.
        let hidden = Task { await motion.pause(releaseAfter: Self.never) }
        try await wait { motion.status?.rate == 0 }
        #expect(motion.status?.isPlaying == false && motion.player != nil)
        hidden.cancel()
        await hidden.value
        #expect(motion.player != nil, "quien vuelve antes lo encuentra")
        await motion.pause(releaseAfter: .zero)
        #expect(motion.player == nil && motion.status == nil && settings.videos.isEmpty)
        task.cancel()
    }

    /// Sin una vista detrás la animación termina al momento; interrumpirla se prueba en `UIPreview`.
    @Test("El fundido de salida lo suelta al terminar")
    func fadesOut() async throws {
        let file = try await Self.movie()
        defer { try? FileManager.default.removeItem(at: file) }
        let motion = MotionPlayer(patience: Self.patience), settings = MotionSettings(environment: [:])
        let task = Task { await motion.start(target: CGSize(width: 64, height: 64), settings: settings) { file } }
        try await wait { motion.player != nil }
        #expect(!motion.isShowing, "sin fotograma no tapa la carátula fija")
        motion.becameReady()
        #expect(motion.isShowing)
        motion.fadeOut()
        try await wait { motion.player == nil }
        #expect(motion.player == nil && !motion.isShowing && settings.videos.isEmpty)
        task.cancel()
    }

    @Test("Puede haber varios a la vez, y un aviso de memoria los suelta todos")
    func several() async throws {
        let file = try await Self.movie()
        defer { try? FileManager.default.removeItem(at: file) }
        let settings = MotionSettings(environment: [:]), players = (0..<3).map { _ in MotionPlayer(patience: Self.patience) }
        let tasks = players.map { player in Task { await player.start(target: CGSize(width: 64, height: 64), settings: settings) { file } } }
        try await wait { players.allSatisfy { $0.status?.isPlaying == true } }
        #expect(settings.videos.count == 3)
        settings.relieveMemory()
        #expect(players.allSatisfy { $0.player == nil } && settings.videos.isEmpty)
        for task in tasks { task.cancel() }
    }

    /// Como cambiar de app y volver con la red caída: el primer plazo se cancela.
    @Test("Sin fotograma se suelta aunque la espera se interrumpa y se reanude")
    func patienceSurvivesAnInterruption() async throws {
        let file = try await Self.movie()
        defer { try? FileManager.default.removeItem(at: file) }
        // La primera espera dura hasta que la interrumpan, y la segunda se acaba ya: con un plazo de verdad, el Mac
        // ocupado lo dejaba pasar antes de interrumpir.
        var waits = 0
        let motion = MotionPlayer(patience: {
            waits += 1
            if waits == 1 { try? await Task.sleep(for: .seconds(3600)) }
        })
        let settings = MotionSettings(environment: [:]), size = CGSize(width: 64, height: 64)
        // Sin vista, nadie avisa de que haya un fotograma.
        let first = Task { await motion.start(target: size, settings: settings) { file } }
        try await wait { motion.player != nil }
        first.cancel()
        await first.value
        #expect(motion.player != nil)
        await motion.start(target: size, settings: settings) { Issue.record("ya lo tenía"); return nil }
        #expect(waits == 2 && motion.player == nil && settings.videos.isEmpty)
    }

    @MainActor private final class Pace {
        weak var motion: MotionPlayer?
        var speeds: [Double] = []
        var holds = true
    }

    @Test("Frena y arranca poco a poco, y se puede dar la vuelta a medias")
    func brakesAndSpeedsUp() async throws {
        let file = try await Self.movie(seconds: 4)
        defer { try? FileManager.default.removeItem(at: file) }
        // Se apunta la velocidad de cada paso, y el frenado se queda esperando a medias: buscarlo ahí a
        // tiempo real dependía de lo ocupado que estuviera el Mac.
        let pace = Pace()
        let motion = MotionPlayer(patience: Self.patience, canChangeSpeed: { _ in true }, pace: { next in
            let speed = pace.motion?.status?.rate ?? 0
            pace.speeds.append(speed)
            await MotionPlayer.pace(until: next)
            while pace.holds, speed < 0.6, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        })
        pace.motion = motion
        let settings = MotionSettings(environment: [:]), size = CGSize(width: 64, height: 64)
        let start = Task { await motion.start(target: size, settings: settings) { file } }
        try await wait { (motion.status?.seconds ?? 0) > 0.1 }
        motion.becameReady()
        start.cancel()

        let brake = Task { await motion.brake(releaseAfter: Self.never) }
        try await wait { (motion.status?.rate ?? 1) < 0.6 }
        let halfway = try #require(motion.status?.rate)
        #expect(halfway > 0, "no se corta de golpe")
        #expect(pace.speeds.count > 3 && pace.speeds.last == halfway && zip(pace.speeds, pace.speeds.dropFirst()).allSatisfy(>), "baja paso a paso")
        // Vuelve antes de pararse del todo.
        brake.cancel()
        (pace.speeds, pace.holds) = ([], false)
        await motion.start(target: size, settings: settings) { nil }
        try await wait { motion.status?.rate == 1 }
        #expect(motion.status?.rate == 1 && motion.isShowing)
        #expect(pace.speeds.count > 3 && pace.speeds.allSatisfy { $0 > halfway } && zip(pace.speeds, pace.speeds.dropFirst()).allSatisfy(<), "sube paso a paso, desde donde iba")

        let last = Task { await motion.brake(releaseAfter: .milliseconds(100)) }
        try await wait { motion.player == nil }
        #expect(motion.player == nil && !motion.isShowing)
        last.cancel()
        motion.reset()
    }

    @Test("Un vídeo que no admite otras velocidades se funde con la carátula fija")
    func fadesWhenItCannotBrake() async throws {
        let file = try await Self.movie()
        defer { try? FileManager.default.removeItem(at: file) }
        let motion = MotionPlayer(patience: Self.patience, canChangeSpeed: { _ in false }), settings = MotionSettings(environment: [:])
        let start = Task { await motion.start(target: CGSize(width: 64, height: 64), settings: settings) { file } }
        try await wait { motion.status?.isPlaying == true }
        motion.becameReady()
        let brake = Task { await motion.brake(releaseAfter: Self.never) }
        try await wait { motion.status?.rate == 0 }
        #expect(!motion.isShowing && motion.player != nil)
        brake.cancel()
        await brake.value
        await motion.brake(releaseAfter: .zero)
        #expect(motion.player == nil)
        start.cancel()
    }

    /// Un vídeo en marcha y a la vista.
    private func moving(_ file: URL, _ settings: MotionSettings) async throws -> MotionPlayer {
        let motion = MotionPlayer(patience: Self.patience, canChangeSpeed: { _ in true })
        let start = Task { await motion.start(target: Self.size, settings: settings) { file } }
        try await wait { (motion.status?.seconds ?? 0) > 0.1 }
        motion.becameReady()
        start.cancel()
        return motion
    }

    @Test("Con fundido: se para cuando ya no se ve, sin soltarse, y al volver sigue donde estaba")
    func fadeMode() async throws {
        let file = try await Self.movie(seconds: 4)
        defer { try? FileManager.default.removeItem(at: file) }
        let settings = Self.settings(.fade), motion = try await moving(file, settings)
        let brake = Task { await motion.brake(releaseAfter: Self.never) }
        try await wait { motion.status?.rate == 0 }
        let point = try #require(motion.status?.seconds)
        #expect(!motion.isShowing && settings.videos.count == 1)
        brake.cancel()
        await brake.value
        let back = Task { await motion.start(target: Self.size, settings: settings) { nil } }
        await back.value
        #expect(motion.isShowing && motion.status?.rate == 1)
        #expect(abs((motion.status?.seconds ?? 0) - point) < 0.2)
        // Y si no se vuelve, se suelta.
        await motion.brake(releaseAfter: .zero)
        try await wait { motion.player == nil }
        #expect(motion.player == nil && settings.places == 0)
    }

    @Test("Apagarla cuando ya está parada con un fundido la suelta")
    func offAfterFading() async throws {
        let file = try await Self.movie(seconds: 4)
        defer { try? FileManager.default.removeItem(at: file) }
        let settings = Self.settings(.fade), motion = try await moving(file, settings)
        let brake = Task { await motion.brake(releaseAfter: Self.never) }
        try await wait { motion.status?.rate == 0 }
        brake.cancel()
        motion.fadeOut()
        #expect(motion.player == nil && settings.places == 0)
    }

    @Test("En seco: se para al momento con su fotograma a la vista, y al volver sigue a velocidad normal")
    func cutMode() async throws {
        let file = try await Self.movie(seconds: 4)
        defer { try? FileManager.default.removeItem(at: file) }
        let settings = Self.settings(.cut), motion = try await moving(file, settings)
        let brake = Task { await motion.brake(releaseAfter: Self.never) }
        await Task.yield()
        #expect(motion.status?.rate == 0 && motion.isShowing)
        brake.cancel()
        await motion.start(target: Self.size, settings: settings) { nil }
        #expect(motion.status?.rate == 1)
        await motion.brake(releaseAfter: .zero)
        try await wait { motion.player == nil }
        #expect(motion.player == nil && settings.places == 0)
    }

    @Test("Si se suelta mientras se busca el vídeo, no aparece después")
    func releasedWhileLoading() async throws {
        let file = try await Self.movie()
        defer { try? FileManager.default.removeItem(at: file) }
        let motion = MotionPlayer()
        await motion.start(target: CGSize(width: 64, height: 64), settings: MotionSettings(environment: [:])) {
            motion.release()
            return file
        }
        #expect(motion.player == nil)
    }

    // MARK: Idas y venidas

    private static let size = CGSize(width: 64, height: 64)

    private static func settings(_ brake: MotionBrake) -> MotionSettings {
        let settings = MotionSettings(environment: [:])
        settings.brake = brake
        return settings
    }

    /// Uno que ya se ha visto y ha frenado del todo, como tras un rato con otra app delante.
    private func stopped(_ file: URL, _ settings: MotionSettings) async throws -> MotionPlayer {
        let motion = try await moving(file, settings)
        let brake = Task { await motion.brake(releaseAfter: Self.never) }
        try await wait { motion.status?.rate == 0 }
        brake.cancel()
        await brake.value
        return motion
    }

    /// Las dos órdenes llegan seguidas, sin que dé tiempo a empezar a acelerar entre medias.
    @Test("Volver e irse al momento no lo deja en marcha", arguments: MotionBrake.allCases, [false, true])
    func leavesBeforeSpeedingUp(mode: MotionBrake, isHidden: Bool) async throws {
        let file = try await Self.movie(seconds: 4)
        defer { try? FileManager.default.removeItem(at: file) }
        let settings = Self.settings(mode), motion = try await stopped(file, settings)
        let back = Task { await motion.start(target: Self.size, settings: settings) { nil } }
        let away = Task { isHidden ? await motion.pause(releaseAfter: Self.never) : await motion.brake(releaseAfter: Self.never) }
        await back.value
        try await Task.sleep(for: .seconds(MotionPlayer.ramp.duration * 1.5))
        #expect(motion.status?.rate == 0)
        away.cancel()
        motion.reset()
    }

    @Test("Irse mientras se vuelve a cargar no pierde por dónde iba")
    func keepsThePointWhileReloading() async throws {
        let file = try await Self.movie(seconds: 4)
        defer { try? FileManager.default.removeItem(at: file) }
        let settings = MotionSettings(environment: [:]), motion = try await stopped(file, settings)
        let point = try #require(motion.status?.seconds)
        await motion.brake(releaseAfter: .zero)
        try await wait { motion.player == nil }
        // Vuelve, pero se va otra vez antes del primer fotograma.
        let back = Task { await motion.start(target: Self.size, settings: settings) { file } }
        try await wait { motion.player != nil }
        back.cancel()
        await motion.brake(releaseAfter: .zero)
        try await wait { motion.player == nil }

        let again = Task { await motion.start(target: Self.size, settings: settings) { file } }
        try await wait { abs((motion.status?.seconds ?? 0) - point) < 0.15 }
        #expect(abs((motion.status?.seconds ?? 0) - point) < 0.15 && motion.status?.rate == 0, "quieto donde estaba hasta que se vea")
        again.cancel()
        motion.reset()
    }

    /// El primero ya tenía sitio y estaba leyendo el fichero.
    @Test("El sitio se devuelve aunque otro arranque interrumpa al primero y no encuentre vídeo")
    func returnsItsPlace() async throws {
        let file = try await Self.movie()
        defer { try? FileManager.default.removeItem(at: file) }
        let settings = MotionSettings(environment: [:]), motion = MotionPlayer()
        let first = Task { await motion.start(target: Self.size, settings: settings) { file } }
        for _ in 0..<1000 where settings.places == 0 { await Task.yield() }
        try #require(settings.places == 1 && motion.player == nil)
        await motion.start(target: Self.size, settings: settings) { nil }
        await first.value
        #expect(motion.player == nil && settings.places == 0)
    }
}

/// Sirve un texto en este mismo Mac: AVFoundation no lee listas HLS de un fichero.
private final class LocalServer: Sendable {
    let url: URL
    private let listener: NWListener

    init(_ text: String) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { _, _, _, _ in
                let head = "HTTP/1.1 200 OK\r\nContent-Type: application/vnd.apple.mpegurl\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data((head + text).utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        let port: UInt16 = await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed: continuation.resume(returning: 0)
                default: return
                }
                listener.stateUpdateHandler = nil
            }
            listener.start(queue: .global())
        }
        self.listener = listener
        url = try #require(URL(string: "http://127.0.0.1:\(port)/lista.m3u8"))
    }

    func stop() { listener.cancel() }
}

/// Un vídeo troceado como los de Apple y un servidor que cuenta lo que se le pide.
private final class SegmentedVideo: NSObject, AVAssetWriterDelegate, @unchecked Sendable {
    private let files = Mutex<[String: Data]>([:])
    private let requests = Mutex<[String]>([])
    private let durations = Mutex<[Double]>([])
    private var listener: NWListener?
    private(set) var url = URL(filePath: "/")

    /// Trozos pedidos, en orden. Las listas y la cabecera no cuentan.
    var segments: [String] { requests.withLock { $0.filter { $0.hasSuffix(".m4s") } } }
    var count: Int { durations.withLock(\.count) }

    init(seconds: Int) async throws {
        super.init()
        let writer = AVAssetWriter(contentType: .mpeg4Movie)
        writer.outputFileTypeProfile = .mpeg4AppleHLS
        writer.preferredOutputSegmentInterval = CMTime(value: 3, timescale: 1)
        writer.initialSegmentStartTime = .zero
        writer.delegate = self
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalDurationKey: 1],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64,
        ])
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<(seconds * 10) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try #require(adaptor.pixelBufferPool), &buffer)
            adaptor.append(try #require(buffer), withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
        try #require(writer.status == .completed)
        let lengths = durations.withLock { $0 }
        let media = "#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXT-X-VERSION:7\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-INDEPENDENT-SEGMENTS\n#EXT-X-MAP:URI=\"inicio.mp4\"\n"
            + lengths.enumerated().map { "#EXTINF:\($1),\n\($0).m4s\n" }.joined() + "#EXT-X-ENDLIST\n"
        let main = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-STREAM-INF:BANDWIDTH=500000,CODECS=\"avc1.64000a\",RESOLUTION=64x64,FRAME-RATE=10.000,VIDEO-RANGE=SDR\nvideo.m3u8\n"
        files.withLock {
            $0["video.m3u8"] = Data(media.utf8)
            $0["lista.m3u8"] = Data(main.utf8)
        }
        try await serve()
    }

    func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData data: Data, segmentType: AVAssetSegmentType, segmentReport: AVAssetSegmentReport?) {
        let name = segmentType == .initialization ? "inicio.mp4" : "\(count).m4s"
        files.withLock { $0[name] = data }
        if segmentType == .separable { durations.withLock { $0.append(segmentReport?.trackReports.first?.duration.seconds ?? 3) } }
    }

    private func serve() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let path = data.flatMap { String(data: $0, encoding: .utf8) }?.split(separator: " ").dropFirst().first ?? ""
                let name = String(path.dropFirst())
                self?.requests.withLock { $0.append(name) }
                let body = self?.files.withLock { $0[name] } ?? Data()
                let type = name.hasSuffix(".m3u8") ? "application/vnd.apple.mpegurl" : "video/mp4"
                let head = "HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        let port: UInt16 = await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed: continuation.resume(returning: 0)
                default: return
                }
                listener.stateUpdateHandler = nil
            }
            listener.start(queue: .global())
        }
        self.listener = listener
        url = try #require(URL(string: "http://127.0.0.1:\(port)/lista.m3u8"))
    }

    func stop() { listener?.cancel() }
}

@MainActor
@Suite("Descarga de una carátula animada", .serialized)
struct MotionDownloadTests {
    /// Más largo de lo que `AVPlayer` conserva por su cuenta.
    @Test("Cada trozo se pide una sola vez, dé las vueltas que dé")
    func loopsWithoutTheNetwork() async throws {
        let video = try await SegmentedVideo(seconds: 54)
        defer { video.stop() }
        // No se monta ninguna vista: sin fotograma en pantalla lo soltaría a los quince segundos.
        let settings = MotionSettings(environment: [:]), motion = MotionPlayer(patience: { try? await Task.sleep(for: .seconds(3600)) })
        let task = Task { await motion.start(target: CGSize(width: 64, height: 64), settings: settings) { video.url } }
        defer { task.cancel(); motion.release() }
        for _ in 0..<500 where motion.player?.currentItem?.status != .readyToPlay { try await Task.sleep(for: .milliseconds(10)) }
        let player = try #require(motion.player)
        // Un HLS sin sonido no arranca si no hay una capa que lo pida; no hace falta que se vea.
        let layer = AVPlayerLayer(player: player)
        layer.frame = CGRect(x: 0, y: 0, width: 64, height: 64)
        defer { layer.player = nil }
        // Al principio, poco: quien solo pasa por aquí no lo baja entero.
        try await Task.sleep(for: .milliseconds(500))
        #expect(video.segments.count < video.count / 2)
        // Al doble, hasta el final y otra vez hasta más allá de lo que se baja al principio. A más
        // velocidad AVFoundation se salta trozos, y ya no se parece a lo que hace la app.
        player.rate = 2
        var laps = 0, last = 0.0
        for _ in 0..<1200 where laps == 0 || last < 14 {
            try await Task.sleep(for: .milliseconds(50))
            let now = player.currentTime().seconds
            if now < last - 10 { laps += 1 }
            last = now
        }
        #expect(laps == 1)
        #expect(video.segments.sorted() == (0..<video.count).map { "\($0).m4s" }.sorted())
    }
}

/// Una lista HLS inventada, como las de Apple: la lee AVFoundation, sin salir del Mac.
@Suite("Lista de resoluciones")
struct MotionPlaylistTests {
    private static let list = """
    #EXTM3U
    #EXT-X-VERSION:7
    #EXT-X-INDEPENDENT-SEGMENTS
    #EXT-X-STREAM-INF:BANDWIDTH=500000,AVERAGE-BANDWIDTH=300000,CODECS="avc1.64001e",RESOLUTION=360x360,FRAME-RATE=30.000,VIDEO-RANGE=SDR
    a.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=900000,AVERAGE-BANDWIDTH=666000,CODECS="avc1.64001f",RESOLUTION=486x486,FRAME-RATE=30.000,VIDEO-RANGE=SDR
    b.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=400000,AVERAGE-BANDWIDTH=248000,CODECS="hvc1.2.4.L90.B0",RESOLUTION=486x486,FRAME-RATE=25.000,VIDEO-RANGE=SDR
    c.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=9000000,AVERAGE-BANDWIDTH=4088000,CODECS="hvc1.2.4.L150.B0",RESOLUTION=2160x2160,FRAME-RATE=30.000,VIDEO-RANGE=SDR
    d.m3u8
    """

    @Test("Se leen tamaño, códec y descarga de cada una, y se elige la que toca")
    @MainActor func reads() async throws {
        let server = try await LocalServer(Self.list)
        defer { server.stop() }
        let variants = await MotionVariant.all(in: AVURLAsset(url: server.url))
        #expect(variants.map(\.width).sorted() == [360, 486, 486, 2160])
        #expect(variants.filter(\.isHEVC).count == 2 && !variants.contains(where: \.isHDR))
        let best = try #require(MotionVariant.best(for: CGSize(width: 540, height: 540), among: variants))
        #expect(best.url.lastPathComponent == "c.m3u8" && best.bitRate == 248_000)
        let (item, frameRate) = try #require(await MotionPlayer.item(for: server.url, target: CGSize(width: 540, height: 540)))
        #expect(frameRate == 25)
        #expect((item.asset as? AVURLAsset)?.url.lastPathComponent == "c.m3u8")
    }

    @Test("Si solo las hay enormes, no se pone ninguna")
    @MainActor func tooBig() async throws {
        let lines = Self.list.split(separator: "\n", omittingEmptySubsequences: false)
        let server = try await LocalServer((lines.prefix(3) + lines.suffix(2)).joined(separator: "\n"))
        defer { server.stop() }
        #expect(await MotionVariant.all(in: AVURLAsset(url: server.url)).count == 1)
        #expect(await MotionPlayer.item(for: server.url, target: CGSize(width: 540, height: 540)) == nil)
    }
}
