import Observation
import SwiftUI

/// «Ahora suena» en su propia ventana, como al pulsar la carátula con ⌘ en Música: la principal se queda como está. Cerrada
/// no existe, como la del minirreproductor.
public struct NowPlayingScene: Scene {
    public static let id = "now-playing"

    private let player: PlayerBarModel

    /// - Parameter player: el mismo que el de la ventana principal.
    public init(player: PlayerBarModel) { self.player = player }

    public var body: some Scene {
        Window(L10n.nowPlaying.text, id: Self.id) { NowPlayingWindow(player: player) }
            .windowStyle(.hiddenTitleBar)
            .windowToolbarStyle(.unified)
            .windowResizability(.contentMinSize)
            .defaultSize(Self.size)
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
            .commandsRemoved()
    }

    static let placeKey = "nowPlaying.place"
    static let minimum = CGSize(width: 760, height: 480)
    /// La primera vez. Después, la que le haya dado el usuario.
    static let size = CGSize(width: 1100, height: 700)
}

/// Crea el modelo al aparecer la ventana y lo suelta al cerrarla.
private struct NowPlayingWindow: View {
    let player: PlayerBarModel

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        ZStack {
            if let model = NowPlayingPresence.shared.model { NowPlayingWindowView(model: model).focusedSceneValue(model) }
        }
        .frame(minWidth: NowPlayingScene.minimum.width, maxWidth: .infinity, minHeight: NowPlayingScene.minimum.height, maxHeight: .infinity)
        .background { WindowPlacer(key: NowPlayingScene.placeKey, size: NowPlayingScene.size) }
        .background { OpeningFocus() }
        .background { TextSizeAlternateKey() }
        .modifier(TextSizing())
        .onAppear {
            NowPlayingPresence.shared.open(player: player) { [openWindow] in openWindow(id: MiniPlayerScene.mainWindowID) }
        }
        // Sin cuenta no queda nada que enseñar. Si la música sigue, sí. Aquí y no en la vista de dentro: SwiftUI guarda estos
        // cierres después de cerrar la ventana, y se quedarían con el modelo.
        .onChange(of: player.forgottenAccounts) { if !player.summary.hasContent { dismissWindow(id: NowPlayingScene.id) } }
        .onDisappear { NowPlayingPresence.shared.close() }
    }
}

struct NowPlayingWindowView: View {
    let model: NowPlayingWindowModel

    var body: some View {
        LyricsFullScreen(player: model.player, root: model.host, songs: model.songs(), isInWindow: true)
            .toolbar { [player = model.player] in
                ToolbarSpacer(.flexible, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) { FullScreenVolume(player: player) }.sharedBackgroundVisibility(.hidden)
            }
            .toolbar(removing: .title)
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            // Es oscura siempre, también sus botones y sus menús.
            .preferredColorScheme(.dark)
            .background { WindowVisibilityReader { [host = model.host] in if !UIAutomation.ignoresOcclusion { host.isWindowVisible = $0 } } }
    }
}

/// Estado de la ventana. Lo que suena no está aquí: es el mismo `PlayerBarModel` de la principal.
@MainActor
@Observable
final class NowPlayingWindowModel {
    @ObservationIgnored let player: PlayerBarModel
    /// Lo que la letra y la cola preguntan de su ventana: si se ve y cuál de las dos está puesta. No se arranca nunca.
    @ObservationIgnored let host: RootModel
    /// La ventana principal, que es la que sabe qué se puede hacer con la canción que suena.
    @ObservationIgnored let songs: @MainActor () -> RootModel?

    init(player: PlayerBarModel, songs: @escaping @MainActor () -> RootModel? = { UIAutomation.root }) {
        self.player = player
        self.songs = songs
        host = RootModel(source: NoPages(), initialRoute: .home, player: player, isDebugPanelVisible: false)
        if !player.summary.mayHaveLyrics { host.fullScreenPanel = .queue }
        player.setLyricsPresented(true, by: .nowPlayingWindow)
    }

    /// La ventana se cierra.
    func close() { player.setLyricsPresented(false, by: .nowPlayingWindow) }
}

/// La ventana abierta, si lo está. Aquí y no en un `@State` suyo, por lo mismo que `MiniPlayerPresence`.
@MainActor
@Observable
final class NowPlayingPresence {
    static let shared = NowPlayingPresence()

    private(set) var model: NowPlayingWindowModel?
    /// Trae la ventana principal. Solo existe con esta abierta.
    @ObservationIgnored private(set) var openMainWindow: (@MainActor () -> Void)?

    func open(player: PlayerBarModel, openMainWindow: @escaping @MainActor () -> Void) {
        guard model == nil else { return }
        model = NowPlayingWindowModel(player: player)
        self.openMainWindow = openMainWindow
    }

    func close() {
        model?.close()
        (model, openMainWindow) = (nil, nil)
    }
}
