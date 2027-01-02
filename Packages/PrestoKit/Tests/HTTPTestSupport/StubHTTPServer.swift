import Foundation
import Synchronization

/// Lo que contesta un servidor de mentira a una petición.
package struct StubReply: Sendable {
    package var status: Int
    package var headers: [String: String]
    package var body: Data
    package var failure: URLError.Code?
    package var delay: TimeInterval
    /// No llega hasta que se abre: para lo que tiene que pasar después de otra cosa, tarde lo que tarde.
    package var gate: Gate?

    package init(
        status: Int = 200, headers: [String: String] = [:], body: Data = Data(#"{"data":[]}"#.utf8),
        failure: URLError.Code? = nil, delay: TimeInterval = 0, gate: Gate? = nil
    ) {
        (self.status, self.headers, self.body, self.failure, self.delay, self.gate) = (status, headers, body, failure, delay, gate)
    }

    package static func json(_ object: Any) -> StubReply { StubReply(body: try! JSONSerialization.data(withJSONObject: object)) }
    package static let offline = StubReply(failure: .notConnectedToInternet)
}

/// Retiene respuestas hasta que la prueba las suelta.
package final class Gate: Sendable {
    private let state = Mutex<(isOpen: Bool, waiting: [@Sendable () -> Void])>((false, []))

    package init() {}

    fileprivate func whenOpen(_ action: @escaping @Sendable () -> Void) {
        let isOpen = state.withLock { state in
            if !state.isOpen { state.waiting.append(action) }
            return state.isOpen
        }
        if isOpen { action() }
    }

    package func open() {
        let waiting = state.withLock { state in
            defer { state = (true, []) }
            return state.waiting
        }
        waiting.forEach { $0() }
    }

    package func wait() async { await withCheckedContinuation { waiting in whenOpen { waiting.resume() } } }
}

/// Responde a las peticiones de un cliente sin red. Cada uno tiene su propia sesión, así que las pruebas van en
/// paralelo. Cada target de pruebas hereda de él y le pone con qué mirar lo que ha recibido.
open class StubHTTPServer: @unchecked Sendable {
    // `@unchecked` solo por ser una clase que se hereda: todo lo que guarda es constante y `Sendable`.
    package let session: URLSession
    private let requests = Mutex<[URLRequest]>([])
    private let sent = Mutex<[String]>([])
    private let settled = Mutex<[String: Int]>([:])
    private let handler: @Sendable (URLRequest, Int) -> StubReply

    /// El manejador recibe la petición y cuántas a la misma ruta hubo antes.
    /// - Parameter id: unique to each one. It has no default value because subclasses inherit this initializer: a trailing closure
    ///   has to mean theirs.
    package init(id: String, answering handler: @escaping @Sendable (URLRequest, Int) -> StubReply) {
        self.handler = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        configuration.httpAdditionalHeaders = [StubProtocol.header: id]
        // Contesta cuando quiere la prueba. Con el minuto que pone el sistema, lo que estaba retenido con el Mac ocupado
        // se daba por perdido antes de soltarlo.
        configuration.timeoutIntervalForRequest = 86_400
        session = URLSession(configuration: configuration)
        StubProtocol.servers.withLock { $0[id] = self }
    }

    package var requestsReceived: [URLRequest] { requests.withLock { $0 } }
    /// Lo que se ha enviado en las peticiones que llevan algo.
    package var bodies: [String] { sent.withLock { $0 } }
    /// Cuántas de esa ruta han terminado: contestadas, o descartadas porque quien preguntaba se había ido.
    package func settledCount(path: String) -> Int { settled.withLock { $0[path] ?? 0 } }

    fileprivate func reply(to request: URLRequest) -> StubReply {
        if let stream = request.httpBodyStream {
            stream.open()
            var body = Data(), buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
            stream.close()
            sent.withLock { $0.append(String(decoding: body, as: UTF8.self)) }
        }
        let previous = requests.withLock { all in
            defer { all.append(request) }
            return all.count { $0.url?.path == request.url?.path }
        }
        return handler(request, previous)
    }

    fileprivate func settle(_ request: URLRequest) {
        settled.withLock { $0[request.url?.path ?? "", default: 0] += 1 }
    }
}

private final class StubProtocol: URLProtocol, @unchecked Sendable {
    static let header = "X-Stub-Server"
    static let servers = Mutex<[String: StubHTTPServer]>([:])
    private let stopped = Mutex(false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { stopped.withLock { $0 = true } }

    override func startLoading() {
        let id = request.value(forHTTPHeaderField: Self.header) ?? ""
        guard let server = Self.servers.withLock({ $0[id] }), request.url != nil else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let reply = server.reply(to: request)
        let answer: @Sendable () -> Void = { [self] in
            finish(reply)
            server.settle(request)
        }
        if let gate = reply.gate {
            gate.whenOpen(answer)
        } else if reply.delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + reply.delay, execute: answer)
        } else {
            answer()
        }
    }

    private func finish(_ reply: StubReply) {
        guard !stopped.withLock({ $0 }) else { return }
        if let failure = reply.failure {
            client?.urlProtocol(self, didFailWithError: URLError(failure))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
