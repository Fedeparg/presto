import Darwin
import Foundation
import Metrics
import Synchronization

/// Arranque de la app: apunta cuándo nació el proceso para medir el tiempo hasta el
/// primer contenido en pantalla.
public enum AppBootstrap {
    private static let state = BootstrapState()
    @MainActor private static var launchInterval: Metrics.Interval?

    /// Se llama lo antes posible, desde el `init` de la app. Abre la base de datos, deja lista la fuente de páginas
    /// y pide la primera, sin esperar a que haya ventana.
    @MainActor
    public static func start() {
        // En Debug no: el depurador se detiene cada vez que un proceso se vuelve a ejecutar.
        #if !DEBUG
        CompactMalloc.relaunchIfNeeded()
        #endif
        // Antes de que nadie lea un ajuste.
        #if PRESTO_PUBLICA
        discardArgumentDefaults()
        #endif
        #if !PRESTO_PUBLICA
        LayerTrace.start()
        #endif
        // Con PRESTO_PROFILE, el muestreador cubre también el arranque.
        MainThreadProfiler.startIfRequested()
        launchInterval = Metrics.begin("launch.profile")
        Metrics.record(name: "launch.process", detail: "desde que nace el proceso hasta el código de la app", milliseconds: millisecondsSinceProcessStart())
        AppEnvironment.shared.pages.prefetchFirst(LaunchOptions.current.route ?? .home)
    }

    /// `open Presto.app --args -library.editing YES` llega a `UserDefaults` como un ajuste más, por delante del que
    /// guardó el usuario: volvería a encender la edición que había apagado, o a abrir la sesión que había cerrado.
    /// `removeVolatileDomain` no hace nada con este dominio: hay que dejarlo vacío.
    static func discardArgumentDefaults() {
        UserDefaults.standard.setVolatileDomain([:], forName: UserDefaults.argumentDomain)
    }

    /// Espera a la primera página pintada con contenido real y apunta cuánto ha tardado desde
    /// que nació el proceso. El instante es el de la medida de pintado, no el de esta comprobación.
    ///
    /// Entonces, y no antes, arranca la sincronización de la biblioteca.
    @MainActor
    static func watchFirstContent() {
        guard state.setOnce(\.firstContent) else { return }
        Task {
            defer {
                AppEnvironment.shared.library.start()
                AppEnvironment.shared.startConcerts()
                AppEnvironment.shared.warmUpPlayer()
                AppEnvironment.shared.updates.start()
                Task(priority: .utility) { await AppEnvironment.shared.pages.warmSections() }
            }
            let launchDate = Date().addingTimeInterval(-millisecondsSinceProcessStart() / 1000)
            for _ in 0..<3000 {
                if let paint = Metrics.recent.first(where: { $0.name == "page.paint" && !$0.detail.hasSuffix("abandoned") }) {
                    // El detalle es «ruta · origen»: `cache` si salió del disco, `waited` si hubo que esperar a la red.
                    let origin = paint.detail.split(separator: " · ").last.map(String.init) ?? ""
                    Metrics.record(name: "launch.firstContent", detail: origin, milliseconds: paint.date.timeIntervalSince(launchDate) * 1000)
                    launchInterval?.end()
                    launchInterval = nil
                    return
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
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
private final class BootstrapState: Sendable {
    struct Flags {
        var firstContent = false
        var windowVisible = false
    }

    private let flags = Mutex(Flags())

    /// Pone la marca a `true` y dice si esta llamada fue la primera.
    func setOnce(_ keyPath: WritableKeyPath<Flags, Bool> & Sendable) -> Bool {
        flags.withLock { flags in
            if flags[keyPath: keyPath] { return false }
            flags[keyPath: keyPath] = true
            return true
        }
    }
}
