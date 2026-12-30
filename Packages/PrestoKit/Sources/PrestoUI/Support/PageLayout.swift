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
    /// Con el texto ampliado la barra es más alta.
    static func playerClearance(textScale: CGFloat) -> CGFloat { playerClearance + PlayerBarView.height(textScale: textScale) - PlayerBarView.height }

    private static let targetSide: CGFloat = 190
    private static let minimumSpacing: CGFloat = 18
    private static let step: CGFloat = 4
    /// Dos tarjetas pequeñas. Con más, en la ventana mínima y el panel abierto se salían de la página.
    private static let minimumWidth: CGFloat = 194

    /// Ancho de la página.
    let width: CGFloat
    let columns: Int
    let cardSide: CGFloat
    let cardSpacing: CGFloat
    let gridSpacing: CGFloat
    let largeCardWidth: CGFloat
    let largeCardSpacing: CGFloat
    /// Caben las columnas de artista y álbum, y la carátula grande.
    let isWide: Bool

    var largeCardHeight: CGFloat { (largeCardWidth * 4 / 3).rounded() }

    /// Con el texto ampliado hay menos tarjetas y más anchas, y las columnas de texto se juntan antes.
    init(width: CGFloat, textScale: CGFloat = 1) {
        self.width = width
        let available = max(Self.minimumWidth, width - Self.margin - Self.peek)
        func cards(_ side: CGFloat) -> Int { max(2, Int(((available + 20) / (side + 20)).rounded())) }
        // Las grandes llevan el texto encima y ya les sobra sitio.
        let regularCount = cards(Self.targetSide)
        let count = cards(Self.targetSide * (1 + (textScale - 1) / 4))
        (cardSide, cardSpacing) = Self.fit(count: count, in: available)
        columns = count
        let gridWidth = max(Self.minimumWidth, width - 2 * Self.margin)
        gridSpacing = ((gridWidth - CGFloat(count) * cardSide) / CGFloat(count - 1)).rounded(.down)
        (largeCardWidth, largeCardSpacing) = Self.fit(count: max(2, regularCount - 1), in: available)
        isWide = Self.isWide(width, textScale: textScale)
    }

    static func isWide(_ width: CGFloat, textScale: CGFloat) -> Bool { width >= 700 * textScale }

    private static func fit(count: Int, in available: CGFloat) -> (side: CGFloat, spacing: CGFloat) {
        let gaps = CGFloat(count - 1)
        let side = ((available - minimumSpacing * gaps) / CGFloat(count) / step).rounded(.down) * step
        return (side, ((available - CGFloat(count) * side) / gaps).rounded(.down))
    }
}

/// Lo que cabe en la página. Al abrir un panel el ancho cambia en cada fotograma, y con él
/// `pageLayout`; esto solo cambia al pasar por un corte. Las páginas de listas, caras de rehacer, leen
/// esto y no se enteran de lo demás.
struct PageBreakpoints: Hashable, Sendable {
    /// Lo mismo que `PageLayout.isWide`.
    let isWide: Bool
    /// Cabe la duración de las canciones.
    let showsTime: Bool
    let detailHeader: DetailHeaderLayout

    init(width: CGFloat, textScale: CGFloat = 1) {
        isWide = PageLayout.isWide(width, textScale: textScale)
        showsTime = TrackRowStyle.showsTime(width: width, textScale: textScale)
        detailHeader = DetailHeaderLayout(width: width, textScale: textScale)
    }
}

/// `PageLayout.playerClearance` con el tamaño de texto de la ventana, o nada donde no hay barra que tape.
@propertyWrapper
struct PlayerClearance: DynamicProperty {
    @Environment(\.textScale) private var textScale
    @Environment(\.hasPlayerBar) private var hasPlayerBar
    var wrappedValue: CGFloat { hasPlayerBar ? PageLayout.playerClearance(textScale: textScale) : 0 }
}

extension EnvironmentValues {
    /// La barra del reproductor flota sobre el contenido. En el minirreproductor no hay.
    @Entry var hasPlayerBar = true
    @Entry var pageLayout = PageLayout(width: 1000)
    @Entry var pageBreakpoints = PageBreakpoints(width: 1000)
}
