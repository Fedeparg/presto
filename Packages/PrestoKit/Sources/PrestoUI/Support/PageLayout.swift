import SwiftUI

/// Medidas de una página según el ancho disponible. Como en Music.app, las tarjetas
/// llenan el ancho y la siguiente asoma por la derecha.
///
/// El lado va de 4 en 4 puntos y lo que sobra se reparte en la separación: así las
/// carátulas se piden siempre en unos pocos tamaños y la caché acierta.
struct PageLayout: Hashable, Sendable {
    static let margin: CGFloat = 34
    static let detailMargin: CGFloat = 40
    /// Hueco a la derecha de la última tarjeta entera, donde asoma la siguiente.
    static let peek: CGFloat = 54
    /// Espacio al final de cada página para que la barra del reproductor no tape la última fila.
    static let playerClearance: CGFloat = 96

    private static let targetSide: CGFloat = 190
    private static let minimumSpacing: CGFloat = 18
    private static let step: CGFloat = 4

    /// Ancho de la página.
    let width: CGFloat
    let columns: Int
    let cardSide: CGFloat
    let cardSpacing: CGFloat
    let gridSpacing: CGFloat
    let largeCardWidth: CGFloat
    let largeCardSpacing: CGFloat
    let isWide: Bool

    var largeCardHeight: CGFloat { (largeCardWidth * 4 / 3).rounded() }

    init(width: CGFloat) {
        self.width = width
        let available = max(300, width - Self.margin - Self.peek)
        let count = max(2, Int(((available + 20) / (Self.targetSide + 20)).rounded()))
        (cardSide, cardSpacing) = Self.fit(count: count, in: available)
        columns = count
        let gridWidth = max(300, width - 2 * Self.margin)
        gridSpacing = ((gridWidth - CGFloat(count) * cardSide) / CGFloat(count - 1)).rounded(.down)
        (largeCardWidth, largeCardSpacing) = Self.fit(count: max(2, count - 1), in: available)
        isWide = width >= 700
    }

    private static func fit(count: Int, in available: CGFloat) -> (side: CGFloat, spacing: CGFloat) {
        let gaps = CGFloat(count - 1)
        let side = ((available - minimumSpacing * gaps) / CGFloat(count) / step).rounded(.down) * step
        return (side, ((available - CGFloat(count) * side) / gaps).rounded(.down))
    }
}

extension EnvironmentValues {
    @Entry var pageLayout = PageLayout(width: 1000)
}
