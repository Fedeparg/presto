import Darwin
import Foundation
import Metrics

/// Arranque de la app: apunta cuándo nació el proceso para medir el tiempo hasta el
/// primer contenido en pantalla.
public enum AppBootstrap {
    private static let state = BootstrapState()

    /// Se llama lo antes posible, desde el `init` de la app.
    public static func start() {
        state.set(\.started, to: Date())
        Metrics.record(name: "launch.process", detail: "desde que nace el proceso hasta el código de la app", milliseconds: millisecondsSinceProcessStart())
    }

    /// Se llama cuando la ventana pinta contenido por primera vez. Solo cuenta la primera llamada.
    public static func markFirstContent(fromCache: Bool) {
        guard state.setOnce(\.firstContent) else { return }
        Metrics.record(name: "launch.firstContent", detail: fromCache ? "desde caché" : "desde la red", milliseconds: millisecondsSinceProcessStart())
    }

    /// Se llama cuando la ventana aparece, tenga o no contenido.
    public static func markWindowVisible() {
        guard state.setOnce(\.windowVisible) else { return }
        Metrics.record(name: "launch.window", detail: "ventana visible", milliseconds: millisecondsSinceProcessStart())
    }

    /// Milisegundos desde que el sistema creó el proceso, según el núcleo.
    public static func millisecondsSinceProcessStart() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0 else { return 0 }
        let start = info.kp_proc.p_starttime
        let startSeconds = Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
        return (Date().timeIntervalSince1970 - startSeconds) * 1000
    }
}

/// Estado mínimo del arranque, protegido para poder tocarlo desde cualquier hilo.
final class BootstrapState: @unchecked Sendable {
    struct Flags {
        var started: Date?
        var firstContent = false
        var windowVisible = false
    }

    private var flags = Flags()
    private let lock = NSLock()

    func set<T>(_ keyPath: WritableKeyPath<Flags, T>, to value: T) {
        lock.lock(); defer { lock.unlock() }
        flags[keyPath: keyPath] = value
    }

    /// Pone la marca a `true` y dice si esta llamada fue la primera.
    func setOnce(_ keyPath: WritableKeyPath<Flags, Bool>) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if flags[keyPath: keyPath] { return false }
        flags[keyPath: keyPath] = true
        return true
    }
}
