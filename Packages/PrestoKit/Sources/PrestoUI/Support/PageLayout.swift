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
    /// La de Música entre sus tarjetas, en las grandes y en las pequeñas: las dos filas llevan el mismo ritmo.
    static let minimumSpacing: CGFloat = 20
    private static let step: CGFloat = 4
    /// Más estrechas no se lee lo que dicen: antes que encoger, hay una columna menos.
    private static let minimumSide: CGFloat = 120
    /// Las grandes llevan dentro un título de dos líneas: antes que encoger más, la siguiente asoma menos.
    static let minimumLargeSide: CGFloat = 200
    /// Lo que ocupa el texto de una tarjeta grande: antetítulo, dos líneas de título, una de subtítulo y el
    /// margen de abajo. Es también lo que deja la proporción de Música, 4:3, a su tamaño de referencia.
    private static let largeTextHeight: CGFloat = 80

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

    /// La de Música, 4:3, mientras quepa el texto debajo de la carátula, que es cuadrada.
    let largeCardHeight: CGFloat

    /// Con el texto ampliado hay menos tarjetas y más anchas, y las columnas de texto se juntan antes.
    init(width: CGFloat, textScale: CGFloat = 1) {
        self.width = width
        // La página más estrecha es la de la ventana mínima con un panel abierto. Más pequeña solo es un
        // momento, mientras se coloca la ventana.
        let full = max(Self.minimumSide, width - 2 * Self.margin)
        let available = max(Self.minimumSide, width - Self.margin - Self.peek)
        // Los lados crecen menos que el texto, o ampliado no cabría más que una.
        let growth = 1 + (textScale - 1) / 4
        func cards(_ side: CGFloat) -> Int { max(2, Int(((available + 20) / (side + 20)).rounded())) }
        let regularCount = cards(Self.targetSide)
        let small = Self.fit(count: cards(Self.targetSide * growth), in: available, full: full, minimum: Self.minimumSide * growth, single: Self.targetSide * growth)
        (cardSide, cardSpacing, columns) = small
        gridSpacing = small.count > 1 ? ((full - CGFloat(small.count) * small.side) / CGFloat(small.count - 1)).rounded(.down) : Self.minimumSpacing
        // Las grandes son las mismas ampliadas: son más anchas y ya les sobra sitio.
        let large = Self.fit(count: max(2, regularCount - 1), in: available, full: full, minimum: Self.minimumLargeSide, single: Self.minimumLargeSide * growth)
        (largeCardWidth, largeCardSpacing) = (large.side, large.spacing)
        largeCardHeight = max(large.side * 4 / 3, large.side + Self.largeTextHeight * textScale).rounded()
        isWide = Self.isWide(width, textScale: textScale)
    }

    /// Columnas iguales que llenan la página de margen a margen.
    struct Grid: Hashable, Sendable {
        let columns: Int
        let side: CGFloat
        let spacing: CGFloat
    }

    /// Tantas columnas como quepan sin bajar de `minimum`, y nunca más de `most`. El lado va también de 4 en 4.
    func grid(minimum: CGFloat, most: Int = .max, margin: CGFloat = Self.margin, textScale: CGFloat = 1) -> Grid {
        let full = max(Self.minimumSide, width - 2 * margin), least = minimum * (1 + (textScale - 1) / 2)
        let columns = min(most, max(1, Int((full + Self.minimumSpacing) / (least + Self.minimumSpacing))))
        let gaps = CGFloat(columns - 1)
        let side = ((full - Self.minimumSpacing * gaps) / CGFloat(columns) / Self.step).rounded(.down) * Self.step
        return Grid(columns: columns, side: side, spacing: columns > 1 ? ((full - CGFloat(columns) * side) / gaps).rounded(.down) : Self.minimumSpacing)
    }

    /// Las categorías de Buscar.
    func categoryGrid(margin: CGFloat = Self.margin, textScale: CGFloat) -> Grid { grid(minimum: 212, margin: margin, textScale: textScale) }

    static func isWide(_ width: CGFloat, textScale: CGFloat) -> Bool { width >= 700 * textScale }

    /// Las que se piden, repartidas en el ancho, o las que quepan si quedan por debajo del mínimo. Cuando
    /// solo cabe una, llega hasta el margen y no crece más que `single`: la siguiente asoma lo que sobre.
    private static func fit(count: Int, in available: CGFloat, full: CGFloat, minimum: CGFloat, single: CGFloat) -> (side: CGFloat, spacing: CGFloat, count: Int) {
        for count in stride(from: count, to: 1, by: -1) {
            let gaps = CGFloat(count - 1)
            let side = ((available - minimumSpacing * gaps) / CGFloat(count) / step).rounded(.down) * step
            if side >= minimum { return (side, ((available - CGFloat(count) * side) / gaps).rounded(.down), count) }
        }
        return ((min(full, single) / step).rounded(.down) * step, minimumSpacing, 1)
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
