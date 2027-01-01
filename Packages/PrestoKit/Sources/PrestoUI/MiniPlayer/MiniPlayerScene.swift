import SwiftUI

/// La ventana del minirreproductor. Cerrada no existe: ni vistas, ni relojes, ni carátula.
public struct MiniPlayerScene: Scene {
    public static let id = "mini-player"
    /// Identificador de la ventana principal, con la que se alterna.
    public static let mainWindowID = "main"
    static let placeKey = "miniPlayer.place"

    private let player: PlayerBarModel
    private let opensAtLaunch: Bool

    /// - Parameters:
    ///   - player: el mismo que el de la ventana principal.
    ///   - opensAtLaunch: abrirla al arrancar, para las capturas.
    public init(player: PlayerBarModel, opensAtLaunch: Bool = false) {
        self.player = player
        self.opensAtLaunch = opensAtLaunch
    }

    /// Con solo el minirreproductor abierto, un clic en el icono del Dock no trae la principal: para el
    /// sistema ya hay una ventana. Lo llama el delegado de la app; devuelve si se ha encargado de ello.
    @MainActor
    public static func showMainWindow() -> Bool { MiniPlayerPresence.shared.showMainWindow() }

    public var body: some Scene {
        Window(L10n.miniPlayer.text, id: Self.id) { MiniPlayerWindow(player: player) }
            .windowStyle(.hiddenTitleBar)
            // El tamaño lo decide el contenido: solo se puede estirar, a lo alto, con un panel abierto.
            .windowResizability(.contentSize)
            .defaultLaunchBehavior(opensAtLaunch ? .presented : .suppressed)
            .restorationBehavior(.disabled)
            // Sus órdenes las pone `WindowMenu`, con los nombres y los atajos de Música.
            .commandsRemoved()
    }
}

/// Crea el modelo al aparecer la ventana y lo suelta al cerrarla.
struct MiniPlayerWindow: View {
    let player: PlayerBarModel

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ZStack {
            if let model = MiniPlayerPresence.shared.model { MiniPlayerView(model: model, hasTitleBar: true).focusedSceneValue(model) } else { MiniPlayerRoom() }
        }
        .windowResizeAnchor(.top)
        .background { WindowPlacer(key: MiniPlayerScene.placeKey) }
        .background { OpeningFocus() }
        .background { TextSizeAlternateKey() }
        .modifier(TextSizing())
        .onAppear {
            MiniPlayerPresence.shared.open(player: player) { [openWindow] in openWindow(id: MiniPlayerScene.mainWindowID) }
        }
        .onDisappear { MiniPlayerPresence.shared.windowClosed(main: UIAutomation.root) }
    }
}

/// El sitio de lo que aún no ha llegado. El modelo se crea al aparecer la ventana, y sin esto el sistema la colocaba midiendo cero
/// de ancho, pegada al borde derecho: al llegar el contenido crecía hacia los dos lados y se quedaba medio fuera de la pantalla.
private struct MiniPlayerRoom: View {
    @AppStorage(MiniPlayerSettings.hidesArtworkKey) private var hidesArtwork = false
    @Environment(\.textScale) private var textScale

    var body: some View {
        let metrics = MiniPlayerMetrics(textScale: textScale)
        Color.clear.frame(width: metrics.width, height: hidesArtwork ? metrics.thumbnailSide + 36 : metrics.width).modifier(UnderTitleBar(hasToolbar: false, startsKnown: true))
    }
}
