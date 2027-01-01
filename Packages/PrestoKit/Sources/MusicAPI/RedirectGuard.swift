import Foundation
import Metrics

/// Decide qué redirecciones se siguen. Las peticiones llevan el token de la cuenta, y al cambiar de servidor
/// URLSession quita `Authorization` pero deja las cabeceras propias, como `Music-User-Token`: sin esto, a quien
/// redirigiera la API le llegaría entero.
final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    static let shared = RedirectGuard()

    /// Solo al mismo sitio del que salió la petición o a otro de Apple, este siempre cifrado.
    static func follows(_ target: URL, from origin: URL) -> Bool {
        guard let host = target.host()?.lowercased(), let scheme = target.scheme?.lowercased() else { return false }
        if scheme == origin.scheme?.lowercased(), host == origin.host()?.lowercased(), target.port == origin.port { return true }
        return scheme == "https" && (host == "apple.com" || host.hasSuffix(".apple.com"))
    }

    /// Sin seguirla, la petición acaba con el 3xx, que el cliente trata como cualquier otro error del servidor.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        guard let origin = task.originalRequest?.url, let target = request.url, Self.follows(target, from: origin) else { return nil }
        return request
    }

#if !PRESTO_PUBLICA
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        NetworkLog.record(metrics, of: task)
    }
#endif
}
