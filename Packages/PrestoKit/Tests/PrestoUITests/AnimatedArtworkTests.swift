import AVFoundation
import Foundation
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
        #expect(plan { $0.reducesMotion = true } == .off)
        #expect(plan { $0.autoplaysAnimatedImages = false } == .off)
        #expect(plan { $0.dimsFlashingLights = true } == .off)
        #expect(plan { $0.isLowPower = true } == .off)
        #expect(plan { $0.isMemoryShort = true } == .off)
        #expect(plan { $0.isWanted = false } == .off)
    }

    @Test("Si no se ve, se para al momento y se suelta enseguida")
    func hidden() {
        #expect(plan { $0.isOnScreen = false } == .pause(releaseAfter: MotionConditions.hiddenGrace))
        #expect(plan { $0.isWindowVisible = false } == .pause(releaseAfter: MotionConditions.hiddenGrace))
        // Con otra app delante y además tapada, manda lo más estricto.
        #expect(plan { $0.isWindowVisible = false; $0.isAppActive = false } == .pause(releaseAfter: MotionConditions.hiddenGrace))
    }

    @Test("Con otra app delante sigue un rato")
    func inactive() {
        #expect(plan { $0.isAppActive = false } == .linger(MotionConditions.inactiveGrace))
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

@Suite("Tarjetas que se mueven")
struct MotionCardTests {
    @Test("Solo las mezclas personales")
    func mixes() {
        #expect(MotionSource(mix: .playlist(id: "pl.pm-1", library: false)) == MotionSource(kind: .playlist, id: "pl.pm-1"))
        #expect(MotionSource(mix: .playlist(id: "pl.123", library: false)) == nil)
        #expect(MotionSource(mix: .playlist(id: "p.1", library: true)) == nil)
        #expect(MotionSource(mix: .album(id: "1", library: false)) == nil)
        #expect(MotionSource(mix: nil) == nil)
    }
}

@MainActor
@Suite("Ajustes comunes de las carátulas animadas")
struct MotionSettingsTests {
    @Test("El interruptor")
    func environmentSwitch() {
        #expect(MotionSettings(environment: [:]).isEnabled)
        #expect(MotionSettings(environment: ["PRESTO_ANIMATED_ARTWORK": "1"]).isEnabled)
        #expect(!MotionSettings(environment: ["PRESTO_ANIMATED_ARTWORK": "0"]).isEnabled)
    }

    @Test("Sigue el modo de bajo consumo")
    func lowPower() {
        let settings = MotionSettings(environment: [:], isLowPower: false)
        settings.powerStateChanged(isLowPower: true)
        #expect(settings.isLowPower)
        settings.powerStateChanged(isLowPower: false)
        #expect(!settings.isLowPower)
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

/// Con un vídeo de verdad, diminuto y generado en el momento.
@MainActor
@Suite("Reproductor de carátulas", .serialized)
struct MotionPlayerTests {
    private static func movie(seconds: Double = 0.5) async throws -> URL {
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

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test("Sin vídeo no crea nada")
    func withoutVideo() async {
        let player = MotionPlayer(), settings = MotionSettings(environment: [:])
        await player.start(target: CGSize(width: 100, height: 100), settings: settings) { nil }
        #expect(player.player == nil && !player.isShowing && settings.activeVideo == nil)
    }

    @Test("Avanza, vuelve a empezar y al soltarlo no queda nada")
    func playsAndLoops() async throws {
        let file = try await Self.movie()
        defer { try? FileManager.default.removeItem(at: file) }
        let motion = MotionPlayer(), settings = MotionSettings(environment: [:])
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
        motion.pause()
        #expect(motion.status?.isPlaying == false)
        motion.release()
        #expect(motion.player == nil && motion.status == nil && settings.activeVideo == nil)
        task.cancel()
    }

    /// Sin una vista detrás la animación termina al momento; interrumpirla se prueba en `UIPreview`.
    @Test("El fundido de salida lo suelta al terminar")
    func fadesOut() async throws {
        let file = try await Self.movie()
        defer { try? FileManager.default.removeItem(at: file) }
        let motion = MotionPlayer(), settings = MotionSettings(environment: [:])
        let task = Task { await motion.start(target: CGSize(width: 64, height: 64), settings: settings) { file } }
        try await wait { motion.player != nil }
        #expect(!motion.isShowing, "sin fotograma no tapa la carátula fija")
        motion.becameReady()
        #expect(motion.isShowing)
        motion.fadeOut()
        try await wait { motion.player == nil }
        #expect(motion.player == nil && !motion.isShowing && settings.activeVideo == nil)
        task.cancel()
    }

    @Test("Solo hay uno a la vez")
    func onlyOne() async throws {
        let file = try await Self.movie()
        defer { try? FileManager.default.removeItem(at: file) }
        let settings = MotionSettings(environment: [:]), first = MotionPlayer(), second = MotionPlayer()
        let size = CGSize(width: 64, height: 64)
        let one = Task { await first.start(target: size, settings: settings) { file } }
        try await wait { first.player != nil }
        let two = Task { await second.start(target: size, settings: settings) { file } }
        try await wait { second.player != nil }
        #expect(first.player == nil && second.player != nil)
        settings.relieveMemory()
        #expect(second.player == nil)
        one.cancel()
        two.cancel()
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
}
