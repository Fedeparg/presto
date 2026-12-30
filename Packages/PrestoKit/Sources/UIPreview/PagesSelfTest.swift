import AppKit
import PrestoUI

/// Filas de canción, página de álbum y página de artista. `PRESTO_SELFTEST_ONLY=pages`.
@MainActor
enum PagesSelfTest {
    /// Centro de una fila del álbum, contando desde 0, con la página arriba del todo.
    private static func rowY(_ index: Int) -> CGFloat { 371 + CGFloat(index) * 46 }

    static func run(source: PreviewSource) async {
        print("\nPáginas:")
        await doubleClicks(source: source)
        await artistLink()
    }

    private static func artistLink() async {
        SelfTest.click(x: 600, y: 175)
        await SelfTest.pause(50)
        SelfTest.check("pulsar el artista de un álbum abre su página", UIAutomation.currentRoute == .artist(id: "3", library: false))
        await SelfTest.pause(1200)
        SelfTest.shot("artista-desde-album")
        await artistPlayButton()
    }

    /// Un doble clic de verdad deja que la fila se repinte (seleccionada y con el foco) entre un clic
    /// y otro, y el ratón se mueve algo. Mandar los dos seguidos no comprueba nada de eso.
    private static func doubleClicks(source: PreviewSource) async {
        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(1200)
        SelfTest.shot("album")
        var row = 0
        for (zone, x) in [("el título", 420.0), ("el hueco", 800.0), ("la duración", 1215.0)] {
            for gap in [60, 150, 300, 420] {
                let before = source.played.count
                await doubleClick(x: x, y: rowY(row % 3), gap: gap)
                await SelfTest.pause(120)
                SelfTest.check("doble clic a \(gap) ms sobre \(zone) reproduce una vez (\(source.played.count - before))", source.played.count == before + 1)
                await SelfTest.pause(700)
                row += 1
            }
        }
        let before = source.played.count
        SelfTest.click(x: 420, y: rowY(0))
        await SelfTest.pause(900)
        SelfTest.click(x: 420, y: rowY(0))
        await SelfTest.pause(200)
        SelfTest.check("dos clics separados no reproducen", source.played.count == before)
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(100)
        SelfTest.check("Intro reproduce la seleccionada", source.played.count == before + 1)
    }

    private static func artistPlayButton() async {
        let model = PreviewPlayer.shared.model
        SelfTest.click(x: artistPlay.x, y: artistPlay.y)
        await SelfTest.pause(50)
        SelfTest.check("el botón grande pone la emisora del artista", model.nowPlaying?.id == "ra.a-3" && model.nowPlaying?.isPlaying == true)
        await SelfTest.pause(900)
        SelfTest.shot("artista-sonando")
        SelfTest.click(x: artistPlay.x, y: artistPlay.y)
        await SelfTest.pause(50)
        SelfTest.check("y con ella puesta, pausa", model.nowPlaying?.id == "ra.a-3" && model.nowPlaying?.isPlaying == false)
        UIAutomation.open(.artist(id: "sin-foto", library: false))
        await SelfTest.pause(1000)
        SelfTest.shot("artista-sin-foto")
    }

    /// Centro del botón de reproducir de un artista con foto.
    private static let artistPlay = CGPoint(x: 767, y: 352)

    static func doubleClick(x: CGFloat, y: CGFloat, gap: Int) async {
        SelfTest.mouse(.leftMouseDown, x, y)
        await SelfTest.pause(20)
        SelfTest.mouse(.leftMouseUp, x, y)
        await SelfTest.pause(20)
        SelfTest.hover(x: x + 1, y: y)
        await SelfTest.pause(max(1, gap - 40))
        SelfTest.mouse(.leftMouseDown, x, y, count: 2)
        await SelfTest.pause(20)
        SelfTest.mouse(.leftMouseUp, x, y, count: 2)
    }
}
