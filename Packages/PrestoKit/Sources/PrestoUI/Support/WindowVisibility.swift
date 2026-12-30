import AppKit
import SwiftUI

/// Avisa de si la ventana se ve. Tapada por completo, minimizada o con la pantalla
/// bloqueada cuenta como que no.
struct WindowVisibilityReader: NSViewRepresentable {
    let onChange: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> Reader { Reader(onChange: onChange) }
    func updateNSView(_ view: Reader, context: Context) {}

    final class Reader: NSView {
        private let onChange: @MainActor (Bool) -> Void

        init(onChange: @escaping @MainActor (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            NotificationCenter.default.removeObserver(self)
            guard let newWindow else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(update), name: NSWindow.didChangeOcclusionStateNotification, object: newWindow)
        }

        override func viewDidMoveToWindow() { if window != nil { update() } }

        @objc private func update() { onChange(window?.occlusionState.contains(.visible) == true) }
    }
}
