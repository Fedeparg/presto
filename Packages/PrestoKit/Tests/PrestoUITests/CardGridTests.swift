import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

extension MountedTests {
    @MainActor
    @Suite("Rejilla de tarjetas", .serialized)
    struct CardGridTests {
        private func items(_ count: Int) -> [UniqueItem<MediaCard>] { uniqueItems((0..<count).map { MediaCard(id: "\($0)", title: "Disco \($0)") }) }

        @Test func lasFilasVanPorColumnas() {
            #expect(CardRow.rows(of: items(7), columns: 3).map { $0.items.map(\.id) } == [["0", "1", "2"], ["3", "4", "5"], ["6"]])
            #expect(CardRow.rows(of: items(0), columns: 3).isEmpty && CardRow.rows(of: items(2), columns: 0).count == 2)
            // Al llegar más, las filas que ya había son las mismas y no se montan otra vez.
            #expect(CardRow.rows(of: items(7), columns: 3).map(\.id) == Array(CardRow.rows(of: items(30), columns: 3).map(\.id).prefix(3)))
            #expect((0..<7).map { CardRow.holding($0, of: items(7), columns: 3).first } == ["0", "0", "0", "3", "3", "3", "6"])
        }

        /// El sistema guarda un rato las filas que quita: si vuelve a poner una donde estaba, no avisa de que se ve.
        @Test func unaFilaQueVuelveDondeEstabaSeSigueViendo() {
            let place = GridPlace(), items = items(40), row = CardRow.holding(8, of: items, columns: 4)
            place.set(row, isMounted: true)
            #expect(!place.isSeen(row), "montada por adelantado")
            place.set(row, sight: .whole)
            #expect(place.first(of: items, columns: 4) == 8)
            place.set(row, isMounted: false)
            #expect(!place.isSeen(row) && place.first(of: items, columns: 4) == nil)
            place.set(row, isMounted: true)
            #expect(place.isSeen(row))
            // La misma tarjeta empieza otra fila con otras columnas, y no es esa.
            #expect(place.first(of: items, columns: 2) == nil)
        }

        /// La de arriba puede ir cortada por poco o por mucho: cuenta la primera entera.
        @Test func unaFilaCortadaPorArribaNoEsLaPrimera() {
            let place = GridPlace(), items = items(40)
            func row(_ index: Int) -> CardRowID { CardRow.holding(index, of: items, columns: 4) }
            for index in [8, 12] { place.set(row(index), isMounted: true) }
            place.set(row(8), sight: .cutAbove)
            #expect(place.first(of: items, columns: 4) == 8, "si no cabe otra, es esa")
            place.set(row(12), sight: .whole)
            #expect(place.first(of: items, columns: 4) == 12)
        }

        /// Al cambiar las columnas el sistema suelta el teclado a veces antes de decir que han cambiado, y a veces después.
        @Test func elTecladoSoloSeVaSiNoEsPorLasColumnas() {
            let place = GridPlace()
            place.set(focused: "7", columns: 5)
            place.set(focused: nil, columns: 4)
            #expect(place.focused == "7", "su tarjeta ya no está, pero nadie se ha ido")
            place.set(focused: "8", columns: 4)
            place.set(focused: nil, columns: 4)
            #expect(place.focused == nil)
        }

        @MainActor private final class Seen { var ids: Set<String> = [], reader: ScrollViewProxy? }

        /// Solo se montan las que se ven, y con el teclado se llega a una que aún no está.
        @Test func seMontanAlAcercarseYSeLlegaACualquiera() async {
            let items = items(600), seen = Seen()
            let mounted = Mounted(ScrollViewReader { reader in
                ScrollView {
                    CardGrid(items: items, columns: 4, spacing: 20, place: GridPlace()) { item in
                        Color.clear.frame(width: 100, height: 100).onAppear { seen.ids.insert(item.id) }
                    }
                }
                .onAppear { seen.reader = reader }
            }, size: CGSize(width: 500, height: 400))
            defer { mounted.close() }
            #expect(await mounted.until { seen.ids.contains("3") && seen.reader != nil })
            #expect(seen.ids.count < 100 && !seen.ids.contains("403"))
            seen.reader?.scrollTo(CardRow.holding(403, of: items, columns: 4))
            #expect(await mounted.until { seen.ids.contains("403") })
            #expect(seen.ids.count < 250, "no se montan todas las del camino")
        }

        // MARK: La página

        @MainActor @Observable fileprivate final class Width { var value: CGFloat = 1000 }

        private struct Albums: View {
            let width: Width, page: PageModel, cards: [MediaCard]
            var body: some View { GridPage(title: "Álbumes", cards: cards, page: page).environment(\.pageLayout, PageLayout(width: width.value)) }
        }

        /// Una rejilla de 800 en su página, con el ancho en la mano.
        @MainActor private final class Shelf {
            let width = Width(), mounted: Mounted, page: PageModel

            init(height: CGFloat = 700) {
                CardHands.shared.useKeyboard()
                let cards = (0..<800).map { MediaCard(id: "\($0)", title: "Disco \($0)", route: .album(id: "\($0)", library: true)) }
                let root = RootModel(source: RecordingSource(), initialRoute: .libraryAlbums, isDebugPanelVisible: false, defaults: .temporary())
                page = root.page(for: root.navigation.current)
                mounted = Mounted(Albums(width: width, page: page, cards: cards).environment(root), size: CGSize(width: 1000, height: height), isAccessible: true)
            }

            var columns: Int { PageLayout(width: width.value).columns }

            private var cards: [(index: Int, element: Mounted.Element)] {
                mounted.elements.compactMap { element in
                    guard element.role == "AXButton", let index = element.label.split(separator: " ").last.flatMap({ Int($0) }) else { return nil }
                    return (index, element)
                }
            }

            /// Las que se ven enteras, en orden.
            var shown: [Int] { cards.filter { mounted.window.frame.contains($0.element.frame) }.map(\.index).sorted() }
            /// La última que hay, se vea o no.
            var last: Int? { cards.map(\.index).max() }
            func card(_ index: Int) -> Mounted.Element? { cards.first { $0.index == index }?.element }
            var focused: Int? { cards.first { ($0.element.object.value(forKey: "accessibilityFocused") as? NSNumber)?.boolValue == true }?.index }

            func focus(_ index: Int) async -> Bool {
                card(index)?.object.setValue(true, forKey: "accessibilityFocused")
                return await mounted.until { focused == index }
            }

            func scroll(to y: CGFloat) async {
                guard let scroll = mounted.views(NSScrollView.self).first else { return }
                for _ in 0..<2 {
                    scroll.contentView.scroll(to: CGPoint(x: 0, y: y))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    await mounted.settle()
                }
            }

            /// Cambia el ancho y espera a que se quede quieta.
            func resize(_ value: CGFloat) async {
                width.value = value
                var last: [Int] = [], same = 0
                _ = await mounted.until {
                    let now = shown
                    same = now == last && !now.isEmpty ? same + 1 : 0
                    last = now
                    return same > 5
                }
            }

            func key(_ code: UInt16, _ character: Int) {
                guard let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: mounted.window.windowNumber, context: nil,
                    characters: String(UnicodeScalar(character)!), charactersIgnoringModifiers: String(UnicodeScalar(character)!), isARepeat: false, keyCode: code
                ) else { return }
                mounted.window.sendEvent(event)
            }
        }

        /// Abrir y cerrar un panel, o estrechar la ventana, cambia las columnas: se sigue viendo lo mismo.
        @Test(arguments: [3_000, 8_000, 25_000] as [CGFloat]) func conOtrasColumnasSeSigueDondeSeEstaba(_ y: CGFloat) async throws {
            let shelf = Shelf()
            defer { shelf.mounted.close() }
            #expect(await shelf.mounted.until { shelf.shown.first == 0 })
            await shelf.scroll(to: y)
            let wide = shelf.columns, before = shelf.shown, first = try #require(before.first)
            #expect(first > 20)
            for _ in 0..<3 {
                for width in [760, 560, 1000] as [CGFloat] {
                    await shelf.resize(width)
                    #expect(shelf.shown.prefix(2 * shelf.columns).contains(first), "con \(shelf.columns) columnas")
                }
            }
            let last = try #require(shelf.shown.first)
            #expect(shelf.columns == wide && abs(last - first) <= wide, "no se va yendo")
        }

        /// Da igual por dónde corte el borde a la fila de arriba: la primera entera sigue en la primera fila.
        @Test(arguments: stride(from: 7_400, through: 8_600, by: 200).map(CGFloat.init)) func daIgualPorDóndeSeCorteLaFilaDeArriba(_ y: CGFloat) async throws {
            let shelf = Shelf()
            defer { shelf.mounted.close() }
            #expect(await shelf.mounted.until { shelf.shown.first == 0 })
            await shelf.scroll(to: y)
            let first = try #require(shelf.shown.first)
            for width in [560, 440, 640, 1000] as [CGFloat] {
                await shelf.resize(width)
                #expect(shelf.shown.prefix(shelf.columns).contains(first), "con \(shelf.columns) columnas")
            }
        }

        @Test func arribaDelTodoSeSigueArriba() async {
            let shelf = Shelf()
            defer { shelf.mounted.close() }
            #expect(await shelf.mounted.until { shelf.shown.first == 0 })
            let top = shelf.mounted.views(NSScrollView.self).first?.contentView.bounds.minY
            await shelf.resize(560)
            #expect(shelf.shown.first == 0 && shelf.mounted.views(NSScrollView.self).first?.contentView.bounds.minY == top)
        }

        @Test func conOtrasColumnasElTecladoNoSeVaDeSuTarjeta() async throws {
            let shelf = Shelf()
            defer { shelf.mounted.close() }
            #expect(await shelf.mounted.until { shelf.shown.first == 0 })
            await shelf.scroll(to: 8_000)
            let card = try #require(shelf.shown.last)
            #expect(await shelf.focus(card))
            for width in [760, 1000, 560, 1000] as [CGFloat] {
                await shelf.resize(width)
                #expect(await shelf.mounted.until { shelf.focused == card && shelf.shown.contains(card) }, "con \(shelf.columns) columnas")
            }
        }

        /// Como al abrir la cola, que es con animación, y como al arrastrar el borde de la ventana, que pasa por varias.
        @Test func elTecladoTampocoSeVaSiCambianDosVecesSeguidas() async throws {
            let shelf = Shelf()
            defer { shelf.mounted.close() }
            #expect(await shelf.mounted.until { shelf.shown.first == 0 })
            await shelf.scroll(to: 8_000)
            let card = try #require(shelf.shown.last)
            #expect(await shelf.focus(card))
            withAnimation(.smooth) { shelf.width.value = 760 }
            await shelf.mounted.settle(2)
            await shelf.resize(560)
            #expect(await shelf.mounted.until { shelf.focused == card && shelf.shown.contains(card) })
        }

        /// Desde la última montada, la de debajo no está en ninguna parte: por eso se pide su fila.
        @Test func lasFlechasLleganAUnaFilaQueAúnNoEstá() async throws {
            let shelf = Shelf(height: 300)
            defer { shelf.mounted.close() }
            #expect(await shelf.mounted.until { shelf.card(0) != nil })
            let last = try #require(shelf.last), target = last + shelf.columns
            #expect(await shelf.focus(last))
            #expect(shelf.card(target) == nil)
            shelf.key(125, NSDownArrowFunctionKey)
            #expect(await shelf.mounted.until { shelf.focused == target })
        }

        /// La que se ha visto a un tamaño tapa el hueco mientras llega la del nuevo; no se queda en memoria por esto.
        @Test func laÚltimaImagenDeUnaCarátulaValeMientrasLlegaLaSuya() {
            let last = LastArtwork(), cover = ArtworkSpec(urlTemplate: "https://example.invalid/una/{w}x{h}.jpg"), image = NSImage(size: CGSize(width: 1, height: 1))
            #expect(last.image(of: cover) == nil)
            last.keep(image, of: cover)
            #expect(last.image(of: cover) === image && last.image(of: nil) == nil)
            #expect(last.image(of: ArtworkSpec(urlTemplate: "https://example.invalid/otra/{w}x{h}.jpg")) == nil)
            autoreleasepool {
                let other = ArtworkSpec(urlTemplate: "b")
                last.keep(NSImage(size: CGSize(width: 1, height: 1)), of: other)
            }
            #expect(last.image(of: ArtworkSpec(urlTemplate: "b")) == nil)
        }

        /// Otra tarjeta de la misma carátula, a otro tamaño y con la suya aún sin llegar: se ve la de antes, no el hueco.
        @Test func unaCarátulaNuevaNoParpadea() async throws {
            // En este Mac y donde no escucha nadie: no llega nunca ni sale a la red.
            let cover = ArtworkSpec(urlTemplate: "https://127.0.0.1:1/\(UUID().uuidString)/{w}x{h}.jpg", backgroundHex: "ffffff")
            let red = NSImage(size: CGSize(width: 10, height: 10), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
            func reds(_ artwork: ArtworkSpec) async throws -> Int {
                let mounted = Mounted(ArtworkView(artwork, side: 90), size: CGSize(width: 90, height: 90))
                defer { mounted.close() }
                await mounted.settle()
                return try mounted.pixels().count { $0.red > 0.8 && $0.green < 0.4 }
            }
            #expect(try await reds(cover) == 0)
            LastArtwork.shared.keep(red, of: cover)
            #expect(try await reds(cover) > 500)
            withExtendedLifetime(red) {}
        }

        // MARK: Filas dibujadas

        @MainActor @Observable fileprivate final class Drawn {
            var cards: [MediaCard]
            init(_ cards: [MediaCard]) { self.cards = cards }
        }

        private struct DrawnRow: View {
            let drawn: Drawn
            var body: some View { CardRowSketch(cards: drawn.cards, side: 90, spacing: 10) }
        }

        /// A row that gets other cards while it is still a drawing: a cover belongs to its card, not to its place.
        @Test func aDrawnRowDoesNotKeepTheCoversOfOtherCards() async throws {
            func image(_ color: NSColor) -> NSImage { NSImage(size: CGSize(width: 10, height: 10), flipped: false) { color.setFill(); $0.fill(); return true } }
            // On this Mac and where nobody listens: it never arrives and never leaves for the network.
            func cover() -> ArtworkSpec { ArtworkSpec(urlTemplate: "https://127.0.0.1:1/\(UUID().uuidString)/{w}x{h}.jpg", backgroundHex: "ffffff") }
            let red = image(.red), blue = image(.blue), old = cover(), known = cover(), new = cover()
            LastArtwork.shared.keep(red, of: old)
            LastArtwork.shared.keep(blue, of: known)
            func card(_ id: String, _ artwork: ArtworkSpec?) -> MediaCard { MediaCard(id: id, title: "Disco", artwork: artwork, route: .album(id: id, library: true)) }
            let drawn = Drawn([card("a", old), card("b", old), card("c", old)])
            let mounted = Mounted(DrawnRow(drawn: drawn), size: CGSize(width: 290, height: 90))
            defer { mounted.close() }
            await mounted.settle()
            func count() throws -> (red: Int, blue: Int) {
                let pixels = try mounted.pixels()
                return (pixels.count { $0.red > 0.8 && $0.blue < 0.4 && $0.green < 0.4 }, pixels.count { $0.blue > 0.8 && $0.red < 0.4 && $0.green < 0.4 })
            }
            let before = try count()
            #expect(before.red > 1500 && before.blue == 0)
            drawn.cards = [card("d", known), card("e", new), card("f", nil)]
            await mounted.settle()
            let after = try count()
            #expect(after.red == 0 && abs(after.blue - before.red / 3) < 100, "\(before), \(after)")
            withExtendedLifetime((red, blue)) {}
        }

        /// Una página de álbumes como la ve quien no usa el teclado: las filas entran dibujadas.
        private func sketched(_ cards: [MediaCard], height: CGFloat = 700) throws -> (mounted: Mounted, root: RootModel) {
            let root = RootModel(source: RecordingSource(), initialRoute: .libraryAlbums, isDebugPanelVisible: false, defaults: .temporary())
            let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            CardHands.shared.prepare(for: click)
            try #require(!CardHands.shared.areNeeded)
            let page = root.page(for: root.navigation.current)
            return (Mounted(Albums(width: Width(), page: page, cards: cards).background(.windowBackground).environment(root).allowsWindowActivationEvents(true), size: CGSize(width: 1000, height: height), isAccessible: true), root)
        }

        private func buttons(_ mounted: Mounted) -> Int { mounted.elements.count { $0.role == "AXButton" && !$0.label.isEmpty } }

        /// De todas las formas, sin carátula, sin color, con textos que se cortan o que no se pueden pintar.
        private var every: [MediaCard] {
            (0..<30).map { index in
                MediaCard(
                    id: "\(index)", title: index % 4 == 1 ? "Un título bastante largo que no cabe en una tarjeta" : "Disco \(index)", subtitle: index % 5 == 4 ? nil : index % 7 == 3 ? "東京" : "Alguien",
                    artwork: index % 6 == 5 ? nil : ArtworkSpec(urlTemplate: "https://127.0.0.1:1/\(index)/{w}x{h}.jpg", backgroundHex: index % 6 == 4 ? nil : "3366aa"),
                    shape: index % 3 == 2 ? .circle : index % 8 == 6 ? .wide : .square, isExplicit: index % 5 == 2, route: .album(id: "\(index)", library: true)
                )
            }
        }

        /// Entre álbumes, los vídeos van cuadrados; solos, apaisados.
        @Test(arguments: [false, true]) func unaFilaDibujadaSeVeIgualQueSusTarjetas(areVideos: Bool) async throws {
            GridPace.calm = .seconds(3600)
            defer { GridPace.calm = .milliseconds(60) }
            let (mounted, _) = try sketched(every.map { card in
                var card = card
                if areVideos { card.shape = .wide }
                return card
            })
            defer { mounted.close() }
            await mounted.settle()
            #expect(buttons(mounted) == 0, "aún son dibujos")
            let drawn = try mounted.pixels()
            GridPace.calm = .milliseconds(60)
            #expect(await mounted.until { buttons(mounted) >= 20 }, "se montan solas")
            await mounted.settle()
            let real = try mounted.pixels()
            #expect(Set(drawn.map { "\($0)" }).count > 50)
            #expect(zip(drawn, real).count { abs($0.red - $1.red) + abs($0.green - $1.green) + abs($0.blue - $1.blue) > 0.02 } == 0)
        }

        @Test(arguments: [NSEvent.EventType.leftMouseDown, .rightMouseDown]) func pulsarUnaFilaDibujadaLaMontaAntes(_ button: NSEvent.EventType) async throws {
            GridPace.calm = .seconds(3600)
            defer { GridPace.calm = .milliseconds(60) }
            let (mounted, root) = try sketched((0..<800).map { MediaCard(id: "\($0)", title: "Disco \($0)", route: .album(id: "\($0)", library: true)) })
            defer { mounted.close() }
            mounted.orderUnseen()
            await mounted.settle()
            func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
                try #require(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: mounted.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ))
            }
            // Encima del título de la página no hay ninguna fila.
            CardHands.shared.prepare(for: try event(button, CGPoint(x: 100, y: 690)))
            #expect(buttons(mounted) == 0)
            let down = try event(button, CGPoint(x: 100, y: 560))
            CardHands.shared.prepare(for: down)
            let mountedNow = buttons(mounted)
            #expect(mountedNow > 0 && mountedNow < 8, "solo la suya")
            guard button == .leftMouseDown else { return #expect(!mounted.menu(x: 100, y: 140).isEmpty) }
            mounted.window.sendEvent(down)
            mounted.window.sendEvent(try event(.leftMouseUp, CGPoint(x: 100, y: 560)))
            #expect(await mounted.until { root.navigation.current.route == .album(id: "0", library: true) })
        }

        /// Lo que solo se ve pasar no llega a montarse.
        @Test func mientrasEntranFilasNoSeMontaNinguna() async {
            let place = GridPlace(), pace = GridPace(place: place, hands: CardHands { false })
            let rows = (0..<6).map { RowStage(CardRowID(columns: 4, first: "\($0)"), count: 4, isDone: false) }
            place.set(rows[3].id, isMounted: true)
            place.set(rows[3].id, sight: .whole)
            for row in rows.prefix(5) {
                pace.add(row)
                try? await Task.sleep(for: .milliseconds(10))
            }
            pace.remove(rows[0])
            #expect(rows.allSatisfy { $0.mounted == 0 })
            for _ in 0..<200 where !rows[3].isDone { try? await Task.sleep(for: .milliseconds(5)) }
            #expect(rows[3].isDone && !rows[1].isDone, "primero la que se ve")
            for _ in 0..<200 where !rows[4].isDone { try? await Task.sleep(for: .milliseconds(5)) }
            #expect(rows[1].isDone && rows[2].isDone && rows[4].isDone && rows[0].mounted == 0)
            let assisted = GridPace(place: place, hands: CardHands { true })
            assisted.add(rows[5])
            #expect(rows[5].isDone, "con VoiceOver no espera")
        }
    }
}
