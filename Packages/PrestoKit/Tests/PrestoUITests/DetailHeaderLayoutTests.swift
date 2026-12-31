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

    /// Encima, como en Música: 200 puntos si caben, y menos solo donde no.
    @Test func encimaLaCarátulaMideDoscientos() {
        for width: CGFloat in [422, 300, 282] { #expect(DetailHeaderLayout(width: width).isStacked && DetailHeaderLayout(width: width).artworkSide == 200, "\(width)") }
        #expect(DetailHeaderLayout(width: 200).artworkSide <= 200 - 2 * PageLayout.detailMargin)
    }

    @Test func laDuraciónDejaSitioAlTítulo() {
        #expect(!TrackRowStyle.showsTime(width: 282, textScale: 1) && TrackRowStyle.showsTime(width: 422, textScale: 1) && !TrackRowStyle.showsTime(width: 422, textScale: 2))
    }

    /// Al abrir un panel el ancho pasa por cientos de valores: la página solo se rehace en los cortes.
    @Test func thePageIsRebuiltOnlyWhereSomethingStopsFitting() {
        let steps = stride(from: 1100.0, through: 260, by: -1).map { PageBreakpoints(width: $0) }
        let changes = zip(steps, steps.dropFirst()).count { $0 != $1 }
        #expect((1...6).contains(changes), "\(changes)")
        #expect(PageBreakpoints(width: 700).isWide && !PageBreakpoints(width: 699).isWide && !PageBreakpoints(width: 700, textScale: 2).isWide)
        #expect(PageLayout(width: 700).isWide && !PageLayout(width: 699).isWide)
    }
}

@MainActor
struct TextScaleLayoutTests {
    @Test func atNormalSizeNothingChanges() {
        #expect(QueueRow.height(textScale: 1) == QueueRow.height)
        #expect(PlayerBarView.height(textScale: 1) == PlayerBarView.height)
        #expect(PageLayout.playerClearance(textScale: 1) == PageLayout.playerClearance)
    }

    @Test func theListsLeaveRoomForATallerBar() {
        let growth = PlayerBarView.height(textScale: 2) - PlayerBarView.height
        #expect(growth > 0)
        #expect(PageLayout.playerClearance(textScale: 2) == PageLayout.playerClearance + growth)
    }

    @Test func twoLinesFitInEachRow() {
        for scale in [1.0, 1.25, 1.5, 2] {
            // Título de 13 puntos y artista de 12, con la altura de línea del sistema.
            let lines = (16 + 15) * scale
            // En la cola, el título pasa a dos antes que quedarse en unas pocas letras.
            let queueLines = lines + (QueueRow.isTall(textScale: scale) ? 16 * scale : 0)
            #expect(QueueRow.height(textScale: scale) >= queueLines && PlayerBarView.height(textScale: scale) >= lines, "al \(scale)")
        }
    }
}
