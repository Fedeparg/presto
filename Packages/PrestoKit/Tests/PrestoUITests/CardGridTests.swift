import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
@Suite("Rejilla de tarjetas", .serialized)
struct CardGridTests {
    private func items(_ count: Int) -> [UniqueItem<MediaCard>] { uniqueItems((0..<count).map { MediaCard(id: "\($0)", title: "Disco \($0)") }) }

    @Test func lasFilasVanPorColumnas() {
        #expect(CardRow.rows(of: items(7), columns: 3).map { $0.items.map(\.id) } == [["0", "1", "2"], ["3", "4", "5"], ["6"]])
        #expect(CardRow.rows(of: items(0), columns: 3).isEmpty && CardRow.rows(of: items(2), columns: 0).count == 2)
        // Al llegar más, las filas que ya había son las mismas y no se montan otra vez.
        #expect(CardRow.rows(of: items(7), columns: 3).map(\.id) == Array(CardRow.rows(of: items(30), columns: 3).map(\.id).prefix(3)))
        #expect((0..<7).map { CardRow.holding($0, of: items(7), columns: 3) } == ["0", "0", "0", "3", "3", "3", "6"])
    }

    @MainActor private final class Seen { var ids: Set<String> = [], reader: ScrollViewProxy? }

    /// Solo se montan las que se ven, y con el teclado se llega a una que aún no está.
    @Test func seMontanAlAcercarseYSeLlegaACualquiera() async {
        let items = items(600), seen = Seen()
        let mounted = Mounted(ScrollViewReader { reader in
            ScrollView {
                CardGrid(items: items, columns: 4, spacing: 20) { item in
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
}
