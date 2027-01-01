import Lyrics
import SwiftUI
import Testing
@testable import PrestoUI

/// La de `Helpers.swift`, con el nombre que usan estas pruebas.
typealias NoSource = EmptySource

/// Letra inventada de 30 líneas de dos segundos, largas para que se partan según el ancho.
private func sample(synced: Bool = true) throws -> Lyrics {
    let lines = (1...30).map { "<p\(synced ? " begin=\"\($0 * 2).000\" end=\"\($0 * 2 + 2).000\"" : "")>palabras de relleno para la línea número \($0)</p>" }.joined()
    return try LyricsParser.parse(ttml: Data("<tt xmlns=\"http://www.w3.org/ns/ttml\"><body><div>\(lines)</div></body></tt>".utf8))
}

extension MountedTests {
    /// La letra montada en una ventana que no se ve.
    @MainActor struct LyricsViews {
        private func player(_ lyrics: Lyrics) -> PlayerBarModel {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, position: 41, duration: 200))
            player.actions.showLyrics = {}
            player.actions.seek = { _ in }
            player.setLyricsPresented(true)
            player.lyrics.show(.ready(lyrics), for: "1")
            return player
        }

        private func root(_ player: PlayerBarModel) -> RootModel {
            RootModel(source: NoSource(), initialRoute: .home, player: player, isDebugPanelVisible: false)
        }

        private func offset(_ mounted: Mounted) -> CGFloat? { mounted.views(NSScrollView.self).first?.contentView.bounds.minY }

        @Test("Al cambiar el tamaño de la ventana, la línea que suena vuelve a su sitio sin esperar a la siguiente")
        func resizing() async throws {
            let player = player(try sample()), sizes = [CGSize(width: 500, height: 600), CGSize(width: 260, height: 600)]
            // Dónde queda si la ventana nace ya con ese tamaño.
            var expected: [CGFloat] = []
            for size in sizes {
                let mounted = Mounted(LyricsContent(player: player, root: root(player), style: .panel), size: size)
                #expect(await mounted.until { (offset(mounted) ?? 0) > 100 })
                await mounted.settle(10)
                expected.append(try #require(offset(mounted)))
                mounted.close()
            }
            #expect(abs(expected[0] - expected[1]) > 100, "si quedara igual, no probaría nada: \(expected)")
            let mounted = Mounted(LyricsContent(player: player, root: root(player), style: .panel), size: sizes[0])
            defer { mounted.close() }
            // Tras pasar de línea con su animación: ahí la lista está en un punto, y no atada a una fila.
            player.nowPlaying?.position = 45
            await mounted.settle(10)
            player.nowPlaying?.position = 41
            #expect(await mounted.until { abs((offset(mounted) ?? 0) - expected[0]) < 1 })
            mounted.window.setContentSize(sizes[1])
            #expect(await mounted.until { abs((offset(mounted) ?? 0) - expected[1]) < 1 }, "\(offset(mounted) ?? -1), y tenía que ser \(expected[1])")
        }

        /// El servidor puede pintar un fotograma antes de que empiece la animación: sin decirle cómo, la letra se veía entera,
        /// desaparecía y volvía.
        @Test("Al abrir la letra, los versos se aclaran desde cero también en el primer fotograma")
        func appearing() async throws {
            let player = player(try sample())
            player.lyrics.show(.loading, for: "1")
            let mounted = Mounted(LyricsPanel(player: player, root: root(player)), size: CGSize(width: 270, height: 600))
            defer {
                mounted.close()
                mounted.window.close()
            }
            // Fuera de la pantalla, el sistema tira las animaciones.
            mounted.orderUnseen()
            func fade() -> CABasicAnimation? { mounted.views(NSScrollView.self).lazy.compactMap { $0.layer?.animation(forKey: "presto.letra") as? CABasicAnimation }.first }
            // Llega con el panel ya puesto, como la primera vez.
            #expect(await mounted.until { mounted.views(NSScrollView.self).contains { $0.layer != nil } })
            player.lyrics.show(.ready(try sample()), for: "1")
            #expect(await mounted.until { fade() != nil })
            #expect(fade()?.fillMode == .backwards && fade()?.fromValue as? Int == 0)
        }

        @Test("En el panel los versos se apagan hacia abajo como en Música, también con la letra al doble, y con el teclado en uno se ven enteros", arguments: [ColorScheme.light, .dark], [1.0, 2])
        func fading(scheme: ColorScheme, textScale: CGFloat) async throws {
            let player = player(try sample()), base = scheme == .light ? Color.white : .black
            let view = LyricsContent(player: player, root: root(player), style: .panel).environment(\.textScale, textScale)
                .background(base).foregroundStyle(scheme == .light ? Color.black : .white).environment(\.colorScheme, scheme)
            let mounted = Mounted(view, size: CGSize(width: 270 * textScale, height: 900), isAccessible: true, isKey: true)
            defer { mounted.close() }
            #expect(await mounted.until { (offset(mounted) ?? 0) > 100 })
            await mounted.settle(30)
            /// Lo que más destaca del fondo en cada franja de la ventana, de arriba abajo.
            func seen() throws -> [Double] {
                let content = try #require(mounted.window.contentView), bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: bitmap)
                let rows = 20, high = bitmap.pixelsHigh / rows
                return (0..<rows).map { row in
                    stride(from: row * high, to: (row + 1) * high, by: 2).flatMap { y in
                        stride(from: 0, to: bitmap.pixelsWide, by: 2).compactMap { x in bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.redComponent }
                    }.map { Double(scheme == .light ? 1 - $0 : $0) }.max() ?? 0
                }
            }
            let faded = try seen()
            // El verso que suena, a la misma altura con cualquier tamaño.
            let brightest = try #require(faded.max())
            #expect(faded[4] == brightest && faded[1] < brightest * 0.65 && faded[10] < brightest * 0.65, "\(faded)")
            #expect(faded[18...].allSatisfy { $0 < faded[10] / 2 }, "\(faded)")
            mounted.window.recalculateKeyViewLoop()
            mounted.window.makeFirstResponder(mounted.window.contentView?.nextValidKeyView)
            var whole = faded
            for _ in 0..<5 where (whole[18...].max() ?? 0) < faded[10] * 0.9 {
                await mounted.settle(10)
                mounted.window.selectNextKeyView(nil)
                await mounted.settle(10)
                whole = try seen()
            }
            #expect((whole[18...].max() ?? 0) > faded[10] * 0.9, "\(whole)")
        }

        @Test("El teclado llega a cada verso, y en una letra sin tiempos solo a la lista entera", arguments: [true, false])
        func keyStops(synced: Bool) async throws {
            let player = player(try sample(synced: synced))
            let mounted = Mounted(LyricsContent(player: player, root: root(player), style: .panel), size: CGSize(width: 270, height: 600), isAccessible: true, isKey: true)
            defer { mounted.close() }
            // La vista de la ventana también cuenta.
            func stops() -> Int {
                mounted.window.recalculateKeyViewLoop()
                return mounted.views(NSView.self).count { $0.canBecomeKeyView && $0 !== mounted.window.contentView }
            }
            #expect(await mounted.until { synced ? stops() >= 30 : stops() == 1 }, "\(stops())")
        }

        @Test("Cada canción empieza en su sitio, con las mismas listas de antes, y la letra anterior se suelta")
        func changingSongs() async throws {
            let player = player(try sample())
            let mounted = Mounted(LyricsContent(player: player, root: root(player), style: .panel), size: CGSize(width: 400, height: 600))
            defer { mounted.close() }
            func lists() -> [NSScrollView] { mounted.views(NSScrollView.self) }
            func heights() -> [CGFloat] { lists().map { $0.documentView?.frame.height ?? 0 }.sorted() }
            #expect(await mounted.until { (lists().map(\.contentView.bounds.minY).max() ?? 0) > 100 })
            let before = lists()
            #expect(before.count == 2)
            // Una vista nueva bajo la barra de título es lo que deja la ventana a la espera del servidor de ventanas.
            for (id, position, synced) in [("2", 41.0, true), ("3", 0, true), ("4", 0, false), ("5", 41, true)] {
                player.nowPlaying = NowPlaying(id: id, title: id, artist: "Alguien", isPlaying: false, position: position, duration: 200)
                player.lyrics.show(.loading, for: id)
                await mounted.settle(3)
                player.lyrics.show(.ready(try sample(synced: synced)), for: id)
                // Sin la de antes: una de las dos listas se queda vacía.
                #expect(await mounted.until { heights()[0] < 1 && heights()[1] > 600 }, "\(id): \(heights())")
                let shown = try #require(lists().max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) })
                #expect(await mounted.until { position > 0 ? shown.contentView.bounds.minY > 100 : shown.contentView.bounds.minY == 0 }, "\(id): \(shown.contentView.bounds.minY)")
                #expect(lists() == before, "\(id)")
            }
        }

        @Test("Dos canciones muy seguidas y una tercera sin letra: la anterior deja de leerse en el acto, sin esperar a vaciarse", arguments: [false, true])
        func lyricsThenNone(playing: Bool) async throws {
            let player = player(try sample())
            let mounted = Mounted(LyricsContent(player: player, root: root(player), style: .panel), size: CGSize(width: 400, height: 600), isAccessible: true)
            defer { mounted.close() }
            func isRead() -> Bool { mounted.elements.contains { ($0.label + $0.value).contains("para la línea") } }
            func isFull() -> Bool { mounted.views(NSScrollView.self).contains { ($0.documentView?.frame.height ?? 0) > 600 } }
            func play(_ id: String, _ state: LyricsState) {
                player.nowPlaying = NowPlaying(id: id, title: id, artist: "Alguien", isPlaying: playing, position: 0, duration: 200)
                player.lyrics.show(state, for: id)
            }
            #expect(await mounted.until { isRead() })
            var hidden = 0
            for round in 0..<4 {
                for song in ["a", "b"] {
                    play("\(song)\(round)", .ready(try sample()))
                    await mounted.settle(3)
                }
                play("c\(round)", round % 2 == 0 ? .unavailable : .loading)
                #expect(await mounted.until { !isRead() })
                // La lista aún tiene la letra, y se vacía al acabar el fundido.
                if isFull() { hidden += 1 }
                #expect(await mounted.until { !isFull() })
            }
            // Con el Mac muy cargado, en alguna puede dar tiempo a que se vacíe.
            #expect(hidden >= 3, "\(hidden) de 4")
        }

        @Test("Sin tiempos, cada línea es un texto y no un botón: el tabulador no se para en todas")
        func unsyncedRows() async throws {
            for synced in [true, false] {
                let player = player(try sample(synced: synced))
                let mounted = Mounted(LyricsContent(player: player, root: root(player), style: .panel), size: CGSize(width: 400, height: 600), isAccessible: true)
                defer { mounted.close() }
                // El sistema da un texto por su valor, y un botón por su nombre.
                func rows() -> [Mounted.Element] { mounted.elements.filter { ($0.label + $0.value).contains("para la línea") } }
                #expect(await mounted.until { rows().count >= 30 })
                let rows = rows()
                #expect(Set(rows.map(\.role)) == [synced ? "AXButton" : "AXStaticText"], "\(Set(rows.map(\.role)))")
                #expect(rows.count == 30, "una vez cada una: \(rows.count)")
            }
        }

        @Test("El botón de ampliar no se ve sin el ratón encima, pero VoiceOver lo tiene siempre")
        func expandButton() async throws {
            let player = player(try sample()), root = root(player)
            root.toggleLyrics()
            let mounted = Mounted(LyricsPanel(player: player, root: root), size: CGSize(width: 270, height: 600), isAccessible: true)
            defer { mounted.close() }
            #expect(await mounted.until { mounted.element(L10n.fullScreenLyrics.text) != nil })
            mounted.element(L10n.fullScreenLyrics.text)?.press()
            #expect(root.isLyricsFullScreen)
        }

        @Test("A pantalla completa, lo tapado no lo alcanzan ni VoiceOver ni el teclado, y al cerrarla vuelve el foco")
        func covered() async throws {
            let player = player(try sample())
            player.lyrics.show(.ready(try sample()), for: "1")
            let previous = UIAutomation.root
            let mounted = Mounted(RootView(source: NoSource(), player: player), size: CGSize(width: 1000, height: 700), styleMask: [.titled, .closable, .fullSizeContentView], isAccessible: true)
            defer { mounted.close() }
            #expect(await mounted.until { UIAutomation.root?.player === player && UIAutomation.root !== previous })
            let root = try #require(UIAutomation.root)
            func isReachable(_ label: String) -> Bool { mounted.elements.contains { $0.label == label } }
            /// La lista de la barra lateral.
            func hasSidebar() -> Bool { mounted.elements.contains { $0.role == "AXOutline" } }
            #expect(await mounted.until { hasSidebar() && isReachable(L10n.nowPlaying.text) })
            let list = try #require(mounted.views(NSTableView.self).first)
            /// Por dónde pasa el tabulador en una vuelta entera, según el sitio de cada parada en la ventana.
            func tabStops() -> Set<CGRect> {
                mounted.window.selectKeyView(following: mounted.window.contentView!)
                return Set((0..<40).compactMap { _ in
                    mounted.window.selectNextKeyView(nil)
                    return (mounted.window.firstResponder as? NSView).map { $0.convert($0.bounds, to: nil) }
                })
            }
            let below = tabStops(), listFrame = list.convert(list.bounds, to: nil)
            #expect(below.contains(listFrame) && below.count > 2, "la lista y los botones de la barra: \(below)")
            #expect(mounted.window.makeFirstResponder(list))
            root.toggleLyricsFullScreen()
            #expect(await mounted.until { !hasSidebar() && !isReachable(L10n.nowPlaying.text) })
            #expect(await mounted.until { isReachable(PlayerSpeech.song(title: "Uno", artist: "Alguien", album: nil)) }, "la canción sí se lee")
            #expect(await mounted.until { mounted.window.firstResponder !== list }, "si no, las flechas seguirían moviendo la lista")
            let above = tabStops()
            #expect(!above.isEmpty && above.isDisjoint(with: below), "el tabulador llega a lo tapado: \(above.intersection(below))")
            root.toggleLyricsFullScreen()
            #expect(await mounted.until { hasSidebar() && mounted.window.firstResponder === list })
        }

        /// Apagar la página la repintaba entera, y montar otra vez la letra del panel alargaba el cierre más de 150 ms.
        @Test("Tapada, la página se esconde entera; al cerrar vuelve en la misma vuelta, y la letra del panel sigue montada")
        func closingMountsNothing() async throws {
            let player = player(try sample())
            player.actions.showLyrics = {}
            player.lyrics.show(.ready(try sample()), for: "1")
            let previous = UIAutomation.root
            let mounted = Mounted(RootView(source: NoSource(), player: player), size: CGSize(width: 1000, height: 700), styleMask: [.titled, .closable, .fullSizeContentView])
            defer { mounted.close() }
            #expect(await mounted.until { UIAutomation.root?.player === player && UIAutomation.root !== previous })
            let root = try #require(UIAutomation.root)
            root.toggleLyrics()
            #expect(await mounted.until { BodyCount.counts["LyricRow"] != nil && !root.panelMotion.isMoving })
            await mounted.settle(40)
            let split = try #require(mounted.views(NSSplitView.self).first)
            #expect(!split.isHiddenOrHasHiddenAncestor)
            root.toggleLyricsFullScreen()
            #expect(await mounted.until { split.isHiddenOrHasHiddenAncestor })
            await mounted.settle(40)
            BodyCount.reset()
            root.toggleLyricsFullScreen()
            #expect(await mounted.until { !root.nowPlaying.covers && !split.isHiddenOrHasHiddenAncestor })
            #expect(await mounted.until { !root.nowPlaying.isMounted })
            await mounted.settle(40)
            #expect(BodyCount.counts["LyricRow"] == nil, "\(BodyCount.counts)")
            // Con otra canción, la que ya no vale no se queda debajo trabajando.
            func below() -> Int { mounted.views(NSScrollView.self).filter { $0.isDescendant(of: split) }.count }
            root.toggleLyricsFullScreen()
            #expect(await mounted.until { split.isHiddenOrHasHiddenAncestor })
            let kept = below()
            player.nowPlaying = NowPlaying(id: "2", title: "Dos", artist: "Alguien", isPlaying: false, duration: 200)
            player.lyrics.show(.ready(try sample()), for: "2")
            #expect(await mounted.until { below() < kept })
        }

        @Test("Arriba van cerrar, minirreproductor y volumen, en la barra de título, y se quitan al cerrarla")
        func titlebar() async throws {
            let player = player(try sample()), root = root(player)
            player.volume = 0.5
            player.actions.setVolume = { _ in }
            struct Host: View {
                let player: PlayerBarModel
                let root: RootModel
                var body: some View { ZStack { Color.clear; if root.isLyricsFullScreen { LyricsFullScreen(player: player, root: root) } } }
            }
            let mounted = Mounted(Host(player: player, root: root), size: CGSize(width: 1000, height: 700), styleMask: [.titled, .closable, .fullSizeContentView], isAccessible: true)
            defer { mounted.close() }
            #expect(mounted.window.titlebarAccessoryViewControllers.isEmpty)
            root.toggleLyricsFullScreen()
            #expect(await mounted.until { mounted.window.titlebarAccessoryViewControllers.count == 2 })
            func element(_ label: L10n) -> Mounted.Element? {
                mounted.window.titlebarAccessoryViewControllers.lazy.flatMap { mounted.elements(in: $0.view) }.first { $0.label == label.text }
            }
            #expect(await mounted.until { element(.closeFullScreen) != nil && element(.switchToMiniPlayer) != nil && element(.volume) != nil })
            element(.closeFullScreen)?.press()
            #expect(!root.isLyricsFullScreen)
            #expect(await mounted.until { mounted.window.titlebarAccessoryViewControllers.isEmpty })
        }

        @Test("El selector cambia entre letra y cola, y al volver a abrirla sale la letra")
        func panelSwitch() async throws {
            let player = player(try sample()), root = root(player)
            player.queue = QueueDisplay(upcoming: [QueueEntry(id: "e", title: "La que viene", artist: "Alguien")])
            root.toggleLyricsFullScreen()
            let mounted = Mounted(LyricsFullScreen(player: player, root: root), size: CGSize(width: 1000, height: 700), isAccessible: true)
            defer { mounted.close() }
            #expect(await mounted.until { mounted.element(L10n.queue.text)?.role == "AXButton" })
            #expect(mounted.views(NSTableView.self).isEmpty)
            mounted.element(L10n.queue.text)?.press()
            #expect(await mounted.until { root.fullScreenPanel == .queue && mounted.views(NSTableView.self).first?.numberOfRows ?? 0 > 0 })
            root.toggleLyricsFullScreen()
            root.toggleLyricsFullScreen()
            #expect(root.fullScreenPanel == .lyrics)
        }
    }
}
