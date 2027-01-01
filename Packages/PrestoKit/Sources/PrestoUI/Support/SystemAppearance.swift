import AppKit
import Observation
import SwiftUI

/// Si el sistema está en claro o en oscuro, sea cual sea el de la ventana que lo pregunta.
///
/// Excepción de AppKit: dentro de una ventana, `colorScheme` es el de la ventana, y con `preferredColorScheme(_:)` puesto
/// no hay otro sitio donde mirar el del sistema.
@MainActor
@Observable
final class SystemAppearance {
    static let shared = SystemAppearance(of: NSApplication.shared)

    private(set) var scheme: ColorScheme
    @ObservationIgnored private var observation: NSKeyValueObservation?

    init(of source: NSApplication) {
        scheme = Self.scheme(source.effectiveAppearance)
        observation = source.observe(\.effectiveAppearance) { [weak self] source, _ in
            MainActor.assumeIsolated { self?.update(source.effectiveAppearance) }
        }
    }

    /// Para las pruebas: el de verdad es de todo el proceso.
    init(_ scheme: ColorScheme) { self.scheme = scheme }

    func update(_ appearance: NSAppearance) {
        let new = Self.scheme(appearance)
        if new != scheme { scheme = new }
    }

    private static func scheme(_ appearance: NSAppearance) -> ColorScheme { appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light }
}
