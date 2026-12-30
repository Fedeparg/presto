import Foundation
import PrestoUI

/// Reparte avisos para el usuario entre las ventanas que los enseñan.
@MainActor
final class NoticeHub {
    private var listeners: [UUID: AsyncStream<LibraryNotice>.Continuation] = [:]

    func notices() -> AsyncStream<LibraryNotice> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<LibraryNotice>.makeStream()
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { @MainActor in self?.listeners[id] = nil } }
        return stream
    }

    func send(_ message: String) { send(LibraryNotice(message: message)) }

    func send(_ notice: LibraryNotice) {
        listeners.values.forEach { $0.yield(notice) }
    }
}
