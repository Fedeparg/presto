import AppKit
import PrestoUI

/// Filas de canción, página de álbum y página de artista. `PRESTO_SELFTEST_ONLY=pages`.
@MainActor
enum PagesSelfTest {
    /// Centro de una fila del álbum, contando desde 0, con la página arriba del todo.
    private static func rowY(_ index: Int) -> CGFloat { 371 + CGFloat(index) * 46 }

    static func run(source: PreviewSource) async {
        print("\nPáginas:")
        // Los resultados de Buscar, que va antes, cambian qué artistas de mentira son favoritos.
        PreviewSource.shared.library.marks.set(artist: "3", false)
        await doubleClicks(source: source)
        await favorites(source: source)
        await artistLink()
        await severalArtists()
        await highlights(source: source)
        await menu(source: source)
    }

    /// Solo el menú de las canciones y los enlaces de sus filas: `PRESTO_SELFTEST_ONLY=menu`.
    static func menu(source: PreviewSource) async {
        await moreButton(source: source)
        await rowLinks(source: source)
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
            SelfTest.click(x: 238 + 34 + 40, y: SelfTest.window.frame.maxY - title.frame.midY)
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
            SelfTest.check("\(name) (\(cells.count) canciones, \(seen) columnas)", columns == 1 ? cells.count == 2 && seen == 1 : seen >= columns && (cells.first?.frame.minX ?? 0) - SelfTest.window.frame.minX < 260)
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
        (find { ["AXButton", "AXHeading"].contains($0.role) }.filter { $0.label.isEmpty || $0.label.contains(PreviewData.artist(3)) } + star).forEach { print("    \(type(of: $0.object)) [\($0.role)] «\($0.label)»", $0.frame) }
        guard let star = star.first else { return SelfTest.check("la estrella del artista es un conmutador", false) }
        SelfTest.check("la estrella del artista es un conmutador apagado", star.value == "0")
        star.press()
        await SelfTest.pause(500)
        SelfTest.check("y al pulsarla queda encendido", marks.isFavorite(artist: "3") && find { $0.role == "AXCheckBox" }.first?.value == "1")
        SelfTest.shot("artista-favorito")
    }

    /// Centro de la estrella de una fila del álbum.
    private static let rowStarX: CGFloat = 279

    private static func favoriteAction(_ row: AccessibleElement) -> NSAccessibilityCustomAction? { row.actions.first { $0.name.localizedCaseInsensitiveContains("favorit") } }

    private static func find(_ matches: (AccessibleElement) -> Bool) -> [AccessibleElement] { AccessibleElement.find(in: SelfTest.window, matches) }

    private static func trackID(at index: Int) -> String {
        guard case .detail(_, let tracks, _) = PreviewSource.shared.cachedState(for: .album(id: "3", library: false))?.content else { return "" }
        return tracks[index].id
    }

    private static func artistPlayButton() async {
        let model = PreviewPlayer.shared.model
        let place = artistPlay
        print("  el botón grande está en \(Int(place.x)), \(Int(place.y))")
        SelfTest.click(x: place.x, y: place.y)
        await SelfTest.pause(50)
        SelfTest.check("el botón grande pone la emisora del artista", model.nowPlaying?.id == "ra.a-3" && model.nowPlaying?.isPlaying == true)
        await SelfTest.pause(900)
        SelfTest.shot("artista-sonando")
        await artistAccessibility()
        SelfTest.click(x: place.x, y: place.y)
        await SelfTest.pause(50)
        let play = find { $0.role == "AXButton" && $0.label.hasSuffix(" " + PreviewData.artist(3)) && !$0.label.contains(",") }
        play.forEach { print("    " + $0.description) }
        SelfTest.check("el botón grande dice a quién reproduce", play.contains { $0.frame.width == $0.frame.height })
        SelfTest.check("y con ella puesta, pausa", model.nowPlaying?.id == "ra.a-3" && model.nowPlaying?.isPlaying == false)
        // Ni las canciones de un álbum ni las sueltas llevan el identificador de lo que se pulsó.
        for (id, what) in [("con-album", "un álbum"), ("sin-emisora", "sus canciones")] {
            let route = Route.artist(id: id, library: false)
            UIAutomation.open(route)
            // Con el Mac cargado, un segundo no siempre bastaba para que llegara, y el clic caía en el esqueleto.
            for _ in 0..<50 where PreviewSource.shared.cachedState(for: route) == nil { await SelfTest.pause(100) }
            await SelfTest.pause(600)
            let place = artistPlay
            SelfTest.click(x: place.x, y: place.y)
            await SelfTest.pause(700)
            let song = model.nowPlaying?.id
            let state = "\(song ?? "nada"), \(model.nowPlaying?.isPlaying == true ? "sonando" : "en pausa"), \(model.queue.upcoming.count) detrás, en \(UIAutomation.currentRoute?.name ?? "-")"
            SelfTest.check("el botón grande con \(what) lo reproduce, con el resto en la cola (\(state))", model.nowPlaying?.isPlaying == true && model.nowPlaying?.isLive == false && model.queue.upcoming.count >= 9)
            SelfTest.click(x: place.x, y: place.y)
            await SelfTest.pause(50)
            SelfTest.check("y al pulsarlo otra vez pausa, sin empezar de nuevo", song != nil && model.nowPlaying?.id == song && model.nowPlaying?.isPlaying == false)
        }
        UIAutomation.open(.artist(id: "sin-foto", library: false))
        await SelfTest.pause(1000)
        SelfTest.shot("artista-sin-foto")
    }

    /// Centro del botón de reproducir de un artista: el redondo más grande. Buscado y no apuntado, que la foto
    /// cambia de alto con la ventana.
    private static var artistPlay: CGPoint {
        AccessibleElement.enable()
        let round = find { $0.role == "AXButton" && $0.frame.width == $0.frame.height && $0.frame.width > 40 }
        return round.max { $0.frame.width < $1.frame.width }.map(center) ?? .zero
    }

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

    // MARK: «…»

    /// El menú de una fila (el de la cápsula es más ancho). Como a todo menú con texto, el sistema le pone el nombre en el título.
    private static func moreButtons() -> [AccessibleElement] { find { $0.role == "AXMenuButton" && ["More", "Más"].contains($0.title) && $0.frame.width < 28 } }

    private static func moreButton(source: PreviewSource) async {
        AccessibleElement.enable()
        for (name, route) in [("álbum", Route.album(id: "3", library: false)), ("canciones", .librarySongs), ("playlist", .playlist(id: "2", library: true))] {
            NSApp.appearance = NSAppearance(named: name == "canciones" ? .aqua : .darkAqua)
            UIAutomation.open(route)
            await SelfTest.pause(1500)
            let rows = find { $0.role == "AXButton" && $0.label.contains(", ") && $0.actions.count > 1 && $0.frame.width > 500 }.sorted { $0.frame.maxY > $1.frame.maxY }
            guard rows.count > 4 else { SelfTest.check("\(name): hay filas", false); continue }
            // Con la app delante, el ratón de verdad puede estar encima de otra fila.
            let others = moreButtons().filter { !rows[2].frame.contains($0.frame) }.count
            if !NSApp.isActive { SelfTest.check("\(name): sin ratón ni selección no hay «…»", others == 0) }
            let pictures = SelfTest.poorPictures, still = await strip(of: rows[2])
            let row = center(rows[2])
            guard await SelfTest.pointing(at: row, away: CGPoint(x: 700, y: 20), isNoticed: { !moreButtons().filter { rows[2].frame.contains($0.frame) }.isEmpty }) else {
                SelfTest.skip("\(name): el «…» al pasar el ratón", "el puntero está escondido porque se está tecleando en otra app")
                continue
            }
            // Canciones dibuja sus filas de cuatro en cuatro.
            let drawing = route == .librarySongs ? "SongDrawing" : "TrackRowContent", repaints = BodyCount.counts[drawing] ?? 0
            if BodyCount.isEnabled { SelfTest.check("\(name): pasar el ratón repinta solo su fila (\(repaints))", repaints == 1 || others > 0 && repaints == 2) }
            SelfTest.shot("mas-\(name)")
            let shown = moreButtons().filter { rows[2].frame.contains($0.frame) }
            SelfTest.check("\(name): con el ratón encima sale en su fila", shown.count == 1 && moreButtons().count <= 1 + others)
            let now = await strip(of: rows[2])
            SelfTest.checkPictures("\(name): la duración no se mueve", since: pictures, still != nil && now == still)
            BodyCount.reset()
            await SelfTest.pause(1500)
            if BodyCount.isEnabled { SelfTest.check("\(name): quieto encima no se repinta nada", BodyCount.counts[drawing] == nil && BodyCount.counts["TrackMoreButton"] == nil) }
            if BodyCount.isEnabled { SelfTest.check("\(name): el menú no se prepara hasta que se abre", BodyCount.counts["LibraryMenuItems"] == nil) }
            let hidden = contextMenu(at: row).map(outline)
            print("    " + (hidden ?? ["sin menú"]).joined(separator: " | "))
            SelfTest.check("\(name): el menú del clic derecho lleva símbolo donde Música", hidden.map { $0.count > 5 && hasMusicSymbols($0) } == true)
            guard let button = shown.first else { continue }
            // Con los menús del sistema hace falta la app delante.
            if NSApp.isActive { await menus(name, rows: rows, button: button, source: source) }
            SelfTest.point(x: 700, y: 20)
            await SelfTest.pause(500)
        }
    }

    /// Los píxeles de la duración de una fila, sin su «…», que está a la derecha y con el ratón encima es otra vista.
    private static func strip(of row: AccessibleElement) async -> Data? {
        guard let image = await SelfTest.picture() else { return nil }
        let scale = CGFloat(image.width) / SelfTest.window.frame.width, middle = center(row)
        // En Canciones, debajo de su título; en las demás, junto al final.
        let time = find { ["Sort By Time", "Ordenar por Duración"].contains($0.label) && $0.frame.height < 30 }.first { _ in row.frame.height < 30 }
        let right = (time.map { $0.frame.maxX + 52 } ?? row.frame.maxX) - SelfTest.window.frame.minX
        guard let part = image.cropping(to: CGRect(x: (right - 108) * scale, y: (middle.y - 10) * scale, width: 52 * scale, height: 20 * scale)) else { return nil }
        return NSBitmapImageRep(cgImage: part).representation(using: .png, properties: [:])
    }

    /// El menú de un clic derecho, sin enseñarlo.
    static func contextMenu(at point: CGPoint) -> NSMenu? {
        guard let content = SelfTest.window.contentView, let event = NSEvent.mouseEvent(
            with: .rightMouseDown, location: CGPoint(x: point.x, y: content.bounds.height - point.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: SelfTest.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ) else { return nil }
        var view = content.hitTest(event.locationInWindow)
        while let current = view {
            if let menu = current.menu(for: event), menu.items.count > 1 {
                menu.update()
                return menu
            }
            view = current.superview
        }
        return nil
    }

    /// Lo que ofrece un menú, con sus submenús y lo que está desactivado o marcado.
    static func outline(_ menu: NSMenu) -> [String] {
        menu.items.flatMap { item in
            [item.isSeparatorItem ? "—" : "\(item.image == nil ? "(sin símbolo) " : "")\(item.title)\(item.isEnabled ? "" : " (no)")\(item.state == .on ? " ✓" : "")"] + (item.submenu.map { outline($0).map { "  " + $0 } } ?? [])
        }
    }

    /// Solo lo que suena y compartir: en el menú, sin contar los submenús, y sin separadores de más.
    static func hasMusicSymbols(_ outline: [String]) -> Bool {
        let lines = outline.filter { !$0.hasPrefix("  ") }, withSymbol = ["Play", "Shuffle", "Add to Queue", "Create Station", "Share", "Reproducir", "Aleatorio", "Añadir a la cola", "Crear emisora", "Compartir"]
        guard lines.first != "—", lines.last != "—", !zip(lines, lines.dropFirst()).contains(where: { $0 == "—" && $1 == "—" }) else { return false }
        return lines.allSatisfy { line in line == "—" || line.hasPrefix("(sin símbolo)") != withSymbol.contains { line.hasPrefix($0) } }
    }

    private static func opened(_ name: String, _ body: () -> Void) async -> [String]? {
        let watcher = MenuWatcher()
        watcher.name = name
        NotificationCenter.default.addObserver(watcher, selector: #selector(MenuWatcher.began), name: NSMenu.didBeginTrackingNotification, object: nil)
        body()
        await SelfTest.pause(900)
        NotificationCenter.default.removeObserver(watcher)
        return watcher.outline
    }

    @MainActor private final class MenuWatcher: NSObject {
        var outline: [String]?
        var name = ""
        @objc func began(_ note: Notification) {
            guard outline == nil, let menu = note.object as? NSMenu else { return }
            outline = PagesSelfTest.outline(menu)
            // Escape, como lo cerraría el usuario.
            perform(#selector(close), with: menu, afterDelay: 0.25, inModes: [.eventTracking, .common])
        }

        @objc private func close(_ menu: NSMenu) {
            if let folder = ProcessInfo.processInfo.environment["PRESTO_SELFTEST_SHOTS"] {
                for window in NSApp.windows where window.isVisible && window !== SelfTest.window && window.frame.height > 60 {
                    try? WindowSnapshot.png(of: window).write(to: URL(filePath: folder).appending(path: "menu-\(name)-\(window.windowNumber).png"))
                }
            }
            menu.cancelTracking()
        }
    }

    private static func menus(_ name: String, rows: [AccessibleElement], button: AccessibleElement, source: PreviewSource) async {
        let played = source.played.count, orders = source.library.commands.count, selected = rows.map(\.isSelected)
        let spot = center(button), row = center(rows[2])
        let byButton = await opened(name) { SelfTest.click(x: spot.x, y: spot.y) }
        SelfTest.check("\(name): «…» abre el menú (\(byButton?.count ?? 0) entradas)", (byButton?.count ?? 0) > 2)
        // Un clic en la fila justo después no completa un doble clic con el de «…».
        let after = find { $0.role == "AXButton" && $0.label.contains(", ") && $0.actions.count > 1 && $0.frame.width > 500 }.sorted { $0.frame.maxY > $1.frame.maxY }
        SelfTest.check("\(name): y no reproduce, ni elige la fila, ni da ninguna orden", source.played.count == played && source.library.commands.count == orders && after.map(\.isSelected) == selected)
        let byRight = await opened(name) { SelfTest.mouse(.rightMouseDown, row.x, row.y); SelfTest.mouse(.rightMouseUp, row.x, row.y) }
        print("    " + (byRight ?? ["no se abre"]).joined(separator: " | "))
        SelfTest.check("\(name): llevan símbolo las que lo llevan en Música", byRight.map(hasMusicSymbols) == true)
        SelfTest.check("\(name): es el mismo menú que con el clic derecho", byButton != nil && byButton == byRight)
        // Una que no se puede reproducir también lo tiene, con las órdenes de reproducir apagadas.
        if name == "álbum" {
            let last = center(rows[4])
            SelfTest.point(x: last.x, y: last.y)
            await SelfTest.pause(500)
            guard let other = moreButtons().first(where: { rows[4].frame.contains($0.frame) }) else { return SelfTest.check("la no disponible tiene «…»", false) }
            let place = center(other)
            let button = await opened(name) { SelfTest.click(x: place.x, y: place.y) }
            let right = await opened(name) { SelfTest.mouse(.rightMouseDown, last.x, last.y); SelfTest.mouse(.rightMouseUp, last.x, last.y) }
            SelfTest.check("no disponible: el mismo menú, y nada de reproducir (\(button?.first ?? "-"))", button != nil && button == right && button?.contains { ["Play", "Reproducir"].contains($0) } == false)
        }
    }

    /// El artista de una fila: con el ratón encima lleva a su página, y ni elige la fila ni la reproduce.
    private static func rowLinks(source: PreviewSource) async {
        // En Canciones no: un clic en el artista elige la fila, y se va desde el menú.
        for (name, route) in [("playlist", Route.playlist(id: "2", library: true))] {
            UIAutomation.open(route)
            await SelfTest.pause(1500)
            let rows = find { $0.role == "AXButton" && $0.label.contains(", ") && $0.actions.count > 1 && $0.frame.width > 500 }.sorted { $0.frame.maxY > $1.frame.maxY }
            guard rows.count > 4, case let tracks = tracks(on: route, source: source), let track = tracks.dropFirst(2).first, rows[2].label.hasPrefix(track.title) else { SelfTest.check("\(name): hay filas", false); continue }
            let y = center(rows[2]).y, played = source.played.count
            var opened = false
            // La columna no está en el mismo sitio en todas las listas: se busca de izquierda a derecha.
            for x in stride(from: rows[2].frame.minX - SelfTest.window.frame.minX + 60, to: rows[2].frame.maxX - SelfTest.window.frame.minX - 130, by: 30) where !opened {
                SelfTest.point(x: x, y: y)
                await SelfTest.pause(120)
                SelfTest.click(x: x, y: y)
                await SelfTest.pause(700)
                opened = UIAutomation.currentRoute != route
            }
            SelfTest.check("\(name): pulsar el artista o el álbum de una fila abre su página (\(UIAutomation.currentRoute.map { "\($0)" } ?? "-"))", opened && ([track.albumRoute] + track.artists.map(\.route)).contains(UIAutomation.currentRoute))
            SelfTest.check("\(name): y no reproduce nada", source.played.count == played)
        }
    }

    private static func tracks(on route: Route, source: PreviewSource) -> [TrackRow] {
        switch source.cachedState(for: route)?.content {
        case .tracks(_, let rows), .detail(_, let rows, _): rows
        default: []
        }
    }
}
