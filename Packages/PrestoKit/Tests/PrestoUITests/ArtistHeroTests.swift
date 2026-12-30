import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// La foto del artista solo se oscurece por abajo, detrás del nombre y de los botones.
@MainActor
@Suite("Foto del artista", .serialized)
struct ArtistHeroTests {
    /// Claridad de cada punto de arriba abajo, cerca del borde izquierdo, donde no hay letras. La foto es blanca.
    private func brightness(_ scheme: ColorScheme) async throws -> [CGFloat] {
        let width: CGFloat = 1000, height = ArtistHero.height(width: width)
        let photo = ArtworkSpec(urlTemplate: "https://example.invalid/{w}x{h}.{f}", width: 3000, height: 3000, backgroundHex: "ffffff")
        let source = RecordingSource()
        let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        let view = NSHostingView(rootView: ArtistHero(header: ArtistHeader(id: "1", name: "Ana", artwork: photo, playables: []), width: width).environment(root).environment(\.colorScheme, scheme))
        view.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil }
        for _ in 0..<8 {
            view.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsHigh) / height
        return try (0..<Int(height)).map { try #require(bitmap.colorAt(x: Int(20 * scale), y: Int((CGFloat($0) + 0.5) * scale))?.usingColorSpace(.sRGB)).brightnessComponent }
    }

    @Test(arguments: [ColorScheme.light, .dark]) func soloSeOscureceDetrásDelNombre(_ scheme: ColorScheme) async throws {
        let values = try await brightness(scheme)
        #expect(values[..<(values.count * 2 / 5)].allSatisfy { $0 > 0.97 }, "la mitad de arriba se ve como es: \(values[..<(values.count * 2 / 5)].min() ?? 0)")
        #expect(values[values.count - 60] < 0.6, "detrás del nombre, oscura")
        let step = zip(values, values.dropFirst()).map { abs($0 - $1) }.max() ?? 0
        #expect(step < 0.06, "sin cortes: \(step)")
    }
}
