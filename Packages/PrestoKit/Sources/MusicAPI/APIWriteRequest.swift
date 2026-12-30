import Foundation

/// Método de una petición que cambia algo en la cuenta.
public enum APIWriteMethod: String, Sendable, Hashable {
    case post = "POST", put = "PUT", patch = "PATCH", delete = "DELETE"
}

/// Respuesta de la que no se usa nada: muchas escrituras contestan sin cuerpo.
public struct NoContent: Decodable, Sendable, Hashable {}

/// Petición que escribe en la cuenta del usuario. Es un tipo aparte de `APIRequest` para que nada
/// que solo lea (la caché, la sincronización) pueda enviar una por error.
///
/// `MusicAPIClient` solo las envía si se creó con `allowsWrites: true`.
public struct APIWriteRequest<Response: Decodable & Sendable>: Hashable, Sendable {
    public let method: APIWriteMethod
    /// Ruta y parámetros, con la misma codificación que las lecturas.
    let target: APIRequest<NoContent>
    /// Cuerpo JSON, con las claves ordenadas.
    public let body: Data?

    public var path: String { target.path }
    public var parameters: [APIParameter] { target.parameters }
    /// Ruta con la consulta ya codificada.
    public var pathAndQuery: String { target.cacheKey }

    init(_ method: APIWriteMethod, path: String, parameters: [String: String] = [:], body: (any Encodable)? = nil) {
        self.method = method
        target = APIRequest(path: path, parameters: parameters)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Los cuerpos son estructuras de cadenas y booleanos: no pueden fallar al codificarse.
        self.body = body.map { try! encoder.encode($0) }
    }

    /// Decodifica la respuesta. Las escrituras que no devuelven cuerpo no se deben decodificar.
    public func decode(_ data: Data) throws -> Response {
        try MusicAPIDecoder.decode(Response.self, from: data)
    }
}

/// Se ha intentado escribir con las escrituras desactivadas. No se ha enviado nada.
public struct LibraryWritesDisabled: Error, Sendable, Hashable {
    public init() {}
}
