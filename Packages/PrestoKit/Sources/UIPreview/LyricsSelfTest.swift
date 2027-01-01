import AppKit
import Lyrics
import Metrics
import PrestoUI

/// Parte de la prueba automática dedicada a la letra: panel, salto al pulsar, scroll a mano,
/// cambios de canción, memoria y procesador. Ventana de 1326 × 826.
@MainActor
enum LyricsSelfTest {
    private static var player: PreviewPlayer { .shared }
    private static var model: PlayerBarModel { PreviewPlayer.shared.model }
    private static var now: NowPlaying? { model.nowPlaying }

    /// El botón de la letra, que con el panel abierto se aparta con la barra.
    private static var button: CGPoint { CGPoint(x: PlayerSelfTest.Bar.lyrics, y: PlayerSelfTest.Bar.y) }
    /// El botón de ampliar, con el ratón sobre el panel.
    private static let expand = CGPoint(x: 1304, y: 73)
    private static let pageViews = ["PageView", "DetailPage", "TrackRowView", "TrackRowContent", "TrackLeadingCell"]

    /// Las letras que ya se habían pedido al empezar.
    private static var asked = 0

    static func run() async {
        await prepared {
            await panel()
            await follow()
            await songs()
            await sweep()
            await cost()
            await memory()
            await fullScreen()
        }
    }

    /// Solo la pantalla completa.
    static func runFullScreen() async { await prepared { await fullScreen() } }

    private static func prepared(_ body: () async -> Void) async {
        print("\nLetra:")
        UIAutomation.isWindowVisible = true
        player.lyrics.forced = nil
        // La parte del reproductor también abre el panel.
        player.lyrics.forget()
        // Otra parte de la autoprueba puede haber abierto ya alguna letra.
        asked = player.lyrics.requests.count
        UIAutomation.disablesAnimations = true
        // Los clics van a puntos fijos, que son los del texto al 100 %. Se pone aquí y no con el argumento
        // `-textSizePercent 100`, que manda sobre los cambios y rompería las pruebas del tamaño del texto.
        let textSize = UIAutomation.textSize
        UIAutomation.textSize = 100
        defer {
            UIAutomation.disablesAnimations = false
            UIAutomation.textSize = textSize
        }
        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(900)
        // Play del álbum: empieza por la primera, con letra por sílabas.
        SelfTest.click(x: 693, y: 304)
        await SelfTest.pause(900)
        SelfTest.check("con la letra cerrada no se pide ninguna", player.lyrics.requests.count == asked && model.lyrics.entryID == nil)
        await body()
        UIAutomation.isWindowVisible = false
    }

    /// Por dónde va el corte, mirándolo cada 10 ms.
    private static func watchCuts(during milliseconds: Int) async -> [Double] {
        let end = ContinuousClock.now + .milliseconds(milliseconds)
        var cuts: [Double] = []
        while ContinuousClock.now < end {
            if let cut = LyricsDrawing.cuts.last { cuts.append(cut) }
            await SelfTest.pause(10)
        }
        return cuts
    }

    /// Nada evaluado, salvo la lista de la canción anterior, que se vacía unos segundos después.
    private static var isOnlyEmptying: Bool { BodyCount.counts.keys.allSatisfy { $0 == "LyricsContent" } }

    private static func panel() async {
        let mark = SelfTest.metricsMark
        BodyCount.reset()
        SelfTest.click(x: button.x, y: button.y)
        await SelfTest.pause(600)
        SelfTest.check("el botón abre la letra", UIAutomation.isLyricsVisible && lines != nil)
        SelfTest.check("abrirla no vuelve a cargar la página", !SelfTest.hasPainted(since: mark))
        SelfTest.checkFewBodies("DetailPage", atMost: 0, "abrir la letra no repinta la página")
        report("abrir la letra (sin caché)")
        print("  abrir la letra sin caché (150 ms de «red» incluidos): \(format(times("lyrics.paint").last ?? -1)) ms")
        SelfTest.shot("letra")

        SelfTest.click(x: button.x, y: button.y)
        await SelfTest.pause(300)
        SelfTest.check("el mismo botón la cierra y la suelta", !UIAutomation.isLyricsVisible && model.lyrics.entryID == nil)
        var opened: [Double] = []
        for _ in 0..<10 {
            UIAutomation.toggleLyrics()
            await SelfTest.pause(150)
            opened.append(times("lyrics.paint").last ?? -1)
            UIAutomation.toggleLyrics()
            await SelfTest.pause(120)
        }
        print("  abrir la letra en caché, hasta pintada: mediana \(format(opened.sorted()[5])) ms, máximo \(format(opened.max()!)) ms")
        SelfTest.check("de la caché no se vuelve a pedir (\(player.lyrics.requests.dropFirst(asked)))", player.lyrics.requests.count == asked + 1)

        SelfTest.click(x: button.x, y: button.y)
        await SelfTest.pause(400)
        SelfTest.click(x: PlayerSelfTest.Bar.queue, y: PlayerSelfTest.Bar.y)
        await SelfTest.pause(400)
        SelfTest.check("abrir la cola cierra la letra", UIAutomation.isQueueVisible && !UIAutomation.isLyricsVisible)
        SelfTest.click(x: button.x, y: button.y)
        await SelfTest.pause(600)
        SelfTest.check("y abrir la letra cierra la cola", UIAutomation.isLyricsVisible && !UIAutomation.isQueueVisible)
    }

    private static func follow() async {
        guard let scroll else { return SelfTest.check("se encuentra la lista de la letra", false) }
        model.actions.seek?(0)
        seek(to: 20)
        await SelfTest.pause(900)
        let atTwenty = scroll.contentView.bounds.minY
        seek(to: 60)
        await SelfTest.pause(900)
        SelfTest.check("el scroll sigue a la canción (\(Int(atTwenty)) → \(Int(scroll.contentView.bounds.minY)))", scroll.contentView.bounds.minY > atTwenty + 100)
        SelfTest.shot("letra-siguiendo")

        // Pulsar una línea por debajo de la que suena.
        let before = now?.elapsed(at: .now) ?? 0
        let seeks = player.log.filter { $0.hasPrefix("seek") }.count
        SelfTest.click(x: 1180, y: 420)
        await SelfTest.pause(700)
        let position = now?.elapsed(at: .now) ?? 0
        let starts = lines?.map { Double($0.start) / 1000 } ?? []
        SelfTest.check(
            "pulsar una línea salta a su principio (\(format(before)) → \(format(position)) s)",
            player.log.filter { $0.hasPrefix("seek") }.count == seeks + 1 && position > before && starts.contains { position - $0 >= 0 && position - $0 < 1.2 }
        )

        let following = scroll.contentView.bounds.minY
        await wheel(scroll, delta: 600)
        var last = scroll.contentView.bounds.minY
        // Hasta que se para del todo.
        while true {
            await SelfTest.pause(100)
            if scroll.contentView.bounds.minY == last { break }
            last = scroll.contentView.bounds.minY
        }
        let stopped = Date.now, moved = last
        SelfTest.check("la rueda mueve la lista (\(Int(following)) → \(Int(moved)))", moved > following + 300)
        let pictures = SelfTest.poorPictures, sharp = await sharpness("letra-desplazada")
        while abs(scroll.contentView.bounds.minY - moved) < 2, Date.now.timeIntervalSince(stopped) < 12 {
            // Si algo tapa la ventana, la letra se para, y hace bien: no es lo que se prueba.
            if !UIAutomation.isWindowVisible {
                print("  (la ventana ha quedado tapada a los \(format(Date.now.timeIntervalSince(stopped))) s)")
                UIAutomation.isWindowVisible = true
            }
            await SelfTest.pause(10)
        }
        let quiet = Date.now.timeIntervalSince(stopped), song = now?.elapsed(at: .now) ?? 0
        let late = starts.map { song - $0 }.filter { $0 > -0.05 }.min() ?? 99
        SelfTest.check("quieta dos segundos, vuelve al cambiar de línea y no antes (a los \(format(quiet)) s, \(Int(late * 1000)) ms después de empezar una)", quiet >= 1.95 && quiet < 12 && late < 0.3)
        await SelfTest.pause(600)
        SelfTest.check("vuelve adonde se canta (\(Int(scroll.contentView.bounds.minY)))", scroll.contentView.bounds.minY < moved - 100)
        let soft = await sharpness("letra-de-vuelta")
        // En el panel no se desenfoca, como en Música.
        SelfTest.checkPictures("lo lejano, igual de nítido al desplazar que al volver (\(percent(sharp)) y \(percent(soft)))", since: pictures, abs(sharp - soft) < 0.15)
        await movement("en el panel")
    }

    /// Cómo se mueve la letra al cambiar de línea, leyendo su posición a cada rato: arranca deprisa,
    /// frena despacio y no retrocede ni salta.
    private static func movement(_ place: String) async {
        guard !ScreenLock.isLocked, let scroll, let lines, lines.count > 12 else { return SelfTest.skip("el movimiento de la letra \(place)", "pantalla bloqueada o sin líneas suficientes") }
        UIAutomation.disablesAnimations = false
        defer { UIAutomation.disablesAnimations = true }
        // Sin contar las que van tras una pausa instrumental: ahí se cambia antes.
        guard let next = lines.indices.dropFirst(8).first(where: { lines[$0].start - lines[$0 - 1].end < 1000 && lines[$0].start - lines[$0 - 1].start > 1200 }) else { return }
        let change = Double(lines[next].start) / 1000
        seek(to: change - 1.3)
        await SelfTest.pause(1100)
        // Lo que se ve, leído de las capas: la lista va de golpe y el contenido hace el recorrido.
        let texts = visibleTexts(scroll)
        guard let upper = texts.first, let lower = texts.last, texts.count > 4 else { return SelfTest.check("se encuentran las líneas \(place)", false) }
        // Lo que se corre es la fila, no el texto: se mide desde la lista.
        func height(_ layer: CALayer) -> Double {
            guard let list = scroll.documentView?.layer, let shown = layer.presentation() else { return 0 }
            return shown.convert(shown.bounds, to: list.presentation() ?? list).minY - scroll.contentView.bounds.minY
        }
        var path: [(time: Double, upper: Double, lower: Double)] = []
        let start = Date.now
        while Date.now.timeIntervalSince(start) < 1.6 {
            let point = (time: Date.now.timeIntervalSince(start), upper: height(upper), lower: height(lower))
            if point.upper != path.last?.upper || point.lower != path.last?.lower { path.append(point) }
            await SelfTest.pause(4)
        }
        guard upper.superlayer != nil, lower.superlayer != nil, path.count > 2, path.first!.upper - path.last!.upper > 20 else { return SelfTest.check("la letra se mueve \(place)", false) }
        let distance = path.first!.upper - path.last!.upper, began = path.first { path.first!.upper - $0.upper > 1 }!.time
        /// Cuándo ha hecho una línea esa parte del recorrido.
        func reached(_ part: Double, _ line: KeyPath<(time: Double, upper: Double, lower: Double), Double>) -> Double {
            path.first { path.first![keyPath: line] - $0[keyPath: line] >= distance * part }.map { $0.time - began } ?? .infinity
        }
        let steps = zip(path, path.dropFirst()).flatMap { [$0.upper - $1.upper, $0.lower - $1.lower] }
        let half = reached(0.5, \.upper), most = reached(0.9, \.upper), whole = reached(0.99, \.upper), late = reached(0.5, \.lower) - half
        // «Delante» solo vale si la app está activa: lanzada como ejecutable suelto, no llega a estarlo.
        print("  recorrido \(place) (app \(NSApp.isActive && SelfTest.window.isKeyWindow ? "activa" : "en segundo plano")): \(Int(distance)) puntos en \(path.count) pasos; la mitad a los \(Int(half * 1000)) ms, el 90 % a los \(Int(most * 1000)) ms y el 99 % a los \(Int(whole * 1000)) ms; entre \(format(steps.min()!)) y \(format(steps.max()!)) puntos por paso; la línea de más abajo, \(Int(late * 1000)) ms por detrás")
        SelfTest.check("la letra pasa de línea sin saltar ni retroceder \(place)", path.count > 15 && steps.min()! > -2 && steps.max()! < distance / 3)
        SelfTest.check("arranca deprisa y frena despacio \(place)", half < whole * 0.4)
        SelfTest.check("las de abajo salen después \(place)", late > 0.03 && late < 0.5)

        // Atrás a mitad del paso, y adelante a mitad de la vuelta: SwiftUI perdía el segundo desplazamiento.
        let after = scroll.contentView.bounds.minY
        seek(to: change - 1.3)
        await SelfTest.pause(1200)
        let before = scroll.contentView.bounds.minY
        var ends: [Double] = []
        for time in [change + 0.01, change - 1.3, change + 0.01] {
            seek(to: time)
            await SelfTest.pause(120)
            if time < change { ends.append(scroll.contentView.bounds.minY) }
        }
        await SelfTest.pause(1000)
        ends.append(scroll.contentView.bounds.minY)
        SelfTest.check("con saltos encadenados acaba en su sitio \(place) (\(ends.map { Int($0) }))", after > before && ends == [before, after])

        // Para mirarlo. Una captura por pasada: hacerla ocupa el hilo principal y para la animación.
        for delay in [0, 40, 80, 120, 180, 250, 350, 500, 800] {
            let moment = change + Double(delay) / 1000
            seek(to: change - 1.3)
            while (now?.elapsed(at: .now) ?? .infinity) < moment { await SelfTest.pause(2) }
            guard let data = try? WindowSnapshot.png(of: SelfTest.window) else { continue }
            SelfTest.save(data, as: "movimiento-\(place.replacing(" ", with: "-"))-\(delay)")
        }
    }

    /// Las capas de texto que se ven enteras, de arriba abajo.
    private static func visibleTexts(_ scroll: NSScrollView) -> [CALayer] {
        guard let list = scroll.documentView?.layer else { return [] }
        func frame(_ layer: CALayer) -> CGRect { layer.convert(layer.bounds, to: list) }
        func texts(_ layer: CALayer) -> [CALayer] { (layer.sublayers ?? []).flatMap { (String(describing: type(of: $0)) == "CGDrawingLayer" ? [$0] : []) + texts($0) } }
        return texts(list).filter { frame($0).height > 15 && scroll.contentView.bounds.contains(frame($0)) }.sorted { frame($0).minY < frame($1).minY }
    }

    /// Lo marcados que están los bordes de las letras en la parte de abajo de la lista, de 0 a 1.
    private static func sharpness(_ name: String) async -> Double {
        guard let image = await SelfTest.picture(saving: name) else { return -1 }
        let scale = CGFloat(image.width) / SelfTest.window.frame.width, width = scroll?.frame.width ?? 270
        guard let (pixels, columns) = gray(image, in: CGRect(x: CGFloat(image.width) - (width - 20) * scale, y: 480 * scale, width: (width - 40) * scale, height: 200 * scale)) else { return -1 }
        let range = Double(pixels.max()!) - Double(pixels.min()!)
        // El borde más brusco de cada fila, de media en las que tienen texto.
        let edges = stride(from: 0, to: pixels.count, by: columns).map { row in
            (row + 1..<row + columns).reduce(0) { max($0, abs(Int(pixels[$1]) - Int(pixels[$1 - 1]))) }
        }.filter { Double($0) > range * 0.05 }
        return edges.isEmpty ? 0 : Double(edges.reduce(0, +)) / Double(edges.count) / range
    }

    private static func gray(_ image: CGImage, in area: CGRect) -> (pixels: [UInt8], columns: Int)? {
        guard let crop = image.cropping(to: area) else { return nil }
        var pixels = [UInt8](repeating: 0, count: crop.width * crop.height)
        pixels.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: crop.width, height: crop.height, bitsPerComponent: 8, bytesPerRow: crop.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        }
        return (pixels, crop.width)
    }

    private static func songs() async {
        let mark = SelfTest.metricsMark
        BodyCount.reset()
        model.actions.next?()
        await SelfTest.pause(900)
        SelfTest.check("cambiar de canción pide la nueva", player.lyrics.requests.last == "track-43" && model.lyrics.entryID == now?.id && lines != nil)
        SelfTest.check("sin repintar la página", !SelfTest.hasPainted(since: mark) && ["PageView", "DetailPage", "TrackRowView", "TrackRowContent"].allSatisfy { BodyCount.counts[$0] == nil })
        report("cambiar de canción con la letra abierta")
        SelfTest.shot("letra-por-linea")

        model.actions.next?()
        await SelfTest.pause(900)
        SelfTest.check("letra estática", state == "static")
        SelfTest.shot("letra-estatica")
        player.lyrics.forced = PreviewLyrics.Kind.none
        model.actions.next?()
        await SelfTest.pause(900)
        SelfTest.check("canción sin letra (\(now?.trackIDs.first ?? "-"): \(state))", state == "unavailable")
        SelfTest.shot("letra-sin-letra")

        player.lyrics.forced = .fail
        model.actions.next?()
        await SelfTest.pause(900)
        SelfTest.check("error", state == "failed")
        SelfTest.shot("letra-error")
        player.lyrics.forced = .word
        model.actions.showLyrics?()
        await SelfTest.pause(600)
        SelfTest.check("y reintentar la carga", state == "word")
    }

    // MARK: Relleno

    /// El color de «ya cantado» avanza por dentro de las palabras, se para en pausa y salta con la
    /// canción. Con la pantalla bloqueada las animaciones no avanzan: no se puede probar.
    private static func sweep() async {
        guard !ScreenLock.isLocked else { return SelfTest.skip("el relleno de la letra", "pantalla bloqueada: las animaciones no avanzan") }
        player.lyrics.forced = .cases
        model.actions.next?()
        await SelfTest.pause(900)
        guard state == "word", lines?.count == PreviewLyrics.Case.allCases.count else { return SelfTest.check("se carga la letra con los casos del relleno", false) }

        // Una sílaba de 3,2 s en medio de una palabra: todas las capturas caen dentro de ella.
        await play(.uneven, from: 500)
        BodyCount.reset()
        let pictures = SelfTest.poorPictures
        let burst = await burst("relleno", count: 8, every: 100)
        let bodies = BodyCount.counts
        await play(.uneven, from: 500)
        let cuts = await watchCuts(during: 800)
        SelfTest.checkPictures("el relleno avanza sin retroceder (\(burst))", since: pictures, zip(burst, burst.dropFirst()).allSatisfy { $0 < $1 })
        SelfTest.check(
            "y por dentro de la palabra (del \(percent(cuts.first)) al \(percent(cuts.last)), \(cuts.count) pasos)",
            cuts.count > 20 && zip(cuts, cuts.dropFirst()).allSatisfy { $0 <= $1 } && zip(cuts, cuts.dropFirst()).allSatisfy { $1 - $0 < 0.1 }
        )
        SelfTest.check("sin evaluar ninguna vista (\(bodies))", bodies.keys.allSatisfy { $0 == "PlaybackLine" })

        // Pausa a media sílaba.
        await play(.uneven, from: 700)
        model.actions.togglePlayPause?()
        await SelfTest.pause(300)
        BodyCount.reset()
        let paused = await brightness("relleno-pausa-1")
        await SelfTest.pause(1500)
        let later = await brightness("relleno-pausa-2")
        // El panel es translúcido: si cambia lo de detrás, algún borde cruza el umbral con el que se cuenta.
        SelfTest.checkPictures("en pausa no cambia el texto (\(paused) y \(later))", since: pictures, abs(paused - later) <= 5)
        SelfTest.check("en pausa no se mueve ni se pinta nada (\(BodyCount.counts))", !LyricsDrawing.isMoving && isOnlyEmptying)
        model.actions.togglePlayPause?()
        await SelfTest.pause(60)
        let resumed = await brightness("relleno-reanudado")
        await SelfTest.pause(600)
        let ahead = await brightness(nil)
        SelfTest.checkPictures("al reanudar sigue desde ahí (\(later) → \(resumed) → \(ahead))", since: pictures, resumed >= later && resumed < burst.last! && ahead > resumed)

        // Saltos dentro de la misma línea, adelante y atrás.
        seek(to: seconds(.uneven, 3000))
        await SelfTest.pause(150)
        let forward = LyricsDrawing.cuts.last ?? 0
        seek(to: seconds(.uneven, 500))
        await SelfTest.pause(50)
        let back = await watchCuts(during: 150)
        // Sin barrido hacia atrás: todos los fotogramas de después caen ya en el sitio nuevo.
        SelfTest.check("un salto recoloca el corte de golpe (\(percent(forward)) y \(percent(back.first)))", !back.isEmpty && back.allSatisfy { $0 < forward - 0.08 })

        // Cada caso, para mirarlo.
        for (item, offsets) in [(PreviewLyrics.Case.long, [1500, 3400, 5000]), (.rightToLeft, [400, 1200, 2200]), (.background, [1300, 2000]), (.second, [600]), (.noSpaces, [1100, 3000]), (.noSyllables, [800])] {
            for offset in offsets {
                await play(item, from: offset)
                _ = await brightness("relleno-\(item)-\(offset)")
            }
        }
        player.lyrics.forced = .word
        model.actions.next?()
        await SelfTest.pause(900)
    }

    /// El mismo relleno con la letra grande, y lo que lee VoiceOver mientras tanto.
    private static func fullScreenSweep() async {
        guard !ScreenLock.isLocked else { return SelfTest.skip("el relleno de la letra a pantalla completa", "pantalla bloqueada: las animaciones no avanzan") }
        player.lyrics.forced = .cases
        model.actions.next?()
        await SelfTest.pause(900)
        await play(.uneven, from: 500)
        let pictures = SelfTest.poorPictures
        let burst = await burst("relleno-completa", count: 5, every: 200)
        SelfTest.checkPictures("a pantalla completa también avanza (\(burst))", since: pictures, zip(burst, burst.dropFirst()).allSatisfy { $0 < $1 })
        await play(.long, from: 3400)
        _ = await brightness("relleno-completa-larga")
        // Al final: pedir el árbol de accesibilidad encarece todo lo que venga después.
        await play(.background, from: 1300)
        func labels() -> [String] { SelfTest.accessibleElements().map(\.label).filter { $0.contains("delante") || $0.contains("detrás") } }
        let first = labels()
        await SelfTest.pause(400)
        let second = labels()
        SelfTest.check("VoiceOver lee la línea entera, y no cambia al rellenarse (\(first))", first == ["voz de delante, (voz detrás)"] && second == first)
        player.lyrics.forced = .word
        model.actions.next?()
        await SelfTest.pause(900)
    }

    /// Traducción y pronunciación: al encenderlas la línea que suena no se va de su sitio, y en pausa no gastan.
    private static func extras() async {
        let forced = player.lyrics.forced, keys = ["lyrics.translation", "lyrics.pronunciation"], defaults = UserDefaults.standard
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            zip(keys, saved).forEach { defaults.set($1, forKey: $0) }
            player.lyrics.forced = forced
        }
        keys.forEach { defaults.set(false, forKey: $0) }
        player.lyrics.forced = .foreign
        model.actions.showLyrics?()
        await SelfTest.pause(700)
        func lineHeights() -> [CGFloat] { SelfTest.accessibleElements().filter { $0.label.contains("いち") && $0.frame.height > 20 }.map(\.frame.height) }
        /// El punto de la línea que va siempre a la misma altura: a tres décimas de su principio.
        func current() -> CGFloat? {
            guard let lines, let position = now?.elapsed(at: .now), let line = lines.last(where: { Double($0.start) / 1000 <= position }) else { return nil }
            return SelfTest.accessibleElements().first { $0.label.hasPrefix(line.text) && $0.frame.minY > 0 && $0.frame.minY < 700 }.map { $0.frame.minY + $0.frame.height * 0.3 }
        }
        seek(to: 60.5)
        if now?.isPlaying == true { model.actions.togglePlayPause?() }
        await SelfTest.pause(900)
        let plain = lineHeights().max() ?? 0, before = current()
        keys.forEach { defaults.set(true, forKey: $0) }
        await SelfTest.pause(900)
        let whole = lineHeights().max() ?? 0, after = current()
        SelfTest.check("traducción y pronunciación salen debajo de cada línea (\(Int(plain)) → \(Int(whole)) puntos)", plain > 0 && whole > plain + 30)
        SelfTest.check("y la que suena sigue en su sitio (\(before.map { "\(Int($0))" } ?? "-") → \(after.map { "\(Int($0))" } ?? "-"))", before != nil && after != nil && abs(before! - after!) < 4)
        SelfTest.shot("pantalla-completa-traducida")
        BodyCount.reset()
        print("  procesador traducida, en pausa: \(await processor(during: 5))")
        if BodyCount.isEnabled { SelfTest.check("en pausa tampoco se repinta nada \(BodyCount.counts)", isOnlyEmptying && !LyricsDrawing.isMoving) }
        model.actions.togglePlayPause?()
        await SelfTest.pause(500)
        print("  procesador traducida: \(await processor(during: 10))")
        keys.forEach { defaults.set(false, forKey: $0) }
        await SelfTest.pause(500)
        print("  procesador, la misma sin traducir: \(await processor(during: 10))")
        player.lyrics.forced = forced
        model.actions.showLyrics?()
        await SelfTest.pause(500)
    }

    private static func seconds(_ item: PreviewLyrics.Case, _ offset: Int) -> TimeInterval { Double(PreviewLyrics.caseStarts[item]! + offset) / 1000 }

    /// Pone la canción en un caso y espera a que la lista llegue: la captura cae `settle` después.
    private static func play(_ item: PreviewLyrics.Case, from offset: Int) async {
        let settle = 250
        if now?.isPlaying == false { model.actions.togglePlayPause?() }
        seek(to: seconds(item, max(0, offset - settle)))
        await SelfTest.pause(settle)
    }

    private static func burst(_ name: String, count: Int, every milliseconds: Int) async -> [Int] {
        var result: [Int] = []
        for index in 1...count {
            result.append(await brightness("\(name)-\(index)"))
            if index < count { await SelfTest.pause(milliseconds) }
        }
        return result
    }

    /// Cuántos píxeles de la mitad de la letra se ven a plena intensidad: los de lo ya cantado.
    private static func brightness(_ name: String?) async -> Int {
        guard let image = await SelfTest.picture(saving: name) else { return -1 }
        let scale = CGFloat(image.width) / SelfTest.window.frame.width
        // El panel se ensancha con el tamaño del texto.
        let width = scroll?.frame.width ?? 270
        let area = CGRect(x: CGFloat(image.width) - width * scale, y: 60 * scale, width: (width - 20) * scale, height: 400 * scale)
        guard let (pixels, _) = gray(image, in: area) else { return -1 }
        // El fondo es lo que más hay.
        var histogram = [Int](repeating: 0, count: 256)
        for pixel in pixels { histogram[Int(pixel)] += 1 }
        let background = histogram.firstIndex(of: histogram.max()!)!
        let strongest = pixels.reduce(0) { max($0, abs(Int($1) - background)) }
        return pixels.reduce(0) { $0 + (abs(Int($1) - background) > strongest * 6 / 10 ? 1 : 0) }
    }

    private static func percent(_ value: Double?) -> String { value.map { "\(Int($0 * 100)) %" } ?? "-" }

    /// Lo que gasta con la letra a la vista, oculta y en pausa. La barra va incluida.
    private static func cost() async {
        UIAutomation.open(.album(id: "3", library: false))
        SelfTest.click(x: 693, y: 304)
        await SelfTest.pause(900)
        seek(to: 15)
        for (name, isVisible, isPlaying) in [("con la letra a la vista", true, true), ("con la ventana oculta", false, true), ("en pausa", true, false)] {
            UIAutomation.isWindowVisible = isVisible
            if now?.isPlaying != isPlaying { model.actions.togglePlayPause?() }
            await SelfTest.pause(800)
            BodyCount.reset()
            let cost = await processor(during: 20)
            print("  procesador \(name): \(cost)\(BodyCount.isEnabled ? ", repintados en 20 s \(BodyCount.counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" })" : "")")
            if BodyCount.isEnabled {
                let repaints = BodyCount.counts.filter { $0.key != "PlaybackLine" }
                // En 20 s pasan siete líneas: `SungText` se evalúa al encenderse cada una, no en cada sílaba.
                SelfTest.check(name, isVisible && isPlaying ? (5...20).contains(BodyCount.counts["SungText"] ?? 0) && BodyCount.counts["LyricsScroller"] == nil : repaints.isEmpty)
            }
        }
        UIAutomation.isWindowVisible = true
        model.actions.togglePlayPause?()
        // La referencia: la misma canción sonando con la letra cerrada (solo la barra).
        UIAutomation.toggleLyrics()
        await SelfTest.pause(800)
        print("  procesador con la letra cerrada: \(await processor(during: 20))")
        UIAutomation.toggleLyrics()
        await SelfTest.pause(600)
    }

    private static func memory() async {
        if UIAutomation.isLyricsVisible { UIAutomation.toggleLyrics() }
        await SelfTest.pause(1500)
        var readings: [String] = []
        for _ in 0..<3 {
            let closed = MemoryProbe.footprintMB()
            UIAutomation.toggleLyrics()
            await SelfTest.pause(600)
            // Recorrerla entera, para que se creen todas las líneas.
            for second in stride(from: 10.0, to: 190, by: 15) {
                seek(to: second)
                await SelfTest.pause(120)
            }
            await SelfTest.pause(800)
            let open = MemoryProbe.footprintMB()
            UIAutomation.toggleLyrics()
            await SelfTest.pause(1500)
            readings.append("\(format(closed)) → \(format(open)) → \(format(MemoryProbe.footprintMB()))")
        }
        print("  memoria, cerrada → abierta y recorrida → cerrada (MB): \(readings.joined(separator: "; "))")
    }

    private static func fullScreen() async {
        if !UIAutomation.isLyricsVisible { UIAutomation.toggleLyrics() }
        await SelfTest.pause(600)
        let closed = MemoryProbe.footprintMB()
        let mark = SelfTest.metricsMark
        BodyCount.reset()
        // El botón de la esquina del panel, que solo sale con el ratón encima.
        SelfTest.click(x: expand.x, y: expand.y)
        await SelfTest.pause(300)
        SelfTest.check("el botón de ampliar no está si no se pasa el ratón por el panel", !UIAutomation.isLyricsFullScreen)
        let isPointing = await SelfTest.pointing(at: CGPoint(x: 1180, y: 420), away: CGPoint(x: 700, y: 20)) {
            SelfTest.shot("letra-con-raton")
            BodyCount.reset()
            SelfTest.click(x: expand.x, y: expand.y)
            await SelfTest.pause(300)
            return UIAutomation.isLyricsFullScreen
        }
        guard isPointing else {
            UIAutomation.toggleLyrics()
            await SelfTest.pause(600)
            return SelfTest.skip("la letra a pantalla completa", "el puntero está escondido porque se está tecleando en otra app")
        }
        await SelfTest.pause(1200)
        SelfTest.check("el botón del panel abre la pantalla completa", UIAutomation.isLyricsFullScreen && lines != nil)
        SelfTest.check("sin volver a cargar la página", !SelfTest.hasPainted(since: mark))
        for view in pageViews { SelfTest.checkFewBodies(view, atMost: 0, "ni repintarla") }
        report("abrir la pantalla completa")
        print("  abrir la pantalla completa, hasta la letra pintada: \(format(times("lyrics.paint").last ?? -1)) ms")
        print("  memoria a pantalla completa: \(format(closed)) → \(format(MemoryProbe.footprintMB())) MB")
        SelfTest.shot("pantalla-completa")
        // Pulsar la línea de progreso a un cuarto: un solo salto, al soltar.
        let seeks = player.log.filter { $0.hasPrefix("seek") }.count
        SelfTest.click(x: 116 + 380 * 0.25, y: 630)
        await SelfTest.pause(400)
        let jumps = player.log.filter { $0.hasPrefix("seek") }.dropFirst(seeks)
        SelfTest.check("la línea de progreso salta una vez (\(Array(jumps)))", jumps.count == 1 && abs((Double(jumps.first?.split(separator: " ").last ?? "") ?? 0) - 0.25) < 0.02)

        // Las esquinas: la de abajo cambia entre letra y cola, la de arriba lleva el volumen.
        SelfTest.click(x: 1293, y: 796)
        await SelfTest.pause(700)
        SelfTest.check("el selector de abajo enseña la cola", UIAutomation.isFullScreenQueue)
        SelfTest.shot("pantalla-completa-cola")
        SelfTest.click(x: 1257, y: 796)
        await SelfTest.pause(700)
        SelfTest.check("y vuelve a la letra", !UIAutomation.isFullScreenQueue && lines != nil)
        let volume = model.volume ?? -1
        SelfTest.click(x: 1190, y: 26)
        await SelfTest.pause(300)
        SelfTest.check("el volumen se cambia arriba, a la altura de los semáforos (\(volume) → \(model.volume ?? -1))", model.volume != volume)
        model.actions.setVolume?(volume)

        // La barra lateral queda debajo: ahí no se puede pulsar nada.
        let content = SelfTest.window.contentView!
        let hit = content.hitTest(CGPoint(x: 80, y: content.bounds.height - 101))
        var view = hit
        while let current = view, !(current is NSTableView) { view = current.superview }
        SelfTest.check("tapa la barra lateral (\(hit.map { String(describing: type(of: $0)) } ?? "-"))", view == nil)

        for (name, isPlaying) in [("a pantalla completa", true), ("a pantalla completa en pausa", false)] {
            if now?.isPlaying != isPlaying { model.actions.togglePlayPause?() }
            await SelfTest.pause(800)
            BodyCount.reset()
            print("  procesador \(name): \(await processor(during: 10))")
            if !isPlaying, BodyCount.isEnabled { SelfTest.check("en pausa no se repinta nada \(BodyCount.counts)", BodyCount.counts.isEmpty && !LyricsDrawing.isMoving) }
        }
        model.actions.togglePlayPause?()
        await SelfTest.pause(300)
        await movement("a pantalla completa")
        await fullScreenSweep()
        await extras()
        // Lo que oye alguien con VoiceOver en la línea de progreso: por dónde va y cuánto dura, con palabras, como en la barra.
        let spoken = SelfTest.accessibleElements().filter { $0.role == kAXSliderRole && $0.frame.minY > 600 }.map(\.value)
        SelfTest.check("la línea de progreso dice por dónde va (\(spoken))", spoken.contains { !$0.contains(":") && $0.contains(/^\d+ (minut|se[cg]).* (of|de) \d+ minut/) })

        // Esc.
        SelfTest.key("\u{1B}", code: 53)
        await SelfTest.pause(600)
        if UIAutomation.isLyricsFullScreen {
            print("  (Esc no ha llegado, con la app sin activar; se cierra con el botón)")
            SelfTest.click(x: 120, y: 26)
            await SelfTest.pause(600)
        }
        SelfTest.check("se cierra y vuelve el panel", !UIAutomation.isLyricsFullScreen && UIAutomation.isLyricsVisible && lines != nil)
        UIAutomation.toggleLyricsFullScreen()
        await SelfTest.pause(600)
        SelfTest.click(x: 120, y: 26)
        await SelfTest.pause(600)
        SelfTest.check("y también con su botón, junto a los semáforos", !UIAutomation.isLyricsFullScreen)
        if UIAutomation.isLyricsFullScreen { UIAutomation.toggleLyricsFullScreen() }
        UIAutomation.toggleLyrics()
        await SelfTest.pause(1500)
        print("  memoria con todo cerrado: \(format(MemoryProbe.footprintMB())) MB")
    }

    // MARK: Ayudas

    private static var lines: Lyrics.Lines? {
        if case .ready(let lyrics) = model.lyrics.state { lyrics.lines } else { nil }
    }

    private static var state: String {
        switch model.lyrics.state {
        case .loading: "loading"
        case .unavailable: "unavailable"
        case .failed: "failed"
        case .ready(let lyrics): lyrics.timing == .unsynced ? "static" : lyrics.timing == .line ? "line" : "word"
        }
    }

    static func seek(to seconds: TimeInterval) {
        guard var song = now, let duration = song.duration else { return }
        // Si quien usa el Mac tapa la ventana, el sistema avisa y la letra se para.
        if !UIAutomation.isWindowVisible { UIAutomation.isWindowVisible = true }
        song.position = seconds
        song.positionDate = .now
        model.nowPlaying = song
        model.actions.seek?(seconds / duration)
    }

    private static var scroll: NSScrollView? {
        // La cola, recién cerrada, sigue creada y el orden varía: la letra es la que recibe los clics.
        guard let content = SelfTest.window.contentView else { return nil }
        var view = content.hitTest(CGPoint(x: 1180, y: content.bounds.height - 420))
        while let current = view, !(current is NSScrollView) { view = current.superview }
        return view as? NSScrollView
    }

    /// Gira la rueda sobre la lista. El evento va directo a ella: por la aplicación, una ventana
    /// sin componer no desplaza con eventos fabricados.
    private static func wheel(_ scroll: NSScrollView, delta: Int32) async {
        for _ in 0..<6 {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -delta / 6, wheel2: 0, wheel3: 0),
                  let event = NSEvent(cgEvent: cg) else { return }
            scroll.scrollWheel(with: event)
            await SelfTest.pause(16)
        }
    }

    private static func count(_ name: String) -> Int { Metrics.recent.filter { $0.name == name }.count }
    private static func times(_ name: String) -> [Double] { Metrics.recent.filter { $0.name == name }.map(\.milliseconds) }
    private static func format(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }

    private static func report(_ action: String) {
        guard BodyCount.isEnabled else { return }
        print("  body evaluados al \(action): \(BodyCount.counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
    }

    /// Lo que gasta la app en unos segundos. Para comparar dos versiones valen las instrucciones: los
    /// milisegundos cambian al doble según lo ocupado que esté el Mac y en qué núcleos caiga.
    static func processor(during seconds: Int) async -> String {
        // Con las animaciones puestas, como al usarla: pasar de línea es buena parte del gasto.
        let disablesAnimations = UIAutomation.disablesAnimations
        UIAutomation.disablesAnimations = false
        defer { UIAutomation.disablesAnimations = disablesAnimations }
        let time = cpuSeconds(), work = LoadGauge.instructions()
        await SelfTest.pause(seconds * 1000)
        return "\(format((cpuSeconds() - time) / Double(seconds) * 1000)) ms y \(Int((LoadGauge.instructions() - work) / Double(seconds) / 1e6)) millones de instrucciones por segundo"
    }

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }
}
