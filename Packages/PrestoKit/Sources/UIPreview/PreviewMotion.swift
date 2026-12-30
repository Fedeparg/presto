import AVFoundation
import CoreGraphics
import PrestoUI

/// Carátulas animadas de mentira: un vídeo corto generado en el propio Mac, sin red. Lo tienen
/// `album:motion`, `playlist:motion`, `artist:motion` y las mezclas de Inicio.
enum PreviewMotion {
    static let id = "motion"
    /// Las mezclas personales que hay en Inicio.
    static let mixPrefix = "pl.pm-motion-"
    /// La que está en una fila normal. Su vídeo mide distinto para poder reconocerlo.
    static let smallMix = mixPrefix + "fila"
    static let smallSide = 360.0
    /// Tarjetas de álbum con vídeo: las de `album:motion-fila`, o todas con `PRESTO_PREVIEW_MOTION=all`.
    static let cardPrefix = "motion-tarjeta-"
    static let shelfAlbum = "motion-fila"
    static let coversEverything = ProcessInfo.processInfo.environment["PRESTO_PREVIEW_MOTION"] == "all"
    static let tallSize = CGSize(width: 486, height: 648)
    static let seconds = 3.0

    static func video(for source: MotionSource) async -> URL? {
        guard source.id == id || source.id.hasPrefix(mixPrefix) || source.id.hasPrefix(cardPrefix) else { return nil }
        let size = switch source {
        case _ where source.kind == .artist: CGSize(width: 1024, height: 576)
        case _ where source.isTall: tallSize
        case _ where source.id == smallMix || source.id.hasPrefix(cardPrefix): CGSize(width: smallSide, height: smallSide)
        default: CGSize(width: 486, height: 486)
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "presto-motion-\(Int(size.width))x\(Int(size.height)).mp4")
        if !FileManager.default.fileExists(atPath: file.path) {
            do { try await write(size: size, to: file) } catch {
                try? FileManager.default.removeItem(at: file)
                return nil
            }
        }
        return file
    }

    /// Una franja clara que cruza la imagen de lado a lado sobre un fondo que cambia de color.
    @concurrent
    private static func write(size: CGSize, to file: URL) async throws {
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let rate = 30, count = Int(seconds * Double(rate))
        for frame in 0..<count {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
            let progress = Double(frame) / Double(count)
            if let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) {
                context.setFillColor(CGColor(red: 0.1 + 0.5 * progress, green: 0.15, blue: 0.6 - 0.4 * progress, alpha: 1))
                context.fill(CGRect(origin: .zero, size: size))
                context.setFillColor(CGColor(red: 1, green: 0.85, blue: 0.3, alpha: 1))
                context.fill(CGRect(x: progress * size.width, y: 0, width: size.width / 10, height: size.height))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(rate)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
