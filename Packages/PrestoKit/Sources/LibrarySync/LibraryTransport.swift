import Foundation
import MusicAPI

/// De dónde salen los datos de la sincronización. `MusicAPIClient` ya lo cumple.
///
/// Los reintentos, los límites de peticiones y la renovación de tokens son cosa de quien lo
/// implementa: un error que llegue aquí se da por definitivo y detiene la sincronización. Al
/// cancelar la tarea tiene que lanzar `CancellationError` cuanto antes.
public protocol LibraryTransport: Sendable {
    /// Bytes de la respuesta a una petición GET.
    func data<Response>(for request: APIRequest<Response>) async throws -> Data
}

extension MusicAPIClient: LibraryTransport {}
