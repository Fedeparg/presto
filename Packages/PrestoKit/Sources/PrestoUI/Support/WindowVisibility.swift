import AppKit
import SwiftUI

/// Avisa de si la ventana se ve. Tapada por completo, minimizada o con la pantalla
/// bloqueada cuenta como que no. También, de si entra en la pantalla completa de macOS o sale de ella.
struct WindowVisibilityReader: NSViewRepresentable {
    let onChange: @MainActor (Bool) -> Void
    var onFullScreen: @MainActor (Bool) -> Void = { _ in }

    func makeNSView(context: Context) -> Reader { Reader(onChange: onChange, onFullScreen: onFullScreen) }
    func updateNSView(_ view: Reader, context: Context) {}

    final class Reader: NSView {
        private let onChange: @MainActor (Bool) -> Void
        private let onFullScreen: @MainActor (Bool) -> Void

        init(onChange: @escaping @MainActor (Bool) -> Void, onFullScreen: @escaping @MainActor (Bool) -> Void = { _ in }) {
            self.onChange = onChange
            self.onFullScreen = onFullScreen
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            NotificationCenter.default.removeObserver(self)
            guard let newWindow else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(update), name: NSWindow.didChangeOcclusionStateNotification, object: newWindow)
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(updateFullScreen), name: name, object: newWindow)
            }
        }

        override func viewDidMoveToWindow() {
            guard window != nil else { return }
            update()
            updateFullScreen()
        }

        @objc private func updateFullScreen() { onFullScreen(window?.styleMask.contains(.fullScreen) == true) }

        @objc private func update() { onChange(window?.occlusionState.contains(.visible) == true) }
    }
}
