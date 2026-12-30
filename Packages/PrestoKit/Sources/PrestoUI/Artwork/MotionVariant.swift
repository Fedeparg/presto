import AVFoundation

/// Una de las resoluciones que ofrece la lista de un vídeo.
struct MotionVariant: Hashable, Sendable {
    var url: URL
    /// En píxeles.
    var width: Int
    var height: Int
    /// Media, en bits por segundo.
    var bitRate: Double
    var isHEVC: Bool
    var isHDR = false
    /// Fotogramas por segundo, si la lista lo dice.
    var frameRate: Double?

    var pixels: Int { width * height }

    /// Tope de píxeles por fotograma. La memoria de un vídeo es proporcional a ellos, y casi toda
    /// se la lleva el decodificador del sistema. En un programa de prueba, 486×486 costaba 18 MB
    /// entre los dos; 768×768 y 1024×576, unos 30; 1280×720, 39, y 1920×1080, 72.
    static let maximumPixels = 1024 * 576
    /// Se admite ampliar el vídeo hasta un 18 %: en movimiento no se nota, y a 270 puntos ahorra
    /// pasar de 486 a 768 píxeles, que son 12 MB.
    static let minimumCoverage = 0.85

    /// La más pequeña que se ve bien llenando `target` píxeles; si todas las que caben en el tope
    /// se quedan cortas, la mayor de ellas. `nil` si no hay ninguna que quepa.
    ///
    /// A igual resolución, HEVC (lo decodifica el hardware de todos los Mac con macOS 26 y pesa
    /// menos) y, de esas, la que menos descarga.
    static func best(for target: CGSize, among variants: [MotionVariant], maximumPixels: Int = maximumPixels) -> MotionVariant? {
        let usable = variants.filter { $0.pixels > 0 && $0.pixels <= maximumPixels && !$0.isHDR }
        let covering = usable.filter { $0.coverage(of: target) >= minimumCoverage }
        guard let pixels = covering.map(\.pixels).min() ?? usable.map(\.pixels).max() else { return nil }
        return usable.filter { $0.pixels == pixels }.min { ($0.isHEVC ? 0 : 1, $0.bitRate) < ($1.isHEVC ? 0 : 1, $1.bitRate) }
    }

    /// Píxeles del vídeo por cada uno del hueco, al llenarlo recortando lo que sobre.
    private func coverage(of target: CGSize) -> Double {
        guard target.width > 0, target.height > 0 else { return .infinity }
        return min(Double(width) / target.width, Double(height) / target.height)
    }
}

extension MotionVariant {
    /// Las resoluciones de una lista HLS. Vacío si no se puede leer o es un fichero suelto.
    static func all(in asset: AVURLAsset) async -> [MotionVariant] {
        ((try? await asset.load(.variants)) ?? []).compactMap(MotionVariant.init)
    }

    init?(_ variant: AVAssetVariant) {
        guard let video = variant.videoAttributes else { return nil }
        self.init(
            url: variant.url, width: Int(video.presentationSize.width), height: Int(video.presentationSize.height),
            bitRate: variant.averageBitRate ?? variant.peakBitRate ?? 0,
            isHEVC: video.codecTypes.contains(kCMVideoCodecType_HEVC), isHDR: video.videoRange != .sdr, frameRate: video.nominalFrameRate
        )
    }
}
