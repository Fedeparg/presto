import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
struct EqualizerColorTests {
    /// El color llega como el de SwiftUI, y las barras son una capa: tiene que cambiar con el aspecto.
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func lasBarrasSiguenElColorDeÉnfasisYElAspecto(_ name: NSAppearance.Name) throws {
        let appearance = try #require(NSAppearance(named: name)), view = EqualizerView()
        view.appearance = appearance
        for (color, expected) in [(Color.accentColor, NSColor.controlAccentColor), (.white, .white)] {
            view.configure(color: NSColor(color), motion: .stopped)
            view.viewDidChangeEffectiveAppearance()
            var wanted: NSColor?
            appearance.performAsCurrentDrawingAppearance { wanted = NSColor(cgColor: expected.cgColor)?.usingColorSpace(.sRGB) }
            let painted = try #require(view.layer?.sublayers?.first?.backgroundColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB))
            let target = try #require(wanted)
            for (a, b) in [(painted.redComponent, target.redComponent), (painted.greenComponent, target.greenComponent), (painted.blueComponent, target.blueComponent)] { #expect(abs(a - b) < 0.01) }
        }
    }
}
