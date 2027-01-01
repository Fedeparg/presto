import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

extension MountedTests {
    @MainActor struct FavoriteStarWidthTests {
        /// Se puede pulsar en 20 puntos y se sigue pintando en el mismo sitio.
        @Test func theRowStarIsWideEnoughToClick() async throws {
            let source = RecordingSource()
            source.canEditLibrary = true
            source.favorites?.set(track: "1", true)
            let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            let star = TrackFavoriteStar(track: TrackRow(id: "1", title: "Una", artist: "Ana"), index: 0, route: .librarySongs, isActive: false)
            let mounted = Mounted(HStack(spacing: 0) { star; Color.clear }.environment(root), size: CGSize(width: 200, height: 60), isAccessible: true)
            defer { mounted.close() }
            await mounted.settle()
            let element = try #require(mounted.elements.first { $0.label == L10n.isFavorite.text })
            #expect(element.frame.width >= 20 && element.frame.height >= 28)
            #expect(NSHostingView(rootView: star.environment(root)).fittingSize.width == TrackColumns.star, "la fila no se mueve")
        }
    }
}

@Suite("Color de la estrella", .alone)
struct FavoriteStarColorTests {
    @MainActor private func contrast(_ scheme: ColorScheme) throws -> Double {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let resolved = Color(FavoriteStarColor.light.color).resolve(in: environment)
        return 1.05 / (Double(resolved.linearRed) * 0.2126 + Double(resolved.linearGreen) * 0.7152 + Double(resolved.linearBlue) * 0.0722 + 0.05)
    }

    /// Un símbolo pide 3:1. El amarillo del sistema se queda en 1,5 sobre blanco.
    @Test @MainActor func seVeSobreBlanco() throws { #expect(try contrast(.light) >= 3) }

    @Test @MainActor func soloEnClaroDejaDeSerAmarilla() throws {
        func rendered(_ scheme: ColorScheme) throws -> NSColor {
            let renderer = ImageRenderer(content: Rectangle().fill(FavoriteStarColor()).frame(width: 4, height: 4).environment(\.colorScheme, scheme))
            let image = try #require(renderer.cgImage)
            return try #require(NSBitmapImageRep(cgImage: image).colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB))
        }
        let dark = try rendered(.dark), light = try rendered(.light)
        #expect(dark.redComponent > 0.95 && dark.greenComponent > 0.75)
        #expect(light.greenComponent < 0.6)
    }
}
