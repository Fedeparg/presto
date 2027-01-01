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

    /// Con la letra a pantalla completa no se ve el panel, y el hueco le correría el volumen hacia dentro.
    private var hasRoom: Bool { root.isPanelVisible && !root.isLyricsFullScreen }

    var body: some View { Room(width: hasRoom ? root.panelWidth(textScale: textScale) : 0) }

    private struct Room: NSViewRepresentable {
        let width: CGFloat

        func makeNSView(context: Context) -> Finder { Finder() }
        func updateNSView(_ view: Finder, context: Context) { view.accessory.width = width }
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
        var width: CGFloat {
            get { view.frame.width }
            set { if width != newValue { view.setFrameSize(NSSize(width: newValue, height: view.frame.height)) } }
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
