import Foundation
import Metrics
import MusicAPI
import Store

/// Ejecuta una receta contra la caché o contra la red.
enum RecipeRunner {
    struct CacheHit<Output: Sendable>: Sendable {
        let output: Output
        /// Antigüedad de la respuesta más vieja que se ha usado.
        let age: TimeInterval
        /// `false` si faltaba alguna respuesta y lo montado está incompleto.
        let isComplete: Bool
    }

    /// Lo que se puede montar solo con lo guardado. Es síncrona y no toca la red:
    /// se llama desde el hilo principal para pintar en el primer fotograma.
    static func cached<Recipe: PageRecipe>(_ recipe: Recipe, context: APIContext, cache: ResponseCache) -> CacheHit<Recipe.Output>? {
        var progress = recipe.start()
        var oldest: TimeInterval = 0
        var isComplete = false
        while true {
            let steps = recipe.pendingSteps(after: progress, context: context)
            if steps.isEmpty {
                isComplete = true
                break
            }
            var absorbed = 0
            for step in steps {
                guard let hit = saved(step.request, in: cache) else { continue }
                guard (try? recipe.absorb(hit.body, step: step.id, into: &progress)) != nil else { continue }
                absorbed += 1
                oldest = max(oldest, hit.age)
            }
            if absorbed == 0 { break }
        }
        guard let output = recipe.output(from: progress) else { return nil }
        return CacheHit(output: output, age: oldest, isComplete: isComplete)
    }

    private static func saved(_ request: RawRequest, in cache: ResponseCache) -> CachedResponse? {
        if let hit = try? cache.response(forKey: request.cacheKey) { return hit }
        return request.formerKey.flatMap { try? cache.response(forKey: $0) }
    }

    /// Pide a la red todo lo que necesita la receta, con hasta `concurrency` peticiones a la vez,
    /// y guarda cada respuesta en la caché. `report` recibe lo montado tras cada respuesta.
    ///
    /// Corre fuera del hilo principal: decodificar una respuesta grande cuesta varios milisegundos.
    @concurrent
    static func load<Recipe: PageRecipe>(
        _ recipe: Recipe,
        client: MusicAPIClient,
        context: APIContext,
        cache: ResponseCache,
        concurrency: Int = 4,
        report: @Sendable (Recipe.Output) async -> Void = { _ in }
    ) async throws -> Recipe.Output? {
        var progress = recipe.start()
        // Si la cuenta cambia a mitad, lo que se haya pedido con la anterior no se guarda.
        let ticket = cache.ticket()
        while true {
            let steps = recipe.pendingSteps(after: progress, context: context)
            if steps.isEmpty { break }
            try await withThrowingTaskGroup(of: (step: RecipeStep, result: Result<Data, any Error>).self) { group in
                var remaining = steps.makeIterator()
                func launch(_ step: RecipeStep) {
                    group.addTask {
                        let interval = Metrics.begin("api.request", step.request.cacheKey)
                        do {
                            let body = try await step.request.fetch(client)
                            interval.end("\(body.count / 1024) KB")
                            return (step, .success(body))
                        } catch let error as MusicAPIError where step.canBeEmpty && error.isEmptyList {
                            interval.end("empty")
                            return (step, .success(Data(#"{"data":[]}"#.utf8)))
                        } catch where step.isOptional && !(error is CancellationError) {
                            interval.end("optional failed")
                            return (step, .failure(error))
                        }
                    }
                }
                for _ in 0..<max(concurrency, 1) {
                    guard let step = remaining.next() else { break }
                    launch(step)
                }
                while let done = try await group.next() {
                    do {
                        let body = try done.result.get()
                        try recipe.absorb(body, step: done.step.id, into: &progress)
                        save(body, forKey: done.step.request.cacheKey, in: cache, ticket: ticket)
                    } catch where done.step.isOptional {
                        // Mejor lo de la última vez que nada.
                        if saved(done.step.request, in: cache).flatMap({ try? recipe.absorb($0.body, step: done.step.id, into: &progress) }) == nil {
                            recipe.skip(done.step.id, in: &progress)
                        }
                    }
                    if let output = recipe.output(from: progress) { await report(output) }
                    if let step = remaining.next() { launch(step) }
                }
            }
        }
        return recipe.output(from: progress)
    }

    /// Guarda en una tarea aparte: si el usuario sale de la página y se cancela la carga, lo que
    /// ya se ha descargado se guarda igualmente.
    private static func save(_ body: Data, forKey key: String, in cache: ResponseCache, ticket: ResponseCache.Ticket) {
        Task.detached(priority: .utility) { try? await cache.store(body, forKey: key, ticket: ticket) }
    }
}
