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

    /// Píxeles que hay que pedir para `target` según cómo trate la plantilla el tamaño pedido.
    ///
    /// Si el servidor recorta, se pide el hueco tal cual. Pedir de más por conservar la proporción
    /// anunciada sale caro: las tarjetas de «Recomendaciones» dicen medir 4320×1080, y para un
    /// hueco de 488 px se pedía 1952×488 y llegaba 1952×1952 (5,6 MB cada una en vez de 0,35).
    static func pixelSize(for target: PixelSize, original: PixelSize?, template: String) -> PixelSize {
        guard serverCrops(template) else { return pixelSize(covering: target, original: original) }
        let targetSide = max(target.width, target.height, 1)
        let originalSide = original.map { max($0.width, $0.height) } ?? 0
        let scale = originalSide > 0 ? min(1, Double(originalSide) / Double(targetSide)) : 1
        return PixelSize(
            width: max(1, Int((Double(target.width) * scale).rounded())),
            height: max(1, Int((Double(target.height) * scale).rounded()))
        )
    }

    /// Si la imagen llega ya recortada para llenar el tamaño pedido, en vez de encajada dentro.
    ///
    /// Lo decide el código que sigue a `{w}x{h}`. Comprobado pidiendo tamaños no cuadrados: `bb`
    /// encaja; `sr` y casi todos los montajes `SC.…` devuelven justo lo pedido, y `cc`, `AM.…` y
    /// algún montaje (`SC.FPESS05`), un cuadrado del lado mayor. Un código desconocido se trata
    /// como `bb`, que nunca deja la imagen corta.
    static func serverCrops(_ template: String) -> Bool {
        guard let size = template.range(of: "{w}x{h}") else { return false }
        let code = template[size.upperBound...].prefix { $0.isLetter }
        return ["cc", "sr", "SC", "AM"].contains(code)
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
