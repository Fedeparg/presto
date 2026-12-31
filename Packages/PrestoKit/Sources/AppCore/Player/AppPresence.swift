import AppKit
import Combine

/// Si la app se ve, y cuándo hay que volver a mirar lo que depende de la hora: al taparse o destaparse
/// sus ventanas, al volver a ella y al despertar el Mac.
@MainActor
final class AppPresence {
    private let visible: @MainActor () -> Bool
    private let notices: [AnyPublisher<Notification, Never>]
    private var observers: [AnyCancellable] = []

    /// No escucha al sistema hasta que alguien pone aquí qué hacer.
    var onChange: (@MainActor () -> Void)? {
        didSet {
            guard onChange != nil, observers.isEmpty else { return }
            observers = notices.map { notice in
                notice.receive(on: DispatchQueue.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.changed() } }
            }
        }
    }

    var isVisible: Bool { visible() }

    init(notices: [AnyPublisher<Notification, Never>] = [], isVisible: @escaping @MainActor () -> Bool) {
        self.notices = notices
        visible = isVisible
    }

    func changed() { onChange?() }

    static func system() -> AppPresence {
        AppPresence(notices: [
            NotificationCenter.default.publisher(for: NSApplication.didChangeOcclusionStateNotification).eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification).eraseToAnyPublisher(),
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification).eraseToAnyPublisher(),
        ]) {
            // `nil` en las pruebas, que no son una app.
            guard let app = NSApp else { return true }
            return app.occlusionState.contains(.visible)
        }
    }
}
