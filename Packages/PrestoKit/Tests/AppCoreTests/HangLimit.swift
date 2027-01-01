import Testing

/// Da por colgada la prueba que no acaba, como `.timeLimit`, pero contando vueltas en vez de minutos.
///
/// Todas las pruebas empiezan a la vez y se reparten un solo hilo principal, así que lo que tarda una depende de las demás y
/// de lo ocupado que esté el Mac: lo que sola son segundos, con las 880 y el Mac cargado pasaba de un minuto. Cada vuelta
/// (`turn`) espera en las mismas colas y se retrasa igual. Con el Mac libre, las de un cuelgue duran más o menos un minuto.
struct HangLimit: SuiteTrait, TestTrait, TestScoping {
    private static let turns = 4_000

    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        // El grupo no acaba sin la prueba, así que no se la lleva nadie a otra parte.
        try await withoutActuallyEscaping(function) { function in
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    for _ in 0..<Self.turns where !Task.isCancelled { await turn() }
                    if !Task.isCancelled { throw Hung() }
                }
                group.addTask { try await function() }
                defer { group.cancelAll() }
                try await group.next()
            }
        }
    }

    struct Hung: Error, CustomStringConvertible {
        var description: String { "No acaba: colgada tras \(HangLimit.turns) vueltas" }
    }
}

extension Trait where Self == HangLimit {
    static var hangLimit: HangLimit { HangLimit() }
}
