import AppKit
import Nuke
import SwiftUI
import Testing
@testable import PrestoUI

#if !PRESTO_PUBLICA
extension MountedTests {
    /// Qué imágenes se piden al cambiar de tamaño la ventana.
    @MainActor struct ArtworkResizeTests {
        @Observable final class Box { var side: CGFloat = 200 }

        private struct Resizable: View {
            let box: Box
            let artwork: ArtworkSpec
            var body: some View { ArtworkView(artwork, side: box.side) }
        }

        /// Mide 181 y pide la de 200, como otra que mida 185: si no, cada tamaño de la ventana sería otra descarga.
        @Test("Una tarjeta pequeña pide su imagen por escalones")
        func cardsAskInSteps() async {
            let host = "\(UUID()).invalid".lowercased(), artwork = ArtworkSpec(urlTemplate: "https://\(host)/{w}x{h}.jpg", width: 1000, height: 1000)
            var asked: [URL] = []
            ArtworkPipeline.onLoad = { if $0.host() == host { asked.append($0) } }
            defer { ArtworkPipeline.onLoad = nil }
            let root = RootModel(source: RecordingSource(), initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            let mounted = Mounted(MediaCardView(card: MediaCard(id: "1", title: "Azotea", artwork: artwork), side: 181).environment(root), size: CGSize(width: 300, height: 300))
            defer { mounted.close() }
            #expect(await mounted.until { !asked.isEmpty })
            #expect([1, 2].contains { asked == [ArtworkRequest(artwork, size: CGSize(width: 200, height: 200), scale: $0)?.url] }, "\(asked)")
        }

        @Test("Al estrecharse vale la que ya hay; al ensancharse se pide una, cuando la ventana se para")
        func asksOnlyForWhatItNeeds() async throws {
            let host = "\(UUID()).invalid".lowercased(), box = Box(), clock = ContinuousClock()
            let artwork = ArtworkSpec(urlTemplate: "https://\(host)/{w}x{h}.jpg", width: 1000, height: 1000)
            var asked: [ContinuousClock.Instant] = []
            ArtworkPipeline.onLoad = { if $0.host() == host { asked.append(clock.now) } }
            defer { ArtworkPipeline.onLoad = nil }
            // La de 200 ya está en memoria, y se coge al pintar por primera vez.
            let image = NSImage(size: CGSize(width: 8, height: 8), flipped: false) { _ in true }
            for scale in [1, 2] as [CGFloat] {
                let request = try #require(ArtworkRequest(artwork, size: CGSize(width: 200, height: 200), scale: scale))
                ArtworkPipeline.pipeline.cache.storeCachedImage(ImageContainer(image: image), for: request.imageRequest(priority: .normal), caches: .memory)
            }
            let mounted = Mounted(Resizable(box: box, artwork: artwork), size: CGSize(width: 300, height: 300))
            defer { mounted.close() }
            mounted.window.contentView?.layoutSubtreeIfNeeded()
            await mounted.settle()

            box.side = 160
            await mounted.settle()
            try? await Task.sleep(for: .milliseconds(600))
            #expect(asked.isEmpty, "la de 200 vale para 160")

            box.side = 240
            var last = clock.now
            for _ in 0..<12 where asked.isEmpty {
                last = clock.now
                PageResizing.shared.changed()
                await mounted.settle(1)
                try? await Task.sleep(for: .milliseconds(40))
            }
            #expect(await mounted.until { !asked.isEmpty })
            #expect(asked.count == 1 && asked.allSatisfy { last.duration(to: $0) >= PageResizing.settling })
        }

        @Observable final class Seen { var isShown = true }

        private struct OnPage: View {
            let seen: Seen, artwork: ArtworkSpec
            var body: some View { ArtworkView(artwork, side: 100).environment(\.isPageShown, seen.isShown) }
        }

        /// The host does not exist: as when the network drops while a page is loading.
        @Test func aCoverThatFailedIsAskedForAgainOnComingBackToItsPage() async {
            let host = "\(UUID()).invalid".lowercased(), seen = Seen()
            var asked = 0
            ArtworkPipeline.onLoad = { if $0.host() == host { asked += 1 } }
            defer { ArtworkPipeline.onLoad = nil }
            let mounted = Mounted(OnPage(seen: seen, artwork: ArtworkSpec(urlTemplate: "https://\(host)/{w}x{h}.jpg", width: 1000, height: 1000)), size: CGSize(width: 300, height: 300))
            defer { mounted.close() }
            #expect(await mounted.until { asked == 1 })
            seen.isShown = false
            await mounted.settle()
            #expect(asked == 1, "not while it is not seen")
            seen.isShown = true
            #expect(await mounted.until { asked == 2 })
        }

        @Observable final class Shown {
            var artwork: ArtworkSpec?
            init(_ artwork: ArtworkSpec?) { self.artwork = artwork }
        }

        private struct Changing: View {
            let shown: Shown
            var body: some View { ArtworkView(shown.artwork, side: 100, hasBorder: false, isReused: true) }
        }

        /// En el panel de Buscar, la misma fila enseña otra cosa con cada letra.
        @Test("Al pasar a otra carátula no se queda la anterior mientras llega")
        func anotherArtworkDropsTheOldImage() async throws {
            let host = "\(UUID()).invalid".lowercased()
            func artwork(_ name: String) -> ArtworkSpec { ArtworkSpec(urlTemplate: "https://\(host)/\(name)/{w}x{h}.jpg", width: 1000, height: 1000, backgroundHex: "0000ff") }
            func cache(_ color: NSColor, as name: String) throws {
                let image = NSImage(size: CGSize(width: 8, height: 8), flipped: false) { color.setFill(); $0.fill(); return true }
                for scale in [1, 2] as [CGFloat] {
                    let request = try #require(ArtworkRequest(artwork(name), size: CGSize(width: 100, height: 100), scale: scale))
                    ArtworkPipeline.pipeline.cache.storeCachedImage(ImageContainer(image: image), for: request.imageRequest(priority: .normal), caches: .memory)
                }
            }
            try cache(.red, as: "uno")
            try cache(.green, as: "dos")
            let shown = Shown(artwork("uno")), mounted = Mounted(Changing(shown: shown), size: CGSize(width: 100, height: 100))
            defer { mounted.close() }
            /// El color que domina en el centro: los valores exactos dependen del perfil de la pantalla.
            func center() throws -> String {
                let pixels = try mounted.pixels(), color = pixels[pixels.count / 2]
                return [("rojo", color.red), ("verde", color.green), ("azul", color.blue)].max { $0.1 < $1.1 }!.0
            }
            await mounted.settle()
            #expect(try center() == "rojo")
            // En memoria: en el mismo repintado.
            shown.artwork = artwork("dos")
            await mounted.settle()
            #expect(try center() == "verde")
            // Sin ella: el color de la nueva, no la de antes.
            shown.artwork = artwork("tres")
            await mounted.settle()
            #expect(try center() == "azul")
        }
    }
}
#endif
