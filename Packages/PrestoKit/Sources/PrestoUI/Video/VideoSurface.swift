import AppKit
import SwiftUI

/// Pone en la ventana la vista donde se pinta el vídeo y sigue si está a pantalla completa.
///
/// AppKit porque SwiftUI no sabe ninguna de las dos cosas: la vista web que da el motor es una `NSView`, y en
/// macOS no hay forma de pedir ni de leer la pantalla completa.
struct VideoSurface: NSViewRepresentable {
    let video: VideoPlayerModel

    func makeNSView(context: Context) -> Host { Host(video: video) }
    func updateNSView(_ host: Host, context: Context) { host.show(video.surface) }
    static func dismantleNSView(_ host: Host, coordinator: ()) { host.show(nil) }

    final class Host: NSView {
        private let video: VideoPlayerModel

        init(video: VideoPlayerModel) {
            self.video = video
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        func show(_ surface: NSView?) {
            guard subviews.first !== surface else { return }
            subviews.forEach { $0.removeFromSuperview() }
            guard let surface else { return }
            surface.frame = bounds
            surface.autoresizingMask = [.width, .height]
            addSubview(surface)
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            NotificationCenter.default.removeObserver(self)
            guard let newWindow else { return }
            newWindow.collectionBehavior.insert(.fullScreenPrimary)
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(fullScreenChanged), name: name, object: newWindow)
            }
        }

        @objc private func fullScreenChanged() { video.isFullScreen = window?.styleMask.contains(.fullScreen) == true }
    }
}

extension VideoPlayerModel {
    public func toggleFullScreen() { surface?.window?.toggleFullScreen(nil) }
}
