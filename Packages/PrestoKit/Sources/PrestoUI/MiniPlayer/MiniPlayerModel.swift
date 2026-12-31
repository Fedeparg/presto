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
    /// Distingue la vigilancia de la letra en curso de las anteriores.
    @ObservationIgnored private var lyricsWatch = 0

    /// Mira a la última ventana principal que ha aparecido. Una ya cerrada no enseña ninguna letra.
    static let mainWindowShowsLyrics: @MainActor () -> Bool = {
        UIAutomation.root.map { $0.isLyricsVisible || $0.isLyricsFullScreen } ?? false
    }

    init(player: PlayerBarModel, isLyricsShownElsewhere: @escaping @MainActor () -> Bool = mainWindowShowsLyrics) {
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

    /// Al cerrar la sesión, la cola y la letra se quedan vacías: se cierran, como en la ventana principal.
    private func watchAccount() {
        withObservationTracking { _ = player.forgottenAccounts } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.close()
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

/// Una fuente sin páginas: en el minirreproductor no hay ninguna que abrir, ni canciones que no sean las de la
/// cola, que son cosa del reproductor.
private final class NoPages: PageSource {
    func cachedState(for route: Route) -> PageState? { nil }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func reload(_ route: Route) {}
    func prefetch(_ route: Route) {}
    func cachedSidebar() -> SidebarContents { SidebarContents() }
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func sidebarPins() -> AsyncStream<[SidebarPin]> { AsyncStream { $0.finish() } }
    func sidebarAccount() -> AsyncStream<SidebarAccount?> { AsyncStream { $0.finish() } }
    func motionVideo(for source: MotionSource) async -> URL? { nil }
    func pageResets() -> AsyncStream<Void> { AsyncStream { $0.finish() } }
    var pageGeneration: Int { 0 }

    func play(_ track: TrackRow, in route: Route) {}
    func playAll(in route: Route, shuffled: Bool) {}
    func play(_ card: MediaCard) {}
    func play(_ card: MediaCard, orElse others: [MediaCard]) {}
    func playNext(_ track: TrackRow, in route: Route) {}
    func playLast(_ track: TrackRow, in route: Route) {}
    func enqueue(_ card: MediaCard, next: Bool) {}
    func play(_ tracks: [TrackRow], from track: TrackRow?, shuffled: Bool, in route: Route, as arrangement: ListArrangement) {}
    func play(_ tracks: [TrackRow], in route: Route) {}
    func enqueue(_ tracks: [TrackRow], in route: Route, next: Bool) {}
    func prepare(_ track: TrackRow, in route: Route) {}
    func cancelPreparation(of track: TrackRow) {}

    /// Lo que ya lleve la canción.
    func links(of target: LibraryTarget) -> MusicLinks {
        guard case .track(let track, _) = target else { return MusicLinks() }
        return MusicLinks(album: track.albumRoute, artists: track.artists)
    }
    func findLinks(of target: LibraryTarget) async -> MusicLinks? { links(of: target) }
    func completeInfo(_ info: ItemInfo, of target: LibraryTarget) async -> ItemInfo { info }
    var canEditLibrary: Bool { false }
    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? { nil }
    func librarySelection(of tracks: [TrackRow], in route: Route) -> LibrarySelection { LibrarySelection() }
    func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) {}
    func editLibrary(_ command: LibraryCommand, on tracks: [TrackRow], in route: Route) {}
    var libraryRevision: LibraryRevision? { nil }
    func libraryNotices() -> AsyncStream<LibraryNotice> { AsyncStream { $0.finish() } }

    var favorites: FavoriteMarks? { nil }
    func loadFavorite(of track: TrackRow, at index: Int, in route: Route) {}
    func loadFavorite(ofArtist id: String) {}
    func loadFavorite(of card: MediaCard, at index: Int, among cards: [MediaCard]) {}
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
