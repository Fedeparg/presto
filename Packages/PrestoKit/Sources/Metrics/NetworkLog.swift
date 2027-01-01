// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import Foundation
import os

/// Registro de red para medir: con `PRESTO_NETWORK_LOG=/ruta.jsonl`, una línea por petición con sus fases, y las
/// medidas de `Metrics` entre medias, para ver qué se esperaba en cada momento.
///
/// No apunta nada que diga quién es el usuario ni qué escucha: de la dirección solo queda la forma de la ruta
/// (`/v1/catalog/{tienda}/albums/{id}`), sin parámetros, y de las cabeceras, las de caché y compresión de la respuesta.
public enum NetworkLog {
    public struct Entry: Codable, Sendable, Equatable {
        /// Milisegundos desde que se creó el registro hasta que se creó la tarea.
        public var at: Double
        public var kind: String
        public var host: String
        public var status: Int
        public var proto: String
        public var reused: Bool
        /// Desde que se crea la tarea hasta que `URLSession` empieza con ella.
        public var queue: Double
        public var dns: Double
        /// Abrir la conexión, con el cifrado incluido.
        public var connect: Double
        public var tls: Double
        public var send: Double
        /// Desde que sale la petición hasta el primer byte: lo que piensa el servidor más un viaje de ida y vuelta.
        public var wait: Double
        public var download: Double
        public var total: Double
        public var sentBytes: Int64
        /// Tal como viaja, comprimido.
        public var receivedBytes: Int64
        public var decodedBytes: Int64
        public var encoding: String
        public var cacheControl: String
        public var hasETag: Bool
        /// Lo que dice el servidor intermedio: si la respuesta salió de su caché.
        public var edge: String
        public var error: String?
    }

    /// Para las sesiones que no tienen quien las mire, como la de las carátulas.
    public final class Observer: NSObject, URLSessionTaskDelegate {
        public func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            NetworkLog.record(metrics, of: task)
        }
    }

    private struct Sample: Codable { var at: Double; var name: String; var detail: String; var ms: Double }

    private static let origin = Date()
    private static let file: OSAllocatedUnfairLock<FileHandle>? = {
        guard let path = ProcessInfo.processInfo.environment["PRESTO_NETWORK_LOG"], !path.isEmpty,
              FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let handle = FileHandle(forWritingAtPath: path) else { return nil }
        return OSAllocatedUnfairLock(uncheckedState: handle)
    }()

    public static var isOn: Bool { file != nil }

    /// Se llama desde `urlSession(_:task:didFinishCollecting:)`.
    public static func record(_ metrics: URLSessionTaskMetrics, of task: URLSessionTask) {
        guard isOn, let entry = entry(metrics, of: task) else { return }
        write(entry)
    }

    static func sample(name: String, detail: String, milliseconds: Double) {
        guard isOn else { return }
        write(Sample(at: elapsed(since: origin, Date()) - milliseconds, name: name, detail: shape(ofDetail: detail), ms: milliseconds))
    }

    private static func write(_ value: some Encodable) {
        guard let file, var line = try? JSONEncoder().encode(value) else { return }
        line.append(UInt8(ascii: "\n"))
        file.withLock { [line] in try? $0.write(contentsOf: line) }
    }

    private static func entry(_ metrics: URLSessionTaskMetrics, of task: URLSessionTask) -> Entry? {
        guard let last = metrics.transactionMetrics.last, let url = last.request.url else { return nil }
        func span(_ start: Date?, _ end: Date?) -> Double { start.flatMap { start in end.map { elapsed(since: start, $0) } } ?? 0 }
        let response = last.response as? HTTPURLResponse
        func header(_ name: String) -> String { response?.value(forHTTPHeaderField: name) ?? "" }
        let interval = metrics.taskInterval
        return Entry(
            at: elapsed(since: origin, interval.start), kind: shape(of: url), host: url.host() ?? "", status: response?.statusCode ?? 0,
            proto: last.networkProtocolName ?? "", reused: last.isReusedConnection, queue: span(interval.start, last.fetchStartDate),
            dns: span(last.domainLookupStartDate, last.domainLookupEndDate), connect: span(last.connectStartDate, last.connectEndDate),
            tls: span(last.secureConnectionStartDate, last.secureConnectionEndDate), send: span(last.requestStartDate, last.requestEndDate),
            wait: span(last.requestEndDate, last.responseStartDate), download: span(last.responseStartDate, last.responseEndDate),
            total: interval.duration * 1000, sentBytes: last.countOfRequestHeaderBytesSent + last.countOfRequestBodyBytesSent,
            receivedBytes: last.countOfResponseBodyBytesReceived, decodedBytes: last.countOfResponseBodyBytesAfterDecoding,
            encoding: header("Content-Encoding"), cacheControl: header("Cache-Control"), hasETag: !header("ETag").isEmpty,
            edge: header("X-Cache").split(separator: " ").first.map(String.init) ?? "", error: task.error.map { "\(($0 as NSError).code)" }
        )
    }

    private static func elapsed(since start: Date, _ end: Date) -> Double { end.timeIntervalSince(start) * 1000 }

    // MARK: Solo la forma

    /// La ruta con los identificadores y la tienda tapados. De una imagen, solo el tamaño que se ha pedido.
    static func shape(of url: URL) -> String {
        let parts = url.path().split(separator: "/").map(String.init)
        if let size = parts.last, size.wholeMatch(of: /\d+x\d+[a-zA-Z0-9.-]*/) != nil { return "imagen " + size }
        if url.host()?.contains("music.apple.com") != true { return "otra" }
        return shape(ofPath: url.path())
    }

    static func shape(ofPath path: String) -> String {
        var previous = ""
        return path.prefix { $0 != "?" }.split(separator: "/").reduce(into: "") { shape, part in
            defer { previous = String(part) }
            let isStore = ["catalog", "editorial"].contains(previous) || (previous == "recommendations" && part.count == 2)
            shape += "/" + (isStore ? "{tienda}" : isWord(part) ? String(part) : "{id}")
        }
    }

    /// `albums`, `view`, `v1`. Un identificador lleva cifras, puntos o mayúsculas.
    private static func isWord(_ part: Substring) -> Bool { part == "v1" || part.allSatisfy { $0 == "-" || $0.isASCII && $0.isLowercase } }

    /// «GET /v1/me/library/albums/l.abc · HTTP 200» o «album:123 · hit», sin lo que identifica.
    static func shape(ofDetail detail: String) -> String {
        detail.split(separator: " ", omittingEmptySubsequences: false).map { word in
            if let slash = word.firstIndex(of: "/") { return word[..<slash] + shape(ofPath: String(word[slash...])) }
            return String(word.prefix { $0 != ":" })
        }.joined(separator: " ")
    }
}
#endif
