import AppKit
import Engine
import Foundation
import Metrics
import MusicAPI
import PrestoUI
import Store
import VideoEngine
import os

/// Todo lo que vive mientras la app está abierta: rutas, base de datos, cliente, biblioteca y fuente de páginas.
@MainActor
public final class AppEnvironment {
    public static let shared = AppEnvironment()

    public let paths: AppPaths
    public let store: LocalStore
    public let pages: LivePageSource
    public let search: LiveSearchSource
    public let player: PlayerCoordinator
    public let videos: VideoCoordinator
    /// Lo que enseña la ventana de Ajustes.
    public let settings: SettingsModel
    private let session: AccountSession
    /// Permiso, cuenta y primera sincronización: lo que se enseña mientras no se puede entrar.
    public let firstRun: FirstRunModel
    /// Dónde se buscan los conciertos de Inicio.
    let concerts: ConcertLocation
    let access: APIAccess
    /// No sincroniza hasta que se llama a `start()`: lo hace el arranque, con la primera página ya pintada.
    let library: LibraryService
    private let memoryPressure: MemoryPressureWatcher
    /// New versions of Presto. It asks nothing until `start()`.
    let updates: UpdateCoordinator

    /// Qué se suelta, y de dónde, cuando el sistema avisa de que queda poca memoria.
    /// - Parameters `motion` y `purgeArtwork`: las pruebas dan los suyos, porque los de la app son de todo el proceso.
    static func memoryRelief(
        pages: LivePageSource, store: LocalStore, motion: MotionSettings = .shared,
        purgeArtwork: @escaping @MainActor () -> Void = { ArtworkPipeline.purgeMemoryCache() }
    ) -> MemoryRelief {
        MemoryRelief(
            releaseAnimatedArtwork: { motion.relieveMemory() },
            purgeArtwork: purgeArtwork,
            releaseIdlePages: { [pages] in pages.releaseIdlePages() },
            releaseDatabaseCaches: { [store] in store.releaseMemory() }
        )
    }

    /// - Parameter folder: solo para las pruebas: su carpeta de datos. No basta con darles `PRESTO_DATA_DIR`, que en la
    ///   compilación de publicación no existe: abrirían los datos de verdad.
    /// - Parameter environment: variables de entorno. En la compilación de publicación no cambian nada.
    /// - Parameter crossfade: el ajuste del fundido. Las pruebas dan uno que no toca las preferencias.
    /// - Parameter configureArtwork: solo para las pruebas, que comparten la canalización de carátulas.
    /// - Parameters `session` y `forgetArtwork`: la sesión de Ajustes y el borrado de las imágenes guardadas. Las
    ///   pruebas dan los suyos, que no tocan las preferencias ni las carátulas de verdad.
    /// - Parameter concerts: dónde buscar conciertos. Las pruebas dan uno sin las preferencias ni la ubicación de verdad.
    /// - Parameter makeEngine: crea el motor con la primera reproducción. Las pruebas dan uno que no suena.
    init(
        folder: URL? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        crossfade: CrossfadeSetting = .live(),
        session: AccountSession = AccountSession(),
        concerts: ConcertLocation = .live(),
        forgetArtwork: @escaping @MainActor () async -> Void = { await ArtworkPipeline.removeAll() },
        configureArtwork: (ArtworkPipeline.Configuration) -> Void = { ArtworkPipeline.configure($0) },
        makeEngine: @escaping @MainActor (WebDeveloperTokenProvider) -> PlayerEngine = { tokens in
            PlayerEngine(developerToken: { try await tokens.developerToken(replacing: nil) })
        }
    ) {
        let interval = Metrics.begin("launch.environment")
        paths = folder.map(AppPaths.inside) ?? Self.paths(environment: environment)
        store = LocalStore.open(at: paths.database)
        let developerTokens = WebDeveloperTokenProvider(cacheFile: paths.developerToken)
        let tokenWatch = UserTokenWatch()
        let userTokens = WatchedUserTokens(base: SessionUserTokens(base: SystemUserTokens()), watch: tokenWatch)
        // Lo que permite esta ejecución. Lo que haya elegido el usuario en Ajustes lo mira `LibraryEditor`.
        let allowsWrites = LibraryEditor.writesAllowed(environment)
        access = APIAccess(state: store.state) { context in
            MusicAPIClient(developerTokens: developerTokens, userTokens: userTokens, storefront: context?.storefront, language: context?.language, allowsWrites: allowsWrites)
        }
        library = LibraryService(store: store.library, transport: AppLibraryTransport(access: access), tokens: tokenWatch)
        pages = LivePageSource(access: access, cache: store.responses, library: library)
        let recents = RecentSearches.stored(in: store.state)
        search = LiveSearchSource(access: access, recents: recents) { [pages] in pages.searchLibrary($0, limitPerKind: $1) }
        player = PlayerCoordinator(state: store.state) {
            let engine = makeEngine(developerTokens)
            crossfade.drive(engine)
            engine.inputDelay = Self.inputDelay
            return engine
        }
        pages.player = player
        pages.forgetArtwork = forgetArtwork
        pages.playCounts.read = PlayedSong.inSystemLibrary
        pages.forgetSearches = { recents.forget() }
        videos = VideoCoordinator(player: player, access: access, state: store.state) { [access] forceRefresh in
            try await access.videoSession(forceRefresh: forceRefresh, developerTokens: developerTokens, userTokens: userTokens, recordsHistory: LaunchOptions.current.recordsVideoHistory)
        }
        pages.videos = videos
        let editing = LibraryEditor.editing(environment)
        pages.editor = LibraryEditor(library: library, transport: AppLibraryTransport(access: access), editing: editing)
        session.connect(tokens: userTokens, library: library)
        self.session = session
        updates = .live(folder: paths.updates, environment: environment) { [player, videos] in
            player.bar.nowPlaying?.isPlaying == true || videos.video.phase == .playing
        }
        settings = SettingsModel(source: pages, crossfade: crossfade, libraryEditing: editing, concerts: concerts, automaticUpdates: updates.model.automatic, session: session)
        self.concerts = concerts
        if let fixed = ConcertLocation.fixedSearch(environment) {
            pages.searchConcerts(fixed)
        } else {
            pages.searchConcerts(concerts.search)
            concerts.onChange = { [pages] in pages.searchConcerts($0) }
        }
        firstRun = .live(session: session, developerTokens: developerTokens, userTokens: userTokens, access: access, library: library)
        let libraryStore = library.store
        player.lyrics = LyricsService(bar: player.bar, repository: LyricsRepository(access: access, cache: store.responses) {
            (try? libraryStore.song(id: $0))?.catalogID
        })
        player.findSong = { [access] id in
            guard MusicID.isCatalogNumber(id), let song = try? await access.ready().client.fetch(.catalogSongs(ids: [id])).data.first else { return nil }
            return DisplayMapper.track(.song(song), showsArtwork: true, showsNumber: false)
        }
        player.connectAutoplay(SimilarSongs(access: access, library: libraryStore).sources)
        pages.mixer = LibraryMixer(library: libraryStore, state: store.state, player: player)
        let caches = paths.caches
        configureArtwork(.init(
            directory: caches.appendingPathComponent("Artwork", isDirectory: true), libraryDirectory: caches.appendingPathComponent("LibraryArtwork", isDirectory: true)
        ) { [library] in
            try await library.freshArtworkAddress(replacing: $0)
        })
        pages.keepArtwork = { [player] in
            ArtworkPipeline.keepLibrary({ try libraryStore.artworks().compactMap(LibraryMapper.artwork) }, unless: { player.bar.nowPlaying?.isLoading == true })
        }
        memoryPressure = MemoryPressureWatcher(relief: Self.memoryRelief(pages: pages, store: store))
        interval.end("\(store.opening)")
        // La primera fecha que se escribe carga los datos de idioma del sistema (unos 7 ms). Se hace
        // cuando la app ya está en pantalla, y no al abrir el primer álbum.
        Task.detached(priority: .background) {
            try? await Task.sleep(for: .seconds(1))
            _ = Strings.releaseDate("2000-01-01")
        }
    }

    /// Segundos desde la pulsación que se está atendiendo, también los que haya esperado a que la app la recoja. Las de hace
    /// más de un segundo son de otra cosa: desde el Centro de Control o sola, la app sigue teniendo la última.
    private static func inputDelay() -> Double {
        guard let event = NSApp?.currentEvent else { return 0 }
        let delay = ProcessInfo.processInfo.systemUptime - event.timestamp
        return 0..<1 ~= delay ? delay : 0
    }

    /// Con la primera página ya pintada. Desde entonces, al volver a Presto se mira si toca leer otra vez la ubicación, y
    /// si sigue habiendo permiso para Apple Music.
    func startConcerts() {
        concerts.refresh()
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) {
                self?.concerts.refresh()
                // Mientras no se miraba, el permiso se ha podido retirar en Ajustes del Sistema.
                Task.detached(priority: .utility) { MusicSession().refreshAccess() }
            }
        }
    }

    /// Con la primera página ya pintada.
    func warmUpPlayer() {
        // Apretar el botón del ratón es la primera noticia de un clic. No se queda con él: solo mira.
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [player] event in
            MainActor.assumeIsolated { player.mouseDown() }
            return event
        }
#if !PRESTO_PUBLICA
        // Para medir el primer clic sin esto.
        if ProcessInfo.processInfo.environment["PRESTO_COLD_PLAYER"] == "1" { return }
#endif
        Task { [player, session] in
            await PlayerWarmUp.run(player, isAllowed: { MusicSession().access == .authorized }, isSignedOut: { session.isSignedOut })
        }
    }

    /// La carpeta de datos que pide quien abre la app con `PRESTO_DATA_DIR`, para medir un arranque sin caché
    /// sin tocar los datos de verdad. En la de publicación, ninguna: movería la base de datos a donde diga otro.
    static func customPaths(_ environment: [String: String]) -> AppPaths? {
#if !PRESTO_PUBLICA
        if let custom = environment["PRESTO_DATA_DIR"], !custom.isEmpty {
            return .inside(URL(fileURLWithPath: custom, isDirectory: true))
        }
#endif
        return nil
    }

    private static func paths(environment: [String: String]) -> AppPaths {
        if let custom = customPaths(environment) { return custom }
        do { return try AppPaths.standard() } catch {
            // Sin carpeta de datos (disco lleno, permisos) la app funciona igual, sin recordar nada. Si alguien
            // pregunta por qué la biblioteca se lee entera en cada arranque, la respuesta está aquí.
            Logger(subsystem: "app.presto.Presto", category: "Store").error("Sin carpeta de datos; se usa una temporal: \(error)")
        }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("Presto", isDirectory: true)
        try? FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        return AppPaths(support: temporary, caches: temporary)
    }
}
