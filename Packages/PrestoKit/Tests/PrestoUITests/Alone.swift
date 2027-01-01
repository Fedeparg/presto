import Testing

/// Las pruebas que lo llevan van de una en una entre todas, también las de grupos distintos; las demás siguen a la vez.
///
/// Es para las que montan vistas o escuchan lo que dicen: los repintados contados, los botones de las tarjetas a la
/// vista sin ratón, la página que se está moviendo y los avisos de VoiceOver son uno para todo el proceso, y una prueba
/// veía lo que había puesto otra. `.serialized` solo pone en fila a las de su grupo.
struct Alone: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        await Turns.shared.take()
        do {
            try await function()
            await Turns.shared.pass()
        } catch {
            await Turns.shared.pass()
            throw error
        }
    }

    private actor Turns {
        static let shared = Turns()
        private var isTaken = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func take() async {
            guard isTaken else { return isTaken = true }
            await withCheckedContinuation { waiting.append($0) }
        }

        /// El turno pasa de mano en mano, por orden de llegada.
        func pass() {
            if waiting.isEmpty { isTaken = false } else { waiting.removeFirst().resume() }
        }
    }
}

extension Trait where Self == Alone {
    static var alone: Alone { Alone() }
}
