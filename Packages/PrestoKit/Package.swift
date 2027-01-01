// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PrestoKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "AppCore", targets: ["AppCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
        .package(url: "https://github.com/kean/Nuke.git", from: "12.8.0"),
    ],
    targets: [
        // Medición: intervalos con os_signpost y memoria. Sin dependencias.
        .target(name: "Metrics"),
        // Cliente de la API de Apple Music, modelos y token de la app. Solo Foundation.
        .target(name: "MusicAPI", dependencies: ["Metrics"]),
        // Letras: analizador del TTML de Apple Music y modelo de tiempos. Solo Foundation.
        .target(name: "Lyrics"),
        // SQLite: caché de respuestas y, más adelante, biblioteca local.
        .target(name: "Store", dependencies: ["Metrics", .product(name: "GRDB", package: "GRDB.swift")]),
        // Sincronización de la biblioteca: de la API a SQLite.
        .target(name: "LibrarySync", dependencies: ["Metrics", "MusicAPI", "Store"]),
        // MusicKit nativo: permiso, token de usuario y reproductor. No depende de la API.
        .target(name: "Engine", dependencies: ["Metrics"]),
        // Videoclips: MusicKit JS en una vista web, que es la única vía para ver la imagen. Lo único que usa WebKit.
        .target(name: "VideoEngine", dependencies: ["Metrics"]),
        // Looks for new versions of the app on GitHub, checks who signed them and installs them. No UI.
        .target(name: "Updates"),
        // Pantallas y componentes. No conoce la API: trabaja con modelos de presentación.
        .target(name: "PrestoUI", dependencies: ["Metrics", "Lyrics", .product(name: "Nuke", package: "Nuke")], resources: [.process("Resources")]),
        // Une API, caché, motor e interfaz.
        .target(name: "AppCore", dependencies: ["Metrics", "MusicAPI", "Lyrics", "Store", "LibrarySync", "Engine", "VideoEngine", "Updates", "PrestoUI"], resources: [.process("Resources")]),
        // Interfaz con datos de mentira, para desarrollarla sin red ni cuenta.
        .executableTarget(name: "UIPreview", dependencies: ["PrestoUI", "Metrics", "Lyrics"]),
        // Pruebas del reproductor contra el Apple Music real. Mide y escribe un registro.
        .executableTarget(name: "EngineProbe", dependencies: ["Engine", "Metrics"]),

        // Signs a release with the same code that the app checks it with. Scripts/release.sh runs it.
        .executableTarget(name: "UpdateSigner", dependencies: ["Updates"]),

        .testTarget(name: "MetricsTests", dependencies: ["Metrics"]),
        // El servidor HTTP de mentira lo comparten las pruebas del cliente y las de la app.
        .target(name: "HTTPTestSupport", path: "Tests/HTTPTestSupport"),
        .testTarget(name: "MusicAPITests", dependencies: ["HTTPTestSupport", "MusicAPI"], resources: [.copy("Fixtures")]),
        .testTarget(name: "LyricsTests", dependencies: ["Lyrics"], resources: [.copy("Fixtures")]),
        .testTarget(name: "StoreTests", dependencies: ["Store"]),
        // Biblioteca de Apple Music de mentira, compartida por los tests de LibrarySync y AppCore.
        .target(name: "LibraryTestSupport", dependencies: ["LibrarySync", "MusicAPI"], path: "Tests/LibraryTestSupport"),
        .testTarget(name: "LibrarySyncTests", dependencies: ["LibraryTestSupport", "LibrarySync", "Metrics", "MusicAPI", "Store"]),
        // Las carátulas generadas y el catálogo inventado de las capturas públicas.
        .testTarget(name: "UIPreviewTests", dependencies: ["UIPreview", "PrestoUI", "Lyrics"]),
        // Preferencias que no dejan archivos en ~/Library/Preferences, para las pruebas de la interfaz y de la app.
        .target(name: "PreferencesTestSupport", path: "Tests/PreferencesTestSupport"),
        .testTarget(name: "PrestoUITests", dependencies: ["PreferencesTestSupport", "PrestoUI", "Lyrics"]),
        // El reproductor de mentira lo comparten las pruebas del motor y las del coordinador.
        .target(name: "EngineTestSupport", dependencies: ["Engine"], path: "Tests/EngineTestSupport"),
        .testTarget(name: "AppCoreTests", dependencies: ["AppCore", "HTTPTestSupport", "LibrarySync", "LibraryTestSupport", "MusicAPI", "Store", "PrestoUI", "Engine", "EngineTestSupport", "PreferencesTestSupport", "Updates", "VideoEngine", "Lyrics", .product(name: "GRDB", package: "GRDB.swift")]),
        // An app with no window that updates itself, and the tests that publish versions of it on a server on this Mac.
        .executableTarget(name: "UpdateTestApp", dependencies: ["Updates"], path: "Tests/UpdateTestApp"),
        .testTarget(name: "UpdatesTests", dependencies: ["Updates", "UpdateSigner", "UpdateTestApp"]),
        .testTarget(name: "VideoEngineTests", dependencies: ["VideoEngine"]),
        .testTarget(name: "EngineTests", dependencies: ["Engine", "EngineTestSupport"]),
    ],
    swiftLanguageModes: [.v6]
)
