import Foundation
import Observation
import PrestoUI
import Synchronization

/// La primera ejecución con un Mac y una cuenta de mentira: no pide permisos, no toca la red y los enlaces
/// a otras apps solo se apuntan.
///
///     PRESTO_FIRSTRUN=welcome swift run UIPreview
///
/// Valores: los de `FirstRunStep` (`welcome`, `permissionDenied`, `offline`…), `syncing` y `syncPaused`
/// (la app, con el aviso de sincronización). `PRESTO_LIBRARY_EMPTY=1`: biblioteca e Inicio vacíos.
@MainActor
@Observable
final class PreviewFirstRun {
    static let shared = PreviewFirstRun()

    private(set) var model: FirstRunModel!
    /// La suya, para que cerrar la sesión en los Ajustes de mentira no cambie esta ventana.
    @ObservationIgnored let session: AccountSession
    /// Como el del sistema, se pregunta desde cualquier hilo.
    @ObservationIgnored private let systemPermission = Mutex(FirstRunPermission.authorized)
    var permission: FirstRunPermission {
        get { systemPermission.withLock { $0 } }
        set { systemPermission.withLock { $0 = newValue } }
    }
    @ObservationIgnored var hasConnected = true
    @ObservationIgnored var problem: ConnectionProblem?
    @ObservationIgnored var canPlay = true
    /// Cuánto tarda en conectar.
    @ObservationIgnored var delay = Duration.milliseconds(50)
    @ObservationIgnored private(set) var permissionRequests = 0
    @ObservationIgnored private(set) var connections = 0
    @ObservationIgnored private(set) var readies = 0
    @ObservationIgnored private(set) var syncRetries = 0
    /// Direcciones que se habrían abierto.
    @ObservationIgnored var opened: [URL] = []

    private init() {
        let defaults = UserDefaults(suiteName: "presto.preview.firstrun") ?? .standard
        defaults.removeObject(forKey: AccountSession.key)
        session = AccountSession(defaults: defaults)
        let asked = ProcessInfo.processInfo.environment["PRESTO_FIRSTRUN"] ?? ""
        simulate(FirstRunStep(rawValue: asked))
        if asked == "syncing" { model.sync = .reading(.songs, completed: 1200, total: 3050) }
        if asked == "syncPaused" { model.sync = .paused }
    }

    /// Pone el Mac de mentira como haga falta para llegar a esa pantalla. `nil`: la app.
    func simulate(_ step: FirstRunStep?) {
        session.signIn()
        permission = .authorized
        hasConnected = step == nil
        problem = nil
        canPlay = true
        delay = .milliseconds(50)
        opened = []
        switch step {
        case .welcome:
            permission = .notDetermined
            hasConnected = false
        case .permissionDenied: permission = .denied
        case .permissionRestricted: permission = .restricted
        case .signedOut: session.signOut()
        case .connecting: delay = .seconds(600)
        case .noSession: problem = .noSession
        case .privacy: problem = .privacyNotAccepted
        case .offline: problem = .offline
        case .unavailable: problem = .serviceUnavailable
        case .noSubscription: canPlay = false
        case nil: break
        }
        model = FirstRunModel(session: session, probes: probes())
        model.start()
    }

    private func probes() -> FirstRunProbes {
        FirstRunProbes(
            permission: { [unowned self] in systemPermission.withLock { $0 } },
            requestPermission: { [unowned self] in
                permissionRequests += 1
                permission = .authorized
                return permission
            },
            hasConnected: { [unowned self] in hasConnected },
            connect: { [unowned self] in
                connections += 1
                try? await Task.sleep(for: delay)
                if problem == nil { hasConnected = true }
                return problem
            },
            canPlayCatalog: { [unowned self] in canPlay },
            becameReady: { [unowned self] in readies += 1 },
            retrySync: { [unowned self] in
                syncRetries += 1
                return true
            }
        )
    }
}
