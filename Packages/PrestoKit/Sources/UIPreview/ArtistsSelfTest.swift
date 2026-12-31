import AppKit
import PrestoUI

/// Artistas de la biblioteca, a dos columnas. `PRESTO_SELFTEST_ONLY=artists`.
@MainActor
enum ArtistsSelfTest {
    private static func check(_ name: String, _ passed: Bool) { SelfTest.check(name, passed) }
    private static func artist(_ index: Int) -> Route { .artist(id: "\(index)", library: true) }

    private static let rowHeight: CGFloat = 54

    /// La lista: el desplazamiento de página más estrecho, sin contar la barra lateral.
    private static var list: NSScrollView? {
        SelfTest.pageScrollViews(minimumWidth: 150).filter { !($0.documentView is NSTableView) }.min { $0.frame.width < $1.frame.width }
    }

    private static var listOffset: CGFloat { list.map { $0.contentView.bounds.minY + $0.contentInsets.top } ?? -1 }

    /// Centro de una fila, contando desde 0 («Todos los artistas»), desde arriba de la ventana.
    private static func center(ofRow row: Int) -> CGPoint {
        guard let list, let content = SelfTest.window.contentView else { return .zero }
        let frame = list.convert(list.bounds, to: nil)
        // La primera va debajo del título: 41 puntos y 8 de separación.
        return CGPoint(x: frame.midX, y: content.bounds.height - frame.maxY + list.contentInsets.top + 49 + (CGFloat(row) + 0.5) * rowHeight - listOffset)
    }

    /// Entera, entre la barra de herramientas y la cápsula del reproductor.
    private static func isVisible(row: Int) -> Bool {
        let y = center(ofRow: row).y, limits = 52 + rowHeight / 2...SelfTest.window.contentView!.bounds.height - 74 - rowHeight / 2
        if !limits.contains(y) { print("  la fila \(row) está en \(Int(y)), fuera de \(limits)") }
        return limits.contains(y)
    }

    private static func click(row: Int, count: Int = 1) { SelfTest.click(x: center(ofRow: row).x, y: center(ofRow: row).y, count: count) }

    private static func arrow(_ character: Int, _ code: UInt16) { SelfTest.key(String(UnicodeScalar(character)!), code: code) }

    static func run(source: PreviewSource) async {
        print("\nArtistas:")
        SelfTest.openSection(row: 1)
        await SelfTest.pause(600)
        SelfTest.openSection(row: 7)
        await SelfTest.pause(1200)
        print("  pintada: \(SelfTest.last("page.paint").map { "\($0.detail) \($0.milliseconds.formatted(.number.precision(.fractionLength(1)))) ms" } ?? "-")")
        check("la lista está, con todos los artistas (\(Int(list?.documentView?.frame.height ?? 0)) puntos)", (list?.documentView?.frame.height ?? 0) >= 301 * rowHeight)
        check("y a la derecha, los álbumes de todos (\(UIAutomation.shownArtist?.name ?? "-"))", UIAutomation.shownArtist == .libraryAlbums)
        SelfTest.shot("artistas-todos")

        click(row: 6)
        await SelfTest.pause(700)
        check("un clic enseña al artista sin salir de la página (\(UIAutomation.shownArtist?.name ?? "-"))", UIAutomation.shownArtist == artist(5) && UIAutomation.currentRoute == .libraryArtists)
        SelfTest.shot("artistas-elegido")

        // Con la app delante, la elegida va del color de énfasis.
        UIAutomation.isAppActive = true
        await SelfTest.pause(200)
        SelfTest.shot("artistas-elegido-delante")
        UIAutomation.isAppActive = nil

        // El clic le ha dado el teclado a la lista.
        arrow(NSDownArrowFunctionKey, 125)
        await SelfTest.pause(400)
        check("flecha abajo pasa al siguiente (\(UIAutomation.shownArtist?.name ?? "-"))", UIAutomation.shownArtist == artist(6))
        var times: [Double] = []
        BodyCount.reset()
        for _ in 0..<40 {
            let start = ContinuousClock.now
            arrow(NSDownArrowFunctionKey, 125)
            SelfTest.window.layoutIfNeeded()
            SelfTest.window.displayIfNeeded()
            CATransaction.flush()
            times.append((ContinuousClock.now - start) / .milliseconds(1))
            await SelfTest.pause(30)
        }
        times.sort()
        print("  una flecha, con la lista bajando: mediana \(times[20].formatted(.number.precision(.fractionLength(1)))) ms, p95 \(times[37].formatted(.number.precision(.fractionLength(1)))) ms, máximo \(times[39].formatted(.number.precision(.fractionLength(1)))) ms")
        if BodyCount.isEnabled { print("  repintados por flecha: \(["ArtistList", "ArtistRowFace", "LibraryArtistPage", "TrackRowView"].map { "\($0) \((Double(BodyCount.counts[$0] ?? 0) / 40).formatted(.number.precision(.fractionLength(1))))" }.joined(separator: ", "))") }
        await SelfTest.pause(500)
        check("cuarenta flechas seguidas bajan cuarenta (\(UIAutomation.shownArtist?.name ?? "-")) y la elegida se ve", UIAutomation.shownArtist == artist(46) && isVisible(row: 47))
        arrow(NSUpArrowFunctionKey, 126)
        await SelfTest.pause(300)
        // Al ritmo de una tecla mantenida: con todas en el mismo instante, SwiftUI se salta a veces el último desplazamiento.
        for _ in 0..<20 {
            arrow(NSUpArrowFunctionKey, 126)
            await SelfTest.pause(30)
        }
        await SelfTest.pause(300)
        check("y subiendo también se ve", UIAutomation.shownArtist == artist(25) && isVisible(row: 26))
        for _ in 0..<20 { arrow(NSDownArrowFunctionKey, 125) }
        await SelfTest.pause(300)
        check("flecha arriba vuelve al anterior", UIAutomation.shownArtist == artist(45))

        SelfTest.key("m", code: 46)
        SelfTest.key("a", code: 0)
        await SelfTest.pause(400)
        check("escribir «ma» lleva al primero que empieza así (\(UIAutomation.shownArtist?.name ?? "-"))", UIAutomation.shownArtist == artist(5) && isVisible(row: 6))
        await SelfTest.pause(1200)
        SelfTest.key(String(UnicodeScalar(NSEndFunctionKey)!), code: 119)
        await SelfTest.pause(400)
        check("Fin lleva al último", UIAutomation.shownArtist == artist(299) && isVisible(row: 300))
        // Por uno que tiene varios álbumes.
        for _ in 0..<6 { arrow(NSUpArrowFunctionKey, 126) }
        let chosen = artist(293)
        await SelfTest.pause(900)

        // Quieta, no se repinta nada, aunque esté sonando.
        BodyCount.reset()
        await SelfTest.pause(1500)
        let own = ["ArtistList", "ArtistRowFace", "LibraryArtistsPage", "LibraryArtistPage", "TrackRowView", "TrackRowContent"].filter { BodyCount.counts[$0] != nil }
        if BodyCount.isEnabled { check("en reposo no se repinta nada (\(own.joined(separator: ", ")))", own.isEmpty) }

        // El sitio.
        SelfTest.scrollPage(to: 300)
        await SelfTest.pause(300)
        let place = listOffset, offset = SelfTest.pageOffset
        SelfTest.shot("artistas-antes-de-salir")
        SelfTest.openSection(row: 1)
        await SelfTest.pause(600)
        SelfTest.openSection(row: 7)
        await SelfTest.pause(900)
        SelfTest.shot("artistas-al-volver")
        check("al volver sigue elegido (\(UIAutomation.shownArtist?.name ?? "-"))", UIAutomation.shownArtist == chosen)
        check("la lista está donde estaba (\(place) y \(listOffset))", place > 0 && abs(listOffset - place) < 2)
        check("y el artista también (\(offset) y \(SelfTest.pageOffset))", offset > 0 && abs(SelfTest.pageOffset - offset) < 2)

        // Reproducir.
        guard case .libraryArtist(let saved)? = source.cachedState(for: chosen)?.content else { return check("el artista tiene álbumes", false) }
        let played = source.played.count, first = center(ofRow: 294)
        await SelfTest.pause(600)
        SelfTest.click(x: first.x, y: first.y)
        await SelfTest.pause(100)
        SelfTest.click(x: first.x, y: first.y, count: 2)
        await SelfTest.pause(400)
        check("doble clic en un artista pone todo lo suyo (\(PreviewPlayer.shared.model.queue.upcoming.count + 1) de \(saved.tracks.count))", PreviewPlayer.shared.model.queue.upcoming.count + 1 == saved.tracks.count(where: \.isPlayable))
        print("  canciones pedidas sueltas: \(source.played.count - played)")
        if let menu = PagesSelfTest.contextMenu(at: first) { print("    menú de un artista: " + PagesSelfTest.outline(menu).joined(separator: " | ")) } else { check("un artista tiene menú", false) }

        // A una columna: con un panel abierto en la ventana mínima no caben las dos.
        SelfTest.window.setContentSize(CGSize(width: 760, height: 480))
        await SelfTest.pause(700)
        SelfTest.shot("artistas-minima")
        check("en la ventana mínima siguen las dos columnas", UIAutomation.shownArtist == chosen)
        UIAutomation.toggleQueue()
        await SelfTest.pause(1200)
        SelfTest.shot("artistas-minima-panel")
        check("con un panel, una sola (\(UIAutomation.shownArtist?.name ?? "la rejilla"))", UIAutomation.shownArtist == nil)
        UIAutomation.toggleQueue()
        await SelfTest.pause(1200)
        check("y al cerrarlo vuelve el elegido", UIAutomation.shownArtist == chosen)
        // Cambiar de página mientras se abre un panel: una lista del sistema completada en dos pasos cerraba aquí la app.
        for wait in [40, 90, 160] {
            UIAutomation.toggleQueue()
            await SelfTest.pause(wait)
            SelfTest.openSection(row: 1)
            await SelfTest.pause(500)
            SelfTest.openSection(row: 7)
            await SelfTest.pause(500)
        }
        UIAutomation.toggleQueue()
        // Como estaba: las partes de después pulsan en puntos fijos.
        SelfTest.window.setContentSize(CGSize(width: 1326, height: 826))
        await SelfTest.pause(500)
    }
}
