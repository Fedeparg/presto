import AppKit
import SwiftUI

/// Deja libre la barra de herramientas encima del panel lateral: los botones y el campo de la página acaban donde la página,
/// como en Música.
///
/// La barra es de la ventana entera y SwiftUI no la parte por el borde de `inspector` ni deja poner nada detrás del campo de
/// `searchable`. Un accesorio vacío del ancho del panel, al final de la barra de título, le quita ese sitio: el sistema
/// recoloca todo lo demás, y encoge el campo si no cabe.
struct PanelTitlebarRoom: View {
    let root: RootModel
    @Environment(\.textScale) private var textScale

    var body: some View { Room(width: root.isPanelVisible ? root.panelWidth(textScale: textScale) : 0) }

    private struct Room: NSViewRepresentable {
        let width: CGFloat

        func makeNSView(context: Context) -> Finder { Finder() }
        func updateNSView(_ view: Finder, context: Context) { view.accessory.room = width }
        static func dismantleNSView(_ view: Finder, coordinator: ()) { view.accessory.removeFromParent() }
    }

    private final class Finder: NSView {
        let accessory = Accessory()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // En una sin barra de título, el sistema cierra la app.
            if let window, window.styleMask.contains(.titled), accessory.view.window !== window { window.addTitlebarAccessoryViewController(accessory) }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    final class Accessory: NSTitlebarAccessoryViewController {
        /// Lo que mide el panel.
        var room: CGFloat = 0 { didSet { resize() } }
        /// «Ahora suena» tapa el panel, y el hueco le correría el volumen hacia dentro. Lo dice `NowPlayingMotion` en la misma
        /// vuelta en la que esconde la barra: por SwiftUI podía llegar un fotograma después que el volumen.
        var isCovered = false { didSet { resize() } }

        private func resize() {
            let width = isCovered ? 0 : room
            if view.frame.width != width { view.setFrameSize(NSSize(width: width, height: view.frame.height)) }
        }

        init() {
            super.init(nibName: nil, bundle: nil)
            view = Empty()
            layoutAttribute = .trailing
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    }

    /// Lo que hay debajo, como el volumen con la letra a pantalla completa, se tiene que poder pulsar. La vista en la que el
    /// sistema la mete se queda los clics aunque esté vacía: escondida no, y sigue ocupando su sitio.
    private final class Empty: NSView {
        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            superview?.isHidden = true
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
