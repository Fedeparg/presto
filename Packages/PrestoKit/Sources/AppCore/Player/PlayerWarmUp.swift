import CoreGraphics
import Engine
import Foundation
import Metrics

/// Arranca el reproductor del sistema antes de la primera canción de la sesión, que si no espera a que lo haga: unos 200 ms, y
/// en el hilo principal. Conectarlo no suena, no activa el audio ni pone a Presto en el Centro de Control: eso pasa al sonar
/// (visto en el registro del sistema, `docs/fases/fase-10-paron.md`).
@MainActor
enum PlayerWarmUp {
    /// Lo que se deja pasar con la primera página ya pintada, que es cuando más hay que hacer.
    static let delay = Duration.milliseconds(1500)
    /// Cuánto tiene que llevar el usuario sin tocar nada: mientras se conecta, la ventana no atiende.
    static let quietTime = 0.4
    static let step = Duration.milliseconds(200)

    /// - Parameters:
    ///   - isAllowed: hay cuenta con la que reproducir. Sin ella no se arranca nada.
    ///   - idleTime: segundos desde la última vez que se tocó el teclado o el ratón.
    static func run(
        _ player: PlayerCoordinator, isAllowed: @MainActor () -> Bool, idleTime: @MainActor () -> Double = systemIdleTime,
        sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async {
        guard (try? await sleep(delay)) != nil else { return }
        // Poner algo o pasar el ratón por una canción lo arranca antes.
        while !player.hasEngine {
            guard isAllowed() else { return }
            if idleTime() >= quietTime { return player.warmUp() }
            guard (try? await sleep(step)) != nil else { return }
        }
    }

    /// De todo el Mac, y sin pedir permiso: solo dice cuánto hace, no qué se tocó.
    static func systemIdleTime() -> Double {
        // «Cualquier evento» no tiene nombre en Swift (`kCGAnyInputEventType`).
        CGEventType(rawValue: ~0).map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) } ?? .infinity
    }
}
