import Foundation
import Metrics
import MusicAPI
import Store

/// Un dato pequeño de la barra lateral que no está en la biblioteca local, como los
/// fijados, la cuenta o cuál de las playlists es la de favoritas.
///
/// Vive en la caché de respuestas: al arrancar sale de ahí, sin red. Pedirlo otra vez es cosa de
/// `refresh()`, que se llama cuando la primera página ya está pintada.
@MainActor
final class SidebarDetail<Recipe: PageRecipe> where Recipe.Output: Equatable {
    private let name: String
    private let recipe: Recipe
    /// Lo que se enseña cuando no se sabe nada: al cambiar de cuenta, o si Apple no responde.
    private let empty: Recipe.Output
    private let access: APIAccess
    private let cache: ResponseCache
    private var value: Recipe.Output?
    private var savedAt: Date?
    private var isCacheRead = false
    private var download: Task<Void, Never>?
    /// Algo ha cambiado en Apple con la descarga en marcha: esa salió antes, y puede volver sin saberlo.
    private var isAskedAgain = false
    /// Se ha pedido con una descarga en marcha. Si sale bien, vale para los dos; si falla, hay que volver a probar: pudo
    /// salir sin red, y ya la hay.
    private var isAskedMeanwhile = false
    /// Fallos seguidos y cuándo se puede volver a pedir.
    private var failures = 0
    private var retryAt: Date?
    private let now: () -> Date
    private let subscribers = Broadcast<Recipe.Output>()
    /// Lo último que se ha enseñado.
    private var shown: Recipe.Output?

    /// Sabiendo esto no hace falta volver a preguntar, aunque algo haya cambiado mientras llegaba.
    var isFinal: (Recipe.Output) -> Bool = { _ in false }
    /// Avisa de cada valor nuevo que llega de la red.
    var onChange: (() -> Void)?
    /// Avisa de cada respuesta de Apple, aunque diga lo mismo, con el momento en que se pidió.
    var onResponse: ((Date) -> Void)?
    /// Cómo se enseña lo que ha dicho Apple. Si cambia, `presentAgain()`.
    var present: (Recipe.Output) -> Recipe.Output = { $0 }

    init(name: String, recipe: Recipe, empty: Recipe.Output, access: APIAccess, cache: ResponseCache, now: @escaping () -> Date = { Date() }) {
        self.name = name
        self.recipe = recipe
        self.empty = empty
        self.access = access
        self.cache = cache
        self.now = now
    }

    /// Lo último que se sabe. No toca la red.
    func current() -> Recipe.Output? {
        if !isCacheRead, let context = access.context {
            isCacheRead = true
            if let hit = RecipeRunner.cached(recipe, context: context, cache: cache), hit.isComplete {
                value = hit.output
                savedAt = now().addingTimeInterval(-hit.age)
                // Puede ser lo que está trayendo la descarga en marcha, que se guarda antes de entregarse: al
                // llegar ya no sería nuevo, y quien escucha se quedaría sin enterarse.
                send(present(hit.output))
            }
        }
        return value.map(present)
    }

    private func send(_ output: Recipe.Output) {
        shown = output
        subscribers.send(output)
    }

    /// Lo que se enseña ya no es lo mismo, aunque Apple no haya dicho nada nuevo.
    func presentAgain() {
        guard let output = current(), output != shown else { return }
        send(output)
    }

    /// Primero lo guardado, si hay; después, cada cambio.
    func subscribe() -> AsyncStream<Recipe.Output> {
        shown = current()
        return subscribers.stream(startingWith: shown)
    }

    /// Lo pide a Apple si lo que hay ha caducado. Si falla, se sigue viendo lo guardado y no se insiste
    /// en cada vuelta: se espera cada vez más.
    /// - Parameter force: aunque lo que hay no haya caducado, porque Apple puede tener ya algo nuevo.
    func refresh(force: Bool = false) {
        _ = current()
        if force { askAgainIfDownloading() }
        guard download == nil else { return isAskedMeanwhile = true }
        guard force || (isStale && retryAt.map { now() >= $0 } != false) else { return }
        let requestedAt = now()
        download = Task { [weak self, name, recipe, access, cache] in
            let interval = Metrics.begin("sidebar.detail", name)
            var output: Recipe.Output?
            var failure: (any Error)?
            var wasAsked = false
            do {
                let ready = try await access.ready()
                wasAsked = true
                output = try await RecipeRunner.load(recipe, client: ready.client, context: ready.context, cache: cache)
                interval.end("ok")
            } catch {
                failure = error
                interval.end("error")
            }
            // Cancelada: ya es de otra cuenta.
            guard let self, !Task.isCancelled else { return }
            download = nil
            if let output { receive(output, requestedAt: requestedAt) } else { failed(failure, wasAsked: wasAsked) }
            let (isAskedAgain, isAskedMeanwhile) = (isAskedAgain, isAskedMeanwhile)
            (self.isAskedAgain, self.isAskedMeanwhile) = (false, false)
            if isAskedAgain, value.map(isFinal) != true { refresh(force: true) } else if isAskedMeanwhile, output == nil { refresh() }
        }
    }

    /// Si hay una descarga en marcha, se pide otra vez al acabar. Sin ella no hace nada.
    func askAgainIfDownloading() {
        if download != nil { isAskedAgain = true }
    }

    /// Olvida lo que se sabía: la cuenta es otra, o no hay sesión. Cancela también lo que se esté pidiendo,
    /// que es de la anterior.
    func reset() {
        download?.cancel()
        download = nil
        (isAskedAgain, isAskedMeanwhile) = (false, false)
        value = nil
        savedAt = nil
        (failures, retryAt) = (0, nil)
        isCacheRead = false
        send(empty)
    }

    private var isStale: Bool {
        guard let savedAt else { return true }
        return now().timeIntervalSince(savedAt) > Double(recipe.freshness.components.seconds)
    }

    /// Un cuarto de hora y luego una hora. Lo que caduca antes, como los fijados, siempre un cuarto de hora.
    func wait(afterFailures failures: Int) -> TimeInterval {
        let longest = min(3600, max(900, Double(recipe.freshness.components.seconds)))
        return min(900 * pow(4, Double(max(failures, 1) - 1)), longest)
    }

    /// - Parameter wasAsked: `false` si no se sabe ni de qué tienda es la cuenta y no se ha llegado a pedir.
    private func failed(_ error: (any Error)?, wasAsked: Bool) {
        // Solo cuenta si Apple ha contestado que no; si no, se pide en cuanto se pueda.
        if wasAsked, Self.reachedApple(error) {
            failures += 1
            retryAt = now().addingTimeInterval(wait(afterFailures: failures))
        }
        if value == nil { send(empty) }
    }

    /// `false` sin conexión, o si el sistema no ha dado un token porque no hay sesión.
    private static func reachedApple(_ error: (any Error)?) -> Bool {
        switch error as? MusicAPIError {
        case .transport(let failure)?:
            ![.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff].contains(failure.code)
        case .userTokenUnavailable?, .developerTokenUnavailable?: false
        default: true
        }
    }

    private func receive(_ output: Recipe.Output, requestedAt: Date) {
        savedAt = now()
        (failures, retryAt) = (0, nil)
        isCacheRead = true
        let isNew = output != value
        value = output
        onResponse?(requestedAt)
        if isNew { send(present(output)) } else { presentAgain() }
        if isNew { onChange?() }
    }
}
