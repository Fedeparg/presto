// Aparte de `PlayerBackend.swift` porque esa variable global de MusicKit solo se puede tocar con `@preconcurrency`, y allí
// quitaría la comprobación de que el reproductor no sale del hilo principal.
@preconcurrency import MusicKit

/// Token de app para MusicKit. Sin cuenta de desarrollador el framework no puede pedir el
/// suyo, así que se le da el mismo que usa nuestro cliente de la API.
///
/// `@unchecked`: solo guarda un cierre `@Sendable` que no cambia, y el compilador no lo da por bueno porque
/// hereda de una clase de Apple que no está marcada como `Sendable`.
final class ExternalTokenProvider: MusicUserTokenProvider, MusicDeveloperTokenProvider, @unchecked Sendable {
    private let token: @Sendable () async throws -> String

    /// `MusicDataRequest.tokenProvider` es una variable global sin proteger: se cambia una vez, al crear el motor.
    @MainActor
    static func install(_ token: @escaping @Sendable () async throws -> String) {
        MusicDataRequest.tokenProvider = ExternalTokenProvider(token)
    }

    init(_ token: @escaping @Sendable () async throws -> String) {
        self.token = token
        super.init()
    }

    func developerToken(options: MusicTokenRequestOptions) async throws -> String { try await token() }
}
