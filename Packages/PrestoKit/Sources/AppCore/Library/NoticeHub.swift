import PrestoUI

/// Reparte avisos para el usuario entre las ventanas que los enseñan.
@MainActor
final class NoticeHub {
    private let listeners = Broadcast<LibraryNotice>(bufferingPolicy: .unbounded)

    func notices() -> AsyncStream<LibraryNotice> { listeners.stream() }

    func send(_ message: String) { send(LibraryNotice(message: message)) }

    func send(_ notice: LibraryNotice) { listeners.send(notice) }
}
