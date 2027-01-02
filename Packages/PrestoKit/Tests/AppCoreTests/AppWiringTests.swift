import Foundation
import GRDB
import PreferencesTestSupport
import SQLite3
@testable import PrestoUI
@testable import Store
import Testing
@testable import AppCore

/// Lo que une `AppEnvironment` y no se vería en ninguna otra prueba si se perdiera. Con su carpeta, sus
/// preferencias y sin arrancar la sincronización: ni red, ni cuenta, ni los datos de verdad.
@MainActor
@Suite struct AppWiringTests {
    private func withApp(
        environment: [String: String] = [:], knowsStorefront: Bool = false,
        _ body: (AppEnvironment, AccountSession, Shared<Int>) async throws -> Void
    ) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "AppCoreTests-\(UUID())")
        let preferences = ScratchPreferences.name(), wipes = Shared(0)
        defer {
            try? FileManager.default.removeItem(at: folder)
            UserDefaults(suiteName: preferences)?.removePersistentDomain(forName: preferences)
        }
        // Con la tienda ya guardada, el cliente se crea sin preguntarle nada a Apple.
        if knowsStorefront {
            let store = LocalStore.open(at: AppPaths.inside(folder).database)
            try store.state.set(testContext, for: .apiContext)
            try store.flushBlocking()
        }
        let session = AccountSession(defaults: UserDefaults(suiteName: preferences)!)
        let app = AppEnvironment(folder: folder, environment: environment, session: session, forgetArtwork: { wipes.withLock { $0 += 1 } }, configureArtwork: { _ in })
        try await body(app, session, wipes)
    }

    @Test(arguments: [(["PRESTO_ALLOW_LIBRARY_WRITES": "0"], false), (["PRESTO_EDIT_CHECK": "/tmp/salida"], false), ([:], true)])
    func theClientIsBornWithTheWritesThatThisRunAllows(environment: [String: String], allows: Bool) async throws {
        try await withApp(environment: environment, knowsStorefront: true) { app, _, _ in
            // Antes de pedir el cliente: sin tienda guardada se le preguntaría a Apple.
            try #require(app.access.context == testContext)
            #expect(try await app.access.ready().client.allowsWrites == allows)
        }
    }

    @Test func forgettingTheAccountErasesTheArtwork() async throws {
        try await withApp { app, _, wipes in
            let forget = try #require(app.library.willForgetAccount)
            await forget(.another)
            #expect(wipes.withLock { $0 } == 1)
        }
    }

    /// Lo que se ha buscado es de la cuenta: con ella abierta aguanta un cierre de la app y, al cerrarla, no queda ni en el disco.
    @Test(arguments: [(LibraryService.AccountChange.closed, 0), (.another, 0), (.unknown(isNewToken: false), 1)])
    func theRecentSearchesBelongToTheAccount(change: LibraryService.AccountChange, left: Int) async throws {
        try await withApp { app, _, _ in
            let recents = try #require(app.search.recents), state = app.store.state
            recents.add(RecentSearch(TrackRow(id: "1", title: "Canción", artist: "Alguien"), isLibrary: false))
            #expect(await eventually { state.value(for: .recentSearches).count == 1 })
            #expect(RecentSearches.stored(in: state).items == recents.items)
            let forget = try #require(app.library.didForgetAccount)
            await forget(change)
            #expect(recents.items.count == left)
            #expect(await eventually { state.value(for: .recentSearches).count == left })
        }
    }

    /// Like the rest of the account: not even in the parts of the file that are no longer used. One at a time: erasing either
    /// of them cleans the whole file.
    @Test(arguments: [true, false]) func theRecentSearchesAndTheMixesLeaveNoTraceInTheFile(isMix: Bool) async throws {
        try await withApp { app, _, _ in
            let recents = try #require(app.search.recents), file = try #require(app.store.fileURL).path
            func isInTheFile() -> Bool {
                ["", "-wal"].contains { (try? Data(contentsOf: URL(filePath: file + $0)))?.range(of: Data("Zarzamora".utf8)) != nil }
            }
            if isMix {
                try app.store.state.set(LibraryMixer.Memory(seeds: ["i.Zarzamora"], songs: ["i.Zarzamora"]), for: .libraryMix)
            } else {
                recents.add(RecentSearch(TrackRow(id: "1", title: "Zarzamora", artist: "Alguien"), isLibrary: false))
            }
            #expect(await eventually(isInTheFile))
            let forget = try #require(app.library.didForgetAccount)
            await forget(.closed)
            #expect(await eventually { !isInTheFile() })
        }
    }

    /// De una en una: lo último que se guarda es lo último que se ha abierto.
    @Test func theRecentSearchesAreSavedInOrder() async throws {
        let state = LocalStore.inMemory().state, recents = RecentSearches.stored(in: state)
        for id in 0..<200 { recents.add(RecentSearch(TrackRow(id: "\(id)", title: "Canción", artist: "Alguien"), isLibrary: false)) }
        #expect(await eventually { state.value(for: .recentSearches).first?.id == "199" })
        #expect(state.value(for: .recentSearches) == recents.items)
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    @Test func theSettingsSessionIsConnected() async throws {
        try await withApp { _, session, _ in
            #expect(session.onChange != nil)
        }
    }

    @Test func shortMemoryReachesTheArtworkAndThePages() async throws {
        try await withApp { app, _, _ in
            let motion = MotionSettings(environment: [:]), purges = Shared(0)
            let relief = AppEnvironment.memoryRelief(pages: app.pages, store: app.store, motion: motion, purgeArtwork: { purges.withLock { $0 += 1 } })
            _ = app.pages.cachedState(for: .shelf(id: "s", title: "Fila"))
            try #require(app.pages.loadedRouteCount == 1)
            relief.relieve(.critical)
            #expect(motion.isMemoryShort && purges.withLock { $0 } == 1 && app.pages.loadedRouteCount == 0)
        }
    }

    /// Lo que ocupan las consultas que guarda la conexión de escritura, preguntado a SQLite. Va detrás de lo que
    /// esa conexión tenga pendiente, así que no hay que esperar a nada. (Lo de sus páginas no vale: el SQLite del
    /// sistema da la misma cifra después de soltarlas.)
    @Test func shortMemoryReachesTheDatabase() async throws {
        func statementBytes(_ store: LocalStore) throws -> Int32 {
            try store.connection.writer.writeWithoutTransaction { db in
                var current: Int32 = 0, highest: Int32 = 0
                #expect(sqlite3_db_status(db.sqliteConnection, SQLITE_DBSTATUS_STMT_USED, &current, &highest, 0) == SQLITE_OK)
                return current
            }
        }
        try await withApp(knowsStorefront: true) { app, _, _ in
            let relief = AppEnvironment.memoryRelief(pages: app.pages, store: app.store, motion: MotionSettings(environment: [:]), purgeArtwork: {})
            try await app.store.connection.writer.write { _ = try $0.cachedStatement(sql: "SELECT 1") }
            relief.relieve(.warning)
            #expect(try statementBytes(app.store) > 0, "con el aviso leve no se toca")
            relief.relieve(.critical)
            #expect(try statementBytes(app.store) == 0)
        }
    }
}
