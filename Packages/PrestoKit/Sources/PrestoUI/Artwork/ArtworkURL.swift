import CoreGraphics
import Foundation

/// Calcula qué imagen pedir para pintar una carátula en un hueco concreto.
enum ArtworkURL {
    struct PixelSize: Hashable, Sendable {
        var width: Int
        var height: Int
    }

    /// Píxeles que hay que pedir para llenar un hueco de `target` píxeles sin ampliar.
    ///
    /// Apple encaja la imagen dentro del tamaño pedido conservando su proporción, así que
    /// si el hueco tiene otra proporción se pide más grande por el lado que sobra. Nunca
    /// se pide más de lo que mide el original.
    static func pixelSize(covering target: PixelSize, original: PixelSize?) -> PixelSize {
        let source = original.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
        guard let source else {
            // Sin medidas se supone cuadrada, como casi todas las carátulas.
            let side = max(target.width, target.height, 1)
            return PixelSize(width: side, height: side)
        }
        let scale = min(1, max(Double(target.width) / Double(source.width), Double(target.height) / Double(source.height)))
        return PixelSize(
            width: max(1, Int((Double(source.width) * scale).rounded())),
            height: max(1, Int((Double(source.height) * scale).rounded()))
        )
    }

    /// Rellena la plantilla de Apple. Devuelve `nil` si no sale una URL web válida.
    static func url(template: String, size: PixelSize, format: String = "jpg") -> URL? {
        let filled = template
            .replacingOccurrences(of: "{w}", with: String(size.width))
            .replacingOccurrences(of: "{h}", with: String(size.height))
            .replacingOccurrences(of: "{f}", with: format)
            .replacingOccurrences(of: "{c}", with: "bb")
        guard let url = URL(string: filled), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", url.host() != nil else { return nil }
        return url
    }

    /// Las carátulas subidas por el usuario traen una URL fija: hay que reducirlas al decodificar.
    static func isResizable(_ template: String) -> Bool {
        template.contains("{w}") || template.contains("{h}")
    }
}
