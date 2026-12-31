import MusicAPI
import VideoEngine

extension APIAccess {
    /// Los tokens con los que se abre un vídeo.
    ///
    /// La página del vídeo habla con Apple sin pasar por el cliente de la API y no dice cuál de los dos
    /// tokens le han rechazado. Con `forceRefresh` se hace antes una petición mínima: si el malo es el de la
    /// app, Apple contesta 401 y el cliente lo renueva. Darlo por malo sin preguntar cambiaría uno bueno.
    func videoSession(forceRefresh: Bool, developerTokens: any DeveloperTokenProviding, userTokens: any UserTokenProviding, recordsHistory: Bool) async throws -> VideoSession {
        let ready = try await ready()
        if forceRefresh {
            _ = try? await ready.client.fetch(.userStorefront)
            try Task.checkCancellation()
        }
        let app = try await developerTokens.developerToken(replacing: nil)
        let user = try await userTokens.userToken(developerToken: app, forceRefresh: forceRefresh)
        return VideoSession(developerToken: app, userToken: user, storefront: ready.context.storefront, recordsHistory: recordsHistory)
    }
}
