import SwiftUI

/// Medidas de una página según el ancho disponible. Como en Música, lo que cambia con la ventana es el tamaño de
/// las tarjetas y no cuántas hay: el número solo salta en unos pocos anchos, y la siguiente asoma siempre lo mismo por
/// la derecha.
///
/// Entre un salto y otro, de una tarjeta a la siguiente hay un punto más por cada punto de ancho, pero ellas crecen de
/// cuatro en cuatro y la separación pone la diferencia. Así, al arrastrar el borde, casi ningún paso las rehace.
///
/// Las proporciones están medidas en Música (`docs/fases/fase-10-tarjetas.md`). Para que cada punto de ancho no sea
/// otra imagen, las carátulas se piden por escalones: ver `ArtworkStep`.
struct PageLayout: Hashable, Sendable {
    static let margin: CGFloat = 34
    static let detailMargin: CGFloat = 40
    /// Lo que asoma la tarjeta siguiente a la última entera.
    static let peek: CGFloat = 36
    /// Espacio al final de cada página para que la barra del reproductor no tape la última fila.
    static let playerClearance: CGFloat = 96
    /// Con el texto ampliado la barra es más alta.
    static func playerClearance(textScale: CGFloat) -> CGFloat { playerClearance + PlayerBarView.height(textScale: textScale) - PlayerBarView.height }

    /// La menor separación entre columnas de una rejilla de fichas.
    static let minimumSpacing: CGFloat = 20
    private static let step: CGFloat = 4
    /// Más estrechas no se lee lo que dicen: antes que encoger, hay una columna menos.
    private static let minimumSide: CGFloat = 120
    /// Lo que crece una tarjeta cuando solo cabe una.
    private static let singleSide: CGFloat = 190
    /// Las grandes llevan dentro un título de dos líneas y hasta tres de subtítulo.
    static let minimumLargeSide: CGFloat = 200
    /// Alto entre ancho de una tarjeta grande.
    static let largeRatio: CGFloat = 4 / 3

    /// Cuántas tarjetas pequeñas, según el ancho. A partir de seis, en una ventana más ancha hay las mismas y son
    /// mayores: es lo que hace Música, y lo que deja en unas pocas las carátulas que se mueven a la vez.
    ///
    /// - Parameter previous: las que había. Para cambiarlas hay que pasarse del corte: con la ventana justo en uno, un
    ///   punto de más o de menos no cambia el tamaño de todo.
    private static func count(width: CGFloat, after previous: Int?) -> Int {
        guard var count = previous else { return 2 + cuts.count { width >= $0 } }
        while count < cuts.count + 2, width >= cuts[count - 2] + slack { count += 1 }
        while count > 2, width < cuts[count - 3] - slack { count -= 1 }
        return count
    }

    private static let cuts: [CGFloat] = [480, 700, 1000, 1200]
    static let slack: CGFloat = 12

    /// Entre qué cortes está.
    struct Tier: Hashable, Sendable {
        fileprivate let count: Int, largeCount: Int
        fileprivate let columns: Int, large: CGFloat
    }

    let tier: Tier

    /// Cuántas grandes se ven, de más a menos. Con parte decimal, la última se ve cortada.
    private static let largeCounts: [CGFloat] = [4.5, 4, 3, 2.25, 2]

    /// Ancho de la página.
    let width: CGFloat
    let columns: Int
    let cardSide: CGFloat
    let cardSpacing: CGFloat
    let gridSpacing: CGFloat
    /// Las de una fila de vídeos: apaisadas y más anchas que las demás, como en Música.
    let videoWidth: CGFloat
    let videoSpacing: CGFloat
    let largeCardWidth: CGFloat
    let largeCardSpacing: CGFloat
    /// Caben las columnas de artista y álbum, y la carátula grande.
    let isWide: Bool

    let largeCardHeight: CGFloat

    /// Con el texto ampliado hay menos tarjetas y más anchas, y las columnas de texto se juntan antes.
    ///
    /// - Parameters:
    ///   - previous: dónde estaba la página antes de este ancho. Quien la sigue es `PageLayoutMemory`.
    ///   - keeping: cómo estaba antes de abrir un panel. Como en Música, siguen siendo las mismas tarjetas, más pequeñas,
    ///     mientras quepan.
    init(width: CGFloat, textScale: CGFloat = 1, after previous: Tier? = nil, keeping: Tier? = nil) {
        self.width = width
        // La página más estrecha es la de la ventana mínima con un panel abierto. Más pequeña solo es un
        // momento, mientras se coloca la ventana.
        let full = max(Self.minimumSide, width - 2 * Self.margin)
        let available = max(Self.minimumSide, width - Self.margin - Self.peek)
        // Lo que cambia con el ampliado es cuántas pequeñas caben.
        let largeCount = max(Self.count(width: width, after: previous?.largeCount), keeping?.largeCount ?? 0)
        let gap: CGFloat = largeCount < 5 ? 16 : 20
        // Los lados crecen menos que el texto, o ampliado no cabría más que una.
        let growth = 1 + (textScale - 1) / 4
        func pitch(_ count: CGFloat) -> CGFloat { (available / count).rounded(.down) }
        func side(_ count: CGFloat) -> CGFloat { ((pitch(count) - gap) / Self.step).rounded() * Self.step }
        /// Si caben tantas. Las que ya había, un poco más apretadas; para que haya más que antes, con holgura.
        func fits(_ count: CGFloat, _ least: CGFloat, before: CGFloat?) -> Bool {
            let margin = before.map { $0 == count ? -Self.step : $0 < count ? Self.step : 0 } ?? 0
            return pitch(count) - gap >= least + margin
        }

        let count = max(Self.count(width: width / growth, after: previous?.count), keeping?.count ?? 0)
        var columns = count
        while columns > 1, !fits(CGFloat(columns), Self.minimumSide * growth, before: previous.map { CGFloat($0.columns) }) { columns -= 1 }
        let cardSide = columns > 1 ? side(CGFloat(columns)) : min(full, Self.singleSide * growth).rounded(.down)
        (self.columns, self.cardSide, cardSpacing) = (columns, cardSide, columns > 1 ? pitch(CGFloat(columns)) - cardSide : gap)
        gridSpacing = columns > 1 ? ((full - CGFloat(columns) * cardSide) / CGFloat(columns - 1)).rounded(.down) : gap

        // Dos por cada tres de las otras, o la última a medias.
        let videos = (CGFloat(columns) * 4 / 3).rounded() / 2
        videoWidth = columns > 1 ? side(videos) : min(full, cardSide * 1.5).rounded(.down)
        videoSpacing = columns > 1 ? pitch(videos) - videoWidth : gap

        // Las grandes son las mismas ampliadas: son más anchas y ya les sobra sitio.
        let large = Self.largeCounts[(Self.cuts.count + 2 - largeCount)...].first { fits($0, Self.minimumLargeSide, before: previous?.large) }
        largeCardWidth = large.map(side) ?? min(full, Self.minimumLargeSide * growth).rounded(.down)
        largeCardSpacing = large.map { pitch($0) - side($0) } ?? gap
        tier = Tier(count: count, largeCount: largeCount, columns: columns, large: large ?? 1)
        largeCardHeight = (largeCardWidth * Self.largeRatio).rounded()
        isWide = Self.isWide(width, textScale: textScale)
    }

    /// Cuántas grandes se ven, contando las cortadas.
    var largeColumns: Int { max(1, Int(((width - Self.margin) / (largeCardWidth + largeCardSpacing)).rounded(.up))) }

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
}

/// Las medidas de una página que va cambiando de ancho: recuerda las de antes, para no ir y venir en los cortes.
///
/// Se pregunta al pintar y no se observa: con el mismo ancho contesta siempre lo mismo.
@MainActor
final class PageLayoutMemory {
    private var last: (layout: PageLayout, textScale: CGFloat)?
    /// Las que tenía al abrir el panel de al lado. Al cerrarlo vuelve a ellas, y no a las del otro lado del corte.
    private var beforePanel: (layout: PageLayout, textScale: CGFloat)?
    private var hadPanel = false

    /// De un paso así no se viene de arrastrar el borde: la ventana se está colocando o se ha puesto de otro tamaño.
    private static let jump: CGFloat = 60

    func layout(width: CGFloat, textScale: CGFloat, hasPanel: Bool = false) -> PageLayout {
        if hasPanel, !hadPanel { beforePanel = last }
        hadPanel = hasPanel
        if !hasPanel, let before = beforePanel, before.layout.width == width, before.textScale == textScale {
            (last, beforePanel) = (before, nil)
        }
        if let last, last.layout.width == width, last.textScale == textScale { return last.layout }
        let isNear = last.map { $0.textScale == textScale && abs($0.layout.width - width) < Self.jump } == true
        let layout = PageLayout(width: width, textScale: textScale, after: isNear ? last?.layout.tier : nil, keeping: hasPanel ? beforePanel?.layout.tier : nil)
        last = (layout, textScale)
        return layout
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
