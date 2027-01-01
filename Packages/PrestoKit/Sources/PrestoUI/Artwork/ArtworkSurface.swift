import AppKit
import Nuke
import VideoToolbox

/// Deja cada carátula ya reducida en una memoria que CoreAnimation enseña tal cual.
///
/// Con una imagen corriente hay dos copias mientras viva: la que da ImageIO y la que hace CoreAnimation la primera vez
/// que se pinta. Medido: 60 imágenes, que son 34 MB, ocupaban 77; así, 35. Las cifras, en `docs/fases/fase-10-memoria.md`.
struct ArtworkSurfaceDecoder: ImageDecoding {
    let base: any ImageDecoding

    /// La que se pide sin reducir puede ser enorme, y no es para pintarla.
    static func decoder(for context: ImageDecodingContext) -> (any ImageDecoding)? {
        let base = ImageDecoderRegistry.shared.decoder(for: context)
        return context.request.userInfo[.thumbnailKey] == nil ? base : base.map(ArtworkSurfaceDecoder.init)
    }

    var isAsynchronous: Bool { base.isAsynchronous }

    func decode(_ data: Data) throws -> ImageContainer {
        var container = try base.decode(data)
        if let image = Self.surface(of: container.image) { container.image = image }
        return container
    }

    func decodePartiallyDownloadedData(_ data: Data) -> ImageContainer? { base.decodePartiallyDownloadedData(data) }

    /// `nil`: se queda la que había.
    static func surface(of image: NSImage) -> NSImage? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let space = source.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        var made: CVPixelBuffer?
        let options = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        guard CVPixelBufferCreate(nil, source.width, source.height, kCVPixelFormatType_32BGRA, options, &made) == kCVReturnSuccess, let buffer = made else { return nil }
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, space, .shouldPropagate)
        guard draw(source, in: buffer, space) else { return nil }
        var copy: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &copy) == noErr, let copy else { return nil }
        return NSImage(cgImage: copy, size: image.size)
    }

    private static func draw(_ image: CGImage, in buffer: CVPixelBuffer, _ space: CGColorSpace) -> Bool {
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let data = CVPixelBufferGetBaseAddress(buffer), let context = CGContext(
            data: data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return false }
        // Sin mezclar: la memoria nueva no viene siempre en blanco.
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return true
    }
}
