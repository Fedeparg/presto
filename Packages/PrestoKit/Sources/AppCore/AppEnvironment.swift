import Engine
import Foundation
import Metrics
import MusicAPI
import PrestoUI
import Store
import VideoEngine

/// Token de usuario que da el sistema, pidiendo antes el permiso de Apple Music si hace falta.
struct SystemUserTokens: UserTokenProviding {
    let session = MusicSession()

    func userToken(developerToken: String, forceRefresh: Bool) async throws -> String {
        var access = session.access
        if access == .notDetermined { access = await session.requestAccess() }
        guard access == .authorized else { throw MusicAccessDenied() }
        return try await session.userToken(developerToken: developerToken, forceRefresh: forceRefresh)
    }
}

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
    let access: APIAccess
    /// No sincroniza hasta que se llama a `start()`: lo hace el arranque, con la primera página ya pintada.
    let library: LibraryService
    private let memoryPressure: MemoryPressureWatcher

    /// - Parameter environment: variables de entorno. `PRESTO_DATA_DIR` cambia la carpeta de datos,
    ///   para medir un arranque sin caché sin tocar los datos de verdad.
    /// - Parameter crossfade: el ajuste del fundido. Las pruebas dan uno que no toca las preferencias.
    /// - Parameter makeEngine: crea el motor con la primera reproducción. Las pruebas dan uno que no suena.
    init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        crossfade: CrossfadeSetting = .live(),
        makeEngine: @escaping @MainActor (WebDeveloperTokenProvider) -> PlayerEngine = { tokens in
            PlayerEngine(developerToken: { try await tokens.developerToken(replacing: nil) })
        }
    ) {
        let interval = Metrics.begin("launch.environment")
        paths = Self.paths(environment: environment)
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
        search = LiveSearchSource(access: access) { [pages] in pages.searchLibrary($0, limitPerKind: $1) }
        player = PlayerCoordinator(state: store.state) {
            let engine = makeEngine(developerTokens)
            crossfade.drive(engine)
            return engine
        }
        pages.player = player
        pages.forgetArtwork = { await ArtworkPipeline.removeAll() }
        videos = VideoCoordinator(player: player, access: access, state: store.state) { [access] forceRefresh in
            let storefront = try await access.ready().context.storefront
            let app = try await developerTokens.developerToken(replacing: nil)
            let user = try await userTokens.userToken(developerToken: app, forceRefresh: forceRefresh)
            return VideoSession(developerToken: app, userToken: user, storefront: storefront, recordsHistory: LaunchOptions.current.videoCheck == nil)
        }
        pages.videos = videos
        let editing = LibraryEditor.editing(environment)
        pages.editor = LibraryEditor(library: library, transport: AppLibraryTransport(access: access), editing: editing)
        let session = AccountSession()
        session.connect(tokens: userTokens, library: library)
        settings = SettingsModel(source: pages, crossfade: crossfade, libraryEditing: editing, session: session)
        let libraryStore = library.store
        player.lyrics = LyricsService(bar: player.bar, repository: LyricsRepository(access: access, cache: store.responses) {
            (try? libraryStore.song(id: $0))?.catalogID
        })
        ArtworkPipeline.configure(.init(directory: paths.caches.appendingPathComponent("Artwork", isDirectory: true)))
        memoryPressure = MemoryPressureWatcher(relief: MemoryRelief(
            releaseAnimatedArtwork: { MotionSettings.shared.relieveMemory() },
            purgeArtwork: { ArtworkPipeline.purgeMemoryCache() },
            releaseIdlePages: { [pages] in pages.releaseIdlePages() },
            releaseDatabaseCaches: { [store] in store.releaseMemory() }
        ))
        interval.end("\(store.opening)")
        // La primera fecha que se escribe carga los datos de idioma del sistema (unos 7 ms). Se hace
        // cuando la app ya está en pantalla, y no al abrir el primer álbum.
        Task.detached(priority: .background) {
            try? await Task.sleep(for: .seconds(1))
            _ = Strings.releaseDate("2000-01-01")
        }
    }

    private static func paths(environment: [String: String]) -> AppPaths {
        if let custom = environment["PRESTO_DATA_DIR"], !custom.isEmpty {
            let root = URL(fileURLWithPath: custom, isDirectory: true)
            let paths = AppPaths(support: root, caches: root.appendingPathComponent("Caches", isDirectory: true))
            try? FileManager.default.createDirectory(at: paths.caches, withIntermediateDirectories: true)
            return paths
        }
        if let standard = try? AppPaths.standard() { return standard }
        // Sin carpeta de datos (disco lleno, permisos) la app funciona igual, sin recordar nada.
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("Presto", isDirectory: true)
        try? FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        return AppPaths(support: temporary, caches: temporary)
    }
}
