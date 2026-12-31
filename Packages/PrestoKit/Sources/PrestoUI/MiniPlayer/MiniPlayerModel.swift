import Foundation
import Observation

/// Estado de la ventana del minirreproductor. Lo que suena no está aquí: es el mismo
/// `PlayerBarModel` de la ventana principal. Vive lo que está abierta la ventana.
@MainActor
@Observable
final class MiniPlayerModel {
    @ObservationIgnored let player: PlayerBarModel
    private(set) var panel: MiniPlayerPanel?
    var isVolumeExpanded = false

    /// La vista de la letra pide el estado de una ventana (`RootModel`) para saber si se ve. Este no
    /// se arranca nunca: no tiene páginas, ni vigila el teclado, ni pide nada.
    @ObservationIgnored let host: RootModel
    /// La ventana principal también enseña la letra. Al cerrarla aquí no hay que quitársela.
    @ObservationIgnored private let isLyricsShownElsewhere: @MainActor () -> Bool
    /// La ventana principal, que es la que sabe qué se puede hacer con la canción que suena.
    @ObservationIgnored let songs: @MainActor () -> RootModel?
    /// Distingue la vigilancia de la letra en curso de las anteriores.
    @ObservationIgnored private var lyricsWatch = 0

    /// Mira a la última ventana principal que ha aparecido. Una ya cerrada no enseña ninguna letra.
    static let mainWindowShowsLyrics: @MainActor () -> Bool = {
        UIAutomation.root.map { $0.isLyricsVisible || $0.isLyricsFullScreen } ?? false
    }

    init(player: PlayerBarModel, isLyricsShownElsewhere: @escaping @MainActor () -> Bool = mainWindowShowsLyrics, songs: @escaping @MainActor () -> RootModel? = { UIAutomation.root }) {
        self.songs = songs
        self.player = player
        self.isLyricsShownElsewhere = isLyricsShownElsewhere
        host = RootModel(source: NoPages(), initialRoute: .home, player: player, isDebugPanelVisible: false)
        watchAccount()
    }

    var canShowLyrics: Bool { player.canOpenLyrics }

    func canToggle(_ panel: MiniPlayerPanel) -> Bool {
        // Lo abierto siempre se puede cerrar, aunque ya no suene nada.
        self.panel == panel || (panel == .lyrics ? canShowLyrics : player.summary.hasContent)
    }

    func toggle(_ panel: MiniPlayerPanel) {
        guard canToggle(panel) else { return }
        show(self.panel == panel ? nil : panel)
    }

    /// La ventana se cierra.
    func close() { show(nil) }

    // MARK: Avisos

    /// Lo que ha pasado con las órdenes de «…», si no se puede ver en la ventana principal.
    var notices: LibraryEditingModel { host.editing }

    /// Los sigue hasta que se cancele la tarea. La ventana principal deja de hacerlo al cerrarse, y con ella
    /// cerrada es cuando más se usa esta.
    func followNotices() async {
        guard let notices = songs()?.source.libraryNotices() else { return }
        for await notice in notices { show(notice) }
    }

    /// Con la principal tapada o minimizada, aquí se ve y lo sigue diciendo ella: VoiceOver lo dice una vez.
    private func show(_ notice: LibraryNotice) {
        let main = songs(), isSpokenThere = main?.editing.isFollowing == true
        guard !isSpokenThere || main?.isWindowVisible == false else { return }
        notices.show(notice, isSpoken: !isSpokenThere)
    }

    /// Al cerrar la sesión, la cola y la letra se quedan vacías: se cierran, como en la ventana principal.
    private func watchAccount() {
        withObservationTracking { _ = player.forgottenAccounts } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.close()
                self.notices.dismissNotice()
                self.watchAccount()
            }
        }
    }

    private func show(_ new: MiniPlayerPanel?) {
        let old = panel
        guard new != old else { return }
        panel = new
        lyricsWatch += 1
        if new == .lyrics {
            player.setLyricsPresented(true)
            watchLyrics(lyricsWatch)
        } else if old == .lyrics, !isLyricsShownElsewhere() {
            player.setLyricsPresented(false)
        }
    }

    /// Hay una sola letra para las dos ventanas, y la principal la suelta al cerrar su panel o al
    /// cerrarse ella. Si aquí se sigue viendo, se vuelve a pedir.
    private func watchLyrics(_ watch: Int) {
        withObservationTracking {
            _ = player.lyrics.state
            _ = player.lyrics.entryID
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.lyricsWatch == watch else { return }
                self.player.setLyricsPresented(true)
                self.watchLyrics(watch)
            }
        }
    }
}

/// Una fuente sin páginas.
private final class NoPages: PageSource {
    func cachedState(for route: Route) -> PageState? { nil }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
}

/// El minirreproductor abierto, si lo está. Aquí y no en un `@State` de su ventana: SwiftUI conserva
/// lo último que hubo en el de una ventana cerrada, y el modelo no se soltaría.
@MainActor
@Observable
final class MiniPlayerPresence {
    static let shared = MiniPlayerPresence()

    private(set) var model: MiniPlayerModel?
    var isOpen: Bool { model != nil }
    /// Trae la ventana principal. Solo existe con el minirreproductor abierto.
    @ObservationIgnored private var openMainWindow: (@MainActor () -> Void)?

    func open(player: PlayerBarModel, openMainWindow: @escaping @MainActor () -> Void) {
        guard model == nil else { return }
        model = MiniPlayerModel(player: player)
        self.openMainWindow = openMainWindow
    }

    func close() {
        model?.close()
        model = nil
        openMainWindow = nil
    }

    /// Devuelve si se ha encargado de ello.
    func showMainWindow() -> Bool {
        guard let openMainWindow else { return false }
        openMainWindow()
        return true
    }
}
