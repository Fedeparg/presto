import Foundation
import Metrics
import MusicAPI
import Store

extension StateKey where Value == APIContext? {
    /// Tienda e idioma del último arranque. Con ellos se lee la caché antes de tocar la red.
    static let apiContext = StateKey("api.context", default: nil)
}

/// Da el cliente de la API ya configurado con la tienda y el idioma de la cuenta.
///
/// La primera vez hay que preguntarle la tienda a Apple (una petición). Después se
/// recuerda entre arranques y el cliente está listo sin red.
@MainActor
final class APIAccess {
    struct Ready: Sendable {
        let client: MusicAPIClient
        let context: APIContext
    }

    enum Failure: Error { case noStorefront }

    private let state: StateStore
    private let preferredLanguages: [String]
    private let makeClient: @Sendable (APIContext?) -> MusicAPIClient
    private var current: Ready?
    private var bootstrap: Task<Ready, any Error>?
    private var didVerify = false

    /// Tienda e idioma conocidos; `nil` hasta que termina el primer arranque con red y al cerrar la sesión.
    private(set) var context: APIContext?

    /// Se llama cuando la cuenta ha cambiado de tienda: lo que hay en memoria ya no vale.
    var onContextChange: (@MainActor () -> Void)?

    init(state: StateStore, preferredLanguages: [String] = Locale.preferredLanguages, makeClient: @escaping @Sendable (APIContext?) -> MusicAPIClient) {
        self.state = state
        self.preferredLanguages = preferredLanguages
        self.makeClient = makeClient
        context = state.value(for: .apiContext)
    }

    /// Cliente listo para usar. Solo toca la red la primera vez que se abre la app.
    func ready() async throws -> Ready {
        if let current { return current }
        if let context {
            let ready = Ready(client: makeClient(context), context: context)
            current = ready
            return ready
        }
        if let bootstrap { return try await bootstrap.value }
        let task = Task {
            let ready = try await self.discover()
            self.bootstrap = nil
            return ready
        }
        bootstrap = task
        do { return try await task.value } catch {
            if bootstrap == task { bootstrap = nil }
            throw error
        }
    }

    /// La sesión se ha cerrado: ni en memoria ni en disco queda de qué tienda era.
    func forget() {
        bootstrap?.cancel()
        bootstrap = nil
        current = nil
        context = nil
        didVerify = false
        state.remove(.apiContext)
    }

    /// Comprueba, una vez por arranque, que la tienda guardada sigue siendo la de la cuenta.
    /// Devuelve `true` si ha cambiado.
    /// - Parameter again: aunque ya se haya comprobado, porque la cuenta es otra.
    @discardableResult
    func verifyStorefront(again: Bool = false) async -> Bool {
        guard again || !didVerify, let known = context, let client = current?.client else { return false }
        didVerify = true
        guard let fresh = try? await Self.context(from: client, preferredLanguages: preferredLanguages) else {
            // Sin respuesta no se ha comprobado nada: se vuelve a preguntar en la vuelta siguiente.
            didVerify = false
            return false
        }
        guard fresh != known, context == known else { return false }
        Metrics.event("api.storefrontChanged")
        adopt(fresh)
        onContextChange?()
        return true
    }

    private func discover() async throws -> Ready {
        let interval = Metrics.begin("api.discoverStorefront")
        defer { interval.end() }
        let fresh = try await Self.context(from: makeClient(nil), preferredLanguages: preferredLanguages)
        try Task.checkCancellation()
        didVerify = true
        return adopt(fresh)
    }

    @discardableResult
    private func adopt(_ fresh: APIContext) -> Ready {
        context = fresh
        try? state.set(fresh, for: .apiContext)
        let ready = Ready(client: makeClient(fresh), context: fresh)
        current = ready
        return ready
    }

    private static func context(from client: MusicAPIClient, preferredLanguages: [String]) async throws -> APIContext {
        guard let storefront = try await client.fetch(.userStorefront).data.first else { throw Failure.noStorefront }
        let language = LanguageChooser.choose(preferred: preferredLanguages, supported: storefront.supportedLanguageTags, fallback: storefront.defaultLanguageTag)
        return APIContext(storefront: storefront.id, language: language)
    }
}
