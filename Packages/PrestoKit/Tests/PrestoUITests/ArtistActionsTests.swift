import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

extension MountedTests {
    /// El trío de botones de un artista, sobre su foto.
    @MainActor struct ArtistActionsTests {
        private static let station = MediaCard(id: "ra.1", title: "Emisora", route: .station(id: "ra.1"), playable: .station(id: "ra.1", isLive: false))

        private func mount(width: CGFloat, isCentered: Bool = true, textScale: CGFloat = 1, header: ArtistHeader? = nil) async -> Mounted {
            let source = RecordingSource()
            source.canEditLibrary = true
            let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            let header = header ?? ArtistHeader(id: "1", name: "Ana", playables: [Self.station])
            let mounted = Mounted(ArtistActions(header: header, isCentered: isCentered).frame(width: width).environment(root).environment(\.textScale, textScale), size: CGSize(width: width, height: 300), isAccessible: true)
            await mounted.settle()
            return mounted
        }

        private func frames(_ mounted: Mounted) throws -> (more: CGRect, play: CGRect, star: CGRect) {
            func frame(_ name: String, _ match: (Mounted.Element) -> Bool) throws -> CGRect {
                let found = mounted.elements.first(where: match)
                return try #require(found, "falta \(name)").frame
            }
            return (
                try frame("«…»") { $0.label == L10n.more.text },
                try frame("reproducir") { $0.label == L10n.playNamed.text("Ana") },
                try frame("la estrella") { $0.label == L10n.isFavorite.text }
            )
        }

        @Test func areLikeMusics() async throws {
            let mounted = await mount(width: 600)
            defer { mounted.close() }
            let (more, play, star) = try frames(mounted)
            #expect(play.size == CGSize(width: 72, height: 72) && star.size == CGSize(width: 44, height: 44) && abs(more.width - 44) <= 1)
            #expect(abs(play.midX - mounted.window.frame.midX) <= 1, "reproducir, en el centro")
            #expect(more.maxX < play.minX && star.minX > play.maxX)
            #expect(abs((play.minX - more.maxX) - (star.minX - play.maxX)) <= 1, "y los otros, a la misma distancia")
        }

        /// La página más estrecha tiene 184 puntos entre márgenes; con el texto al doble tampoco se salen.
        @Test(arguments: [1, 2] as [CGFloat]) func fitInTheNarrowestPage(_ textScale: CGFloat) async throws {
            let mounted = await mount(width: 184, textScale: textScale)
            defer { mounted.close() }
            let (more, _, star) = try frames(mounted)
            #expect(more.minX >= mounted.window.frame.minX - 1 && star.maxX <= mounted.window.frame.maxX + 1)
        }

        @Test func withoutAPhotoPlayGoesFirst() async throws {
            let mounted = await mount(width: 600, isCentered: false)
            defer { mounted.close() }
            let (more, play, star) = try frames(mounted)
            #expect(play.maxX < star.minX && star.maxX < more.minX)
        }
    }
}

@Suite struct ArtistHeaderTests {
    /// La de Música: 520 puntos en una página de 1118 y una ventana de 826.
    @Test func theHeroIsAsTallAsMusics() {
        #expect((500...540).contains(ArtistHero.height(width: 1118, pageHeight: 826)))
        #expect(ArtistHero.height(width: 2400, pageHeight: 1400) == 560)
        #expect(ArtistHero.height(width: 252, pageHeight: 1400) == 320)
    }

    /// En la ventana mínima no la llena: se ve que hay algo debajo.
    @Test(arguments: [480, 600, 826] as [CGFloat]) func theHeroLeavesRoomBelow(_ pageHeight: CGFloat) {
        #expect(ArtistHero.height(width: 1600, pageHeight: pageHeight) <= pageHeight * 0.64)
    }

    @Test func theMenuKnowsTheArtistAndItsStation() {
        let station = MediaCard(id: "ra.1", title: "", route: .station(id: "ra.1")), album = MediaCard(id: "5", title: "", route: .album(id: "5", library: false))
        let header = ArtistHeader(id: "1", name: "Ana", playables: [album, station])
        #expect(header.station == station && header.card?.route == .artist(id: "1", library: false))
        #expect(ArtistHeader(id: "1", name: "Ana", playables: [album]).station == nil && ArtistHeader(name: "Ana").card == nil)
    }
}
