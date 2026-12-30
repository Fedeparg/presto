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
        await favorites(source: source)
        await artistLink()
        await severalArtists()
        await highlights(source: source)
    }

    // MARK: Lo destacado de un artista

    /// Las canciones populares a la vista, de arriba abajo y de izquierda a derecha.
    private static func topSongs() -> [AccessibleElement] {
        find { $0.role == "AXButton" && $0.label.contains(", ") && $0.actions.count > 1 && $0.frame.height == 54 }
    }

    private static func center(_ element: AccessibleElement) -> CGPoint {
        CGPoint(x: element.frame.midX - SelfTest.window.frame.minX, y: SelfTest.window.frame.maxY - element.frame.midY)
    }

    private static func highlights(source: PreviewSource) async {
        let route = Route.artist(id: "4", library: false)
        UIAutomation.open(route)
        await SelfTest.pause(1200)
        guard case .artist(let header, _)? = source.cachedState(for: route)?.content, let all = header.highlights?.songs else { return SelfTest.check("el artista tiene canciones populares", false) }
        SelfTest.shot("artista-destacado")
        let songs = topSongs()
        songs.prefix(2).forEach { print("    " + $0.description) }
        SelfTest.check("las canciones populares van en columnas de tres (\(songs.count) montadas de \(all.count))", songs.count >= 6 && songs[0].frame.minX == songs[2].frame.minX && songs[3].frame.minX > songs[0].frame.minX && songs[3].frame.minY == songs[0].frame.minY)
        let release = find { $0.role == "AXButton" && $0.label.hasSuffix(" 2026, 16 canciones") }
        release.forEach { print("    " + $0.description) }
        SelfTest.check("el lanzamiento es un solo elemento, con su fecha y su título", release.count == 1)
        guard let first = songs.first else { return }

        let spot = center(first), played = source.played.count
        await doubleClick(x: spot.x, y: spot.y, gap: 150)
        await SelfTest.pause(700)
        SelfTest.check("doble clic en una popular la reproduce una vez, con las demás en la cola", source.played.count == played + 1 && source.played.last == all[0].id && PreviewPlayer.shared.model.queue.upcoming.count >= 15)
        arrow(NSRightArrowFunctionKey, 124)
        arrow(NSDownArrowFunctionKey, 125)
        SelfTest.key("\r", code: 36)
        await SelfTest.pause(200)
        SelfTest.check("flecha derecha, flecha abajo e Intro reproducen la quinta", source.played.last == all[4].id)
        await SelfTest.pause(400)
        SelfTest.shot("artista-popular-elegida")
        for _ in 0..<4 { arrow(NSRightArrowFunctionKey, 124); await SelfTest.pause(450) }
        await SelfTest.pause(700)
        let chosen = topSongs().first(where: \.isSelected)
        SelfTest.check("con las flechas, la elegida se queda a la vista", chosen.map { SelfTest.window.frame.contains($0.frame) } == true)
        SelfTest.shot("artista-populares-desplazadas")
        let title = find { $0.role == "AXHeading" && $0.label == header.highlights?.title }.first
        print("    " + (title?.description ?? "sin título"), title?.frame ?? .zero)
        if let title {
            // El título acompaña al desplazamiento: se pulsa donde se ve, que es el margen de la página.
            SelfTest.click(x: 208 + 34 + 40, y: SelfTest.window.frame.maxY - title.frame.midY)
            await SelfTest.pause(300)
            SelfTest.check("pulsar el título, ya desplazado, abre la lista entera (\(UIAutomation.currentRoute?.name ?? "-"))", UIAutomation.currentRoute == .shelf(id: "top-songs", title: title.label))
            UIAutomation.goBack()
            await SelfTest.pause(700)
            SelfTest.shot("artista-al-volver")
            topSongs().filter(\.isSelected).forEach { print("    " + $0.description, $0.frame, SelfTest.window.frame) }
            SelfTest.check("al volver sigue desplazada", topSongs().contains { $0.isSelected && SelfTest.window.frame.contains($0.frame) })
        }
        if let star = topSongs().first, let mark = favoriteAction(star) {
            let before = source.library.commands.count
            star.perform(mark)
            await SelfTest.pause(300)
            SelfTest.check("una popular se puede marcar como favorita", source.library.commands.count == before + 1)
        } else { SelfTest.check("una popular ofrece marcarla", false) }

        for (id, columns, name) in [("sin-lanzamiento", 3, "sin lanzamiento, las canciones empiezan en el margen"), ("con-2", 1, "con dos canciones hay una columna")] {
            UIAutomation.open(.artist(id: id, library: false))
            await SelfTest.pause(1200)
            SelfTest.shot("artista-\(id)")
            let cells = topSongs(), seen = Set(cells.map(\.frame.minX)).count
            SelfTest.check("\(name) (\(cells.count) canciones, \(seen) columnas)", columns == 1 ? cells.count == 2 && seen == 1 : seen >= columns && (cells.first?.frame.minX ?? 0) - SelfTest.window.frame.minX < 230)
        }
        UIAutomation.open(.artist(id: "con-playlist", library: false))
        await SelfTest.pause(1200)
        SelfTest.shot("artista-con-playlist")
        find { $0.role == "AXButton" && $0.label.contains("imprescindibles") }.first?.press()
        await SelfTest.pause(200)
        SelfTest.check("lo destacado abre su página", UIAutomation.currentRoute == .playlist(id: "3", library: false))
    }

    private static func arrow(_ character: Int, _ code: UInt16) { SelfTest.key(String(UnicodeScalar(character)!), code: code) }

    private static func severalArtists() async {
        UIAutomation.open(.album(id: "9", library: false))
        await SelfTest.pause(1200)
        SelfTest.shot("album-dos-artistas")
        let names = [9, 10].map(PreviewData.artist)
        let links = find { $0.role == "AXLink" && !$0.label.isEmpty }
        links.forEach { print("    " + $0.description) }
        SelfTest.check("un álbum de dos artistas tiene un enlace para cada uno", links.count == 2 && zip(links, names).allSatisfy { $0.label.hasSuffix(" " + $1) })
        guard let last = links.last else { return }
        last.press()
        await SelfTest.pause(100)
        SelfTest.check("y el segundo lleva al segundo", UIAutomation.currentRoute == .artist(id: "10", library: false))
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
                var attempt = await attemptDoubleClick(x: x, row: row, gap: gap, source: source)
                // Con la máquina cargada, el banco puede dar el segundo clic fuera de plazo: se repite.
                for _ in 0..<4 where attempt.isLate {
                    print("    a \(gap) ms sobre \(zone): entregado a \(attempt.elapsed) ms, fuera de plazo; no cuenta")
                    attempt = await attemptDoubleClick(x: x, row: row, gap: gap, source: source)
                }
                SelfTest.check("doble clic a \(gap) ms (\(attempt.elapsed) reales) sobre \(zone) reproduce una vez (\(attempt.played))", attempt.played == 1 && !attempt.isLate)
                row += 1
            }
        }
        await busyDoubleClick(source: source)
        await burst(source: source)
        await alternateRows(source: source)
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

    /// Los dos clics llegan a 150 ms, pero la app está ocupada y ve el segundo mucho después.
    private static func busyDoubleClick(source: PreviewSource) async {
        let before = source.played.count
        SelfTest.click(x: 420, y: rowY(1))
        await SelfTest.pause(150)
        SelfTest.click(x: 420, y: rowY(1), count: 2)
        block(NSEvent.doubleClickInterval + 0.2)
        await SelfTest.pause(200)
        SelfTest.check("un doble clic vale aunque la app se atasque entre los dos clics (\(source.played.count - before))", source.played.count == before + 1)
        await SelfTest.pause(700)
    }

    private static func block(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    /// Un doble clic y cuántas veces ha sonado algo con él.
    private static func attemptDoubleClick(x: CGFloat, row: Int, gap: Int, source: PreviewSource) async -> (played: Int, elapsed: Int, isLate: Bool) {
        let before = source.played.count
        let elapsed = await doubleClick(x: x, y: rowY(row % 3), gap: gap)
        await SelfTest.pause(120)
        let played = source.played.count - before
        await SelfTest.pause(600)
        // Las pausas se alargan si la máquina está cargada: pasado el plazo del sistema ya no es un doble clic.
        return (played, elapsed, elapsed > Int(NSEvent.doubleClickInterval * 1000))
    }

    /// Primera, segunda y primera otra vez, todo dentro del plazo: son tres clics, no un doble clic.
    private static func alternateRows(source: PreviewSource) async {
        let before = source.played.count, start = ContinuousClock.now
        for row in [0, 1, 0] {
            SelfTest.click(x: 420, y: rowY(row))
            await SelfTest.pause(80)
        }
        let elapsed = Int((ContinuousClock.now - start) / .milliseconds(1))
        await SelfTest.pause(200)
        SelfTest.check("clic en A, en B y en A (\(elapsed) ms) no reproduce (\(source.played.count - before))", source.played.count == before)
        await SelfTest.pause(600)
    }

    /// `PRESTO_DOUBLE_CLICKS=400`: tantos dobles clics seguidos, para ver si se pierde alguno.
    private static func burst(source: PreviewSource) async {
        guard let count = Int(ProcessInfo.processInfo.environment["PRESTO_DOUBLE_CLICKS"] ?? "") else { return }
        let gaps = [60, 150, 300, 420], zones: [CGFloat] = [420, 800, 1215]
        var lost: [String] = [], late = 0
        for index in 0..<count {
            let gap = gaps[index % gaps.count], x = zones[index / gaps.count % zones.count]
            let attempt = await attemptDoubleClick(x: x, row: index, gap: gap, source: source)
            if attempt.isLate { late += 1 } else if attempt.played != 1 { lost.append("\(gap) ms (\(attempt.elapsed) reales), x \(Int(x)): \(attempt.played)") }
        }
        SelfTest.check("ráfaga de \(count) dobles clics: se pierden \(lost.count) \(lost); \(late) llegaron fuera de plazo y no cuentan", lost.isEmpty)
    }

    // MARK: Favoritos y accesibilidad

    private static func favorites(source: PreviewSource) async {
        let spoken = BodyCount.counts["TrackSpeech"]
        AccessibleElement.enable()
        await SelfTest.pause(300)
        let id = trackID(at: 0), marks = source.library.marks
        let rows = find { $0.role == "AXButton" && $0.label.contains(", ") && !$0.actions.isEmpty }
        rows.prefix(5).forEach { print("    " + $0.description) }
        guard let row = rows.first else { return SelfTest.check("hay filas accesibles", false) }
        SelfTest.check("cada canción es un solo elemento, con sus acciones (\(rows.count))", rows.count >= 8 && rows.allSatisfy { $0.children.isEmpty })
        if BodyCount.isEnabled {
            SelfTest.check("nadie pone en palabras las duraciones hasta que alguien las lee (\(spoken ?? 0) antes, \(BodyCount.counts["TrackSpeech"] ?? 0) después)", spoken == nil && row.value.contains(" "))
        }
        SelfTest.check("la fila elegida se anuncia seleccionada", row.isSelected)
        guard let mark = favoriteAction(row) else { return SelfTest.check("la fila ofrece marcarla", false) }
        let value = row.value, label = row.label
        row.perform(mark)
        await SelfTest.pause(500)
        SelfTest.check("la acción «\(mark.name)» la marca", marks.isFavorite(track: id))
        SelfTest.shot("album-favorita")
        let after = find { $0.label == label }.first
        print("    " + (after?.description ?? ""))
        SelfTest.check("y ahora ofrece quitarla", after.flatMap(favoriteAction).map { $0.name != mark.name } == true && after?.value != value)
        SelfTest.click(x: rowStarX, y: rowY(0))
        await SelfTest.pause(500)
        SelfTest.check("pulsar la estrella la desmarca", !marks.isFavorite(track: id))
        let played = source.played.count
        row.press()
        await SelfTest.pause(100)
        SelfTest.check("la acción por defecto de la fila reproduce", source.played.count == played + 1)
        let link = find { $0.role != "AXStaticText" && $0.label.hasSuffix(" " + PreviewData.artist(3)) && $0.actions.isEmpty }
        link.forEach { print("    " + $0.description) }
        SelfTest.check("el artista del álbum se anuncia como enlace a su página", link.contains { $0.role == "AXLink" })
    }

    private static func artistAccessibility() async {
        let marks = PreviewSource.shared.library.marks
        let headings = find { $0.role == "AXHeading" }.map(\.label)
        SelfTest.check("el nombre y las secciones son cabeceras (\(headings.count))", headings.contains(PreviewData.artist(3)) && headings.contains("Álbumes"))
        let star = find { $0.role == "AXCheckBox" }
        (find { ["AXButton", "AXHeading"].contains($0.role) }.filter { $0.label.isEmpty || $0.label.contains(PreviewData.artist(3)) } + star).forEach { print("    " + $0.description, $0.frame) }
        guard let star = star.first else { return SelfTest.check("la estrella del artista es un conmutador", false) }
        SelfTest.check("la estrella del artista es un conmutador apagado", star.value == "0")
        star.press()
        await SelfTest.pause(500)
        SelfTest.check("y al pulsarla queda encendido", marks.isFavorite(artist: "3") && find { $0.role == "AXCheckBox" }.first?.value == "1")
        SelfTest.shot("artista-favorito")
    }

    /// Centro de la estrella de una fila del álbum.
    private static let rowStarX: CGFloat = 249

    private static func favoriteAction(_ row: AccessibleElement) -> NSAccessibilityCustomAction? { row.actions.first { $0.name.localizedCaseInsensitiveContains("favorit") } }

    private static func find(_ matches: (AccessibleElement) -> Bool) -> [AccessibleElement] { AccessibleElement.find(in: SelfTest.window, matches) }

    private static func trackID(at index: Int) -> String {
        guard case .detail(_, let tracks, _) = PreviewSource.shared.cachedState(for: .album(id: "3", library: false))?.content else { return "" }
        return tracks[index].id
    }

    private static func artistPlayButton() async {
        let model = PreviewPlayer.shared.model
        SelfTest.click(x: artistPlay.x, y: artistPlay.y)
        await SelfTest.pause(50)
        SelfTest.check("el botón grande pone la emisora del artista", model.nowPlaying?.id == "ra.a-3" && model.nowPlaying?.isPlaying == true)
        await SelfTest.pause(900)
        SelfTest.shot("artista-sonando")
        await artistAccessibility()
        SelfTest.click(x: artistPlay.x, y: artistPlay.y)
        await SelfTest.pause(50)
        let play = find { $0.role == "AXButton" && $0.label.hasSuffix(" " + PreviewData.artist(3)) && !$0.label.contains(",") }
        play.forEach { print("    " + $0.description) }
        SelfTest.check("el botón grande dice a quién reproduce", play.contains { $0.frame.width == $0.frame.height })
        SelfTest.check("y con ella puesta, pausa", model.nowPlaying?.id == "ra.a-3" && model.nowPlaying?.isPlaying == false)
        // Ni las canciones de un álbum ni las sueltas llevan el identificador de lo que se pulsó.
        for (id, what) in [("con-album", "un álbum"), ("sin-emisora", "sus canciones")] {
            UIAutomation.open(.artist(id: id, library: false))
            await SelfTest.pause(1000)
            SelfTest.click(x: artistPlay.x, y: artistPlay.y)
            await SelfTest.pause(700)
            let song = model.nowPlaying?.id
            SelfTest.check("el botón grande con \(what) lo reproduce, con el resto en la cola", model.nowPlaying?.isPlaying == true && model.nowPlaying?.isLive == false && model.queue.upcoming.count >= 9)
            SelfTest.click(x: artistPlay.x, y: artistPlay.y)
            await SelfTest.pause(50)
            SelfTest.check("y al pulsarlo otra vez pausa, sin empezar de nuevo", song != nil && model.nowPlaying?.id == song && model.nowPlaying?.isPlaying == false)
        }
        UIAutomation.open(.artist(id: "sin-foto", library: false))
        await SelfTest.pause(1000)
        SelfTest.shot("artista-sin-foto")
    }

    /// Centro del botón de reproducir de un artista con foto.
    private static let artistPlay = CGPoint(x: 767, y: 352)

    /// Devuelve los milisegundos que han pasado de verdad entre los dos clics.
    @discardableResult
    static func doubleClick(x: CGFloat, y: CGFloat, gap: Int) async -> Int {
        SelfTest.mouse(.leftMouseDown, x, y)
        await SelfTest.pause(20)
        SelfTest.mouse(.leftMouseUp, x, y)
        let first = ContinuousClock.now
        await SelfTest.pause(20)
        SelfTest.hover(x: x + 1, y: y)
        await SelfTest.pause(max(1, gap - 40))
        SelfTest.mouse(.leftMouseDown, x, y, count: 2)
        await SelfTest.pause(20)
        SelfTest.mouse(.leftMouseUp, x, y, count: 2)
        return Int((ContinuousClock.now - first) / .milliseconds(1))
    }
}
