import Foundation

/// Errores del cliente. La cancelación no es uno de ellos: se propaga como `CancellationError`.
public enum MusicAPIError: Error, Sendable {
    /// 401 o 403, después de haber probado con un token nuevo cuando tenía sentido.
    case unauthorized(AuthorizationFailure, APIErrorDetail?)
    /// 429 tras agotar los reintentos, o con una espera más larga de la que admite `RetryPolicy`.
    case rateLimited(retryAfter: TimeInterval?)
    case http(status: Int, detail: APIErrorDetail?)
    case transport(URLError)
    case decoding(String)
    case invalidRequest(String)
    /// No se pudo obtener el token de la app.
    case developerTokenUnavailable(any Error)
    /// No se pudo obtener el token de usuario, o no hay quien lo suministre.
    case userTokenUnavailable((any Error)?)
}

extension MusicAPIError {
    /// Así dice Apple que en una lista no hay nada, por ejemplo en una carpeta recién creada:
    /// «No related resources found for children».
    public var isEmptyList: Bool {
        if case .http(status: 404, let detail?) = self { detail.code == "40403" } else { false }
    }

    /// Apple no admite la petición tal como está hecha: repetirla daría lo mismo, y otra distinta puede valer. La
    /// sesión, los límites y los fallos de red o del servidor no cuentan.
    public var isRejectedRequest: Bool {
        if case .http(let status, _) = self { (400..<500).contains(status) && ![401, 403, 408, 429].contains(status) } else { false }
    }
}

public enum AuthorizationFailure: Sendable, Hashable {
    /// Token de app rechazado (401).
    case developerToken
    /// Token de usuario ausente, caducado o de otra cuenta (403 en `/v1/me/`).
    case userToken
    /// La respuesta habla de la suscripción.
    case subscription
    /// 403 por cualquier otro motivo.
    case forbidden
}

/// Primer error del cuerpo de la respuesta, tal como lo describe Apple.
public struct APIErrorDetail: Sendable, Hashable, Decodable {
    /// Casi siempre el mismo que el de la respuesta. El cliente web busca aquí algunos códigos.
    public let status: String?
    public let code: String?
    public let title: String?
    public let detail: String?

    init?(body: Data) {
        struct Envelope: Decodable { let errors: [APIErrorDetail] }
        guard let first = (try? JSONDecoder().decode(Envelope.self, from: body))?.errors.first else { return nil }
        self = first
    }

    public init(from decoder: any Decoder) throws {
        let fields = Fields(container: try decoder.container(keyedBy: JSONKey.self))
        status = fields.text("status") ?? (fields("status") as Int?).map(String.init)
        code = fields.text("code")
        title = fields.text("title")
        detail = fields.text("detail")
    }
}
