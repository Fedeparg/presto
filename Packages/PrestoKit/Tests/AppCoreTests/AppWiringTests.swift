import Foundation
@testable import PrestoUI
import Store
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
        let preferences = "presto.tests.\(UUID().uuidString)", wipes = Shared(0)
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
}
