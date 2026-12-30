import CoreGraphics
import Testing
@testable import PrestoUI

/// La página mide lo que deja la ventana sin la barra lateral ni el panel: 282 puntos con la ventana
/// mínima y la cola abierta.
@Suite("Cabeceras en una columna estrecha")
struct DetailHeaderLayoutTests {
    @Test(arguments: [282, 422, 552, 692, 1118], [1.0, 1.5, 2.0])
    func nadaSeSaleDeLaPágina(width: CGFloat, scale: CGFloat) {
        let header = DetailHeaderLayout(width: width, textScale: scale), available = width - 2 * PageLayout.detailMargin
        #expect(header.artworkSide <= available)
        if !header.isStacked { #expect(available - header.artworkSide - DetailHeaderLayout.spacing >= 240 * scale) }
        let highlights = ArtistHighlightsLayout(width: width, textScale: scale)
        #expect(CGFloat(highlights.columns) * highlights.step - ArtistHighlightsLayout.gap <= width - 2 * PageLayout.margin)
        #expect(ArtistHighlightsLayout.releaseSide <= highlights.columnWidth)
    }

    @Test func sinPanelSigueComoEstaba() {
        #expect(DetailHeaderLayout(width: 1118) == DetailHeaderLayout(width: 700))
        #expect(DetailHeaderLayout(width: 1118).artworkSide == 270 && !DetailHeaderLayout(width: 1118).isStacked)
        #expect(DetailHeaderLayout(width: 552).artworkSide == 190 && !DetailHeaderLayout(width: 552).isStacked)
        #expect(DetailHeaderLayout(width: 422).isStacked && DetailHeaderLayout(width: 1118, textScale: 2).isStacked == false)
    }

    @Test func laDuraciónDejaSitioAlTítulo() {
        #expect(!TrackRowStyle.showsTime(width: 282, textScale: 1) && TrackRowStyle.showsTime(width: 422, textScale: 1) && !TrackRowStyle.showsTime(width: 422, textScale: 2))
    }
}
