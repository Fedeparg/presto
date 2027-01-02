import Foundation
import Network
import Synchronization

/// A real HTTP server on this Mac, on a free port, so that the app under test uses the network as it does with GitHub.
final class LocalServer: Sendable {
    struct Reply: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        /// Bytes sent before hanging up. Nil, all of them. The length announced is always the whole one.
        var cut: Int?
        /// Sends the body again and again until the other side leaves.
        var isEndless = false
    }

    private let listener: NWListener
    private let replies = Mutex<[String: Reply]>([:])
    private let received = Mutex<[String]>([])
    let port: UInt16

    init() async throws {
        let parameters = NWParameters.tcp
        // Only for this Mac: nobody on the network can reach it, and macOS does not ask for permission.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        port = try await withCheckedThrowingContinuation { continuation in
            let isDone = Mutex(false)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: if isDone.withLock({ let was = $0; $0 = true; return !was }) { continuation.resume(returning: listener.port!.rawValue) }
                case .failed(let error), .waiting(let error): if isDone.withLock({ let was = $0; $0 = true; return !was }) { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.newConnectionHandler = { _ in }
            listener.start(queue: .global())
        }
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            self?.read(connection, Data())
        }
    }

    deinit { listener.cancel() }

    subscript(path: String) -> Reply? {
        get { replies.withLock { $0[path] } }
        set { replies.withLock { $0[path] = newValue } }
    }

    /// The whole head of each request, as it arrived.
    var requests: [String] { received.withLock { $0 } }

    func stop() { listener.cancel() }

    private func read(_ connection: NWConnection, _ previous: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self, error == nil, let data else { return connection.cancel() }
            let all = previous + data
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else {
                if isComplete { connection.cancel() } else { read(connection, all) }
                return
            }
            let head = String(decoding: all[..<end.lowerBound], as: UTF8.self)
            received.withLock { $0.append(head) }
            answer(connection, self[String(head.split(separator: " ")[1])] ?? Reply(status: 404))
        }
    }

    private func answer(_ connection: NWConnection, _ reply: Reply) {
        var head = "HTTP/1.1 \(reply.status) Test\r\nConnection: close\r\n"
        if !reply.isEndless { head += "Content-Length: \(reply.body.count)\r\n" }
        for (name, value) in reply.headers { head += "\(name): \(value)\r\n" }
        let body = reply.cut.map { reply.body.prefix($0) } ?? reply.body
        connection.send(content: Data((head + "\r\n").utf8) + body, completion: .contentProcessed { [weak self] error in
            if reply.isEndless, error == nil { self?.repeatForever(connection, reply.body) } else { connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in }) }
        })
    }

    private func repeatForever(_ connection: NWConnection, _ body: Data) {
        connection.send(content: body, completion: .contentProcessed { [weak self] error in if error == nil { self?.repeatForever(connection, body) } })
    }
}
