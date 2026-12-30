import Foundation
import Observation

/// El permiso de Apple Music, tal como lo necesita la primera ejecución.
public enum FirstRunPermission: Sendable, Hashable { case notDetermined, authorized, denied, restricted }

/// Por qué no se ha podido hablar con Apple Music.
public enum ConnectionProblem: Sendable, Hashable, CaseIterable {
    case permissionDenied
    /// En el Mac no hay ninguna sesión de Apple Music.
    case noSession
    /// Falta aceptar el aviso de privacidad de Apple Music, que sale en la app Música.
    case privacyNotAccepted
    case offline
    /// Apple ha contestado otra cosa: sin token de la app, error del servidor…
    case serviceUnavailable
    case noSubscription
}

/// La pantalla que hay que enseñar en lugar de la app. Sin ninguna, se enseña la app.
public enum FirstRunStep: String, Sendable, Hashable, CaseIterable {
    case welcome, permissionDenied, permissionRestricted, signedOut, connecting, noSession, privacy, offline, unavailable, noSubscription
}

/// Avance de la primera lectura de la biblioteca.
public enum LibrarySyncStatus: Hashable, Sendable {
    public enum Part: Sendable, Hashable, CaseIterable { case albums, playlists, artists, songs, playlistTracks }
    case reading(Part, completed: Int, total: Int)
    /// Se ha cortado a la mitad. Se reintenta sola, y se puede pedir ya.
    case paused
}

/// Lo que la primera ejecución pregunta al sistema y a Apple. AppCore pone lo de verdad; UIPreview y las
/// pruebas, lo de mentira.
@MainActor
public struct FirstRunProbes {
    /// Sin preguntar al usuario.
    public var permission: @MainActor () -> FirstRunPermission
    /// Saca el diálogo del sistema.
    public var requestPermission: @MainActor () async -> FirstRunPermission
    /// Ya se ha conectado alguna vez con esta cuenta: hay algo que enseñar aunque ahora no haya red.
    public var hasConnected: @MainActor () -> Bool
    /// `nil` si todo va bien.
    public var connect: @MainActor () async -> ConnectionProblem?
    /// `nil` si no se puede saber.
    public var canPlayCatalog: @MainActor () async -> Bool?
    /// Se pasa de una pantalla a la app: el momento de ponerse a sincronizar.
    public var becameReady: @MainActor () -> Void
    public var retrySync: @MainActor () -> Void

    public init(
        permission: @escaping @MainActor () -> FirstRunPermission, requestPermission: @escaping @MainActor () async -> FirstRunPermission,
        hasConnected: @escaping @MainActor () -> Bool, connect: @escaping @MainActor () async -> ConnectionProblem?,
        canPlayCatalog: @escaping @MainActor () async -> Bool?, becameReady: @escaping @MainActor () -> Void = {},
        retrySync: @escaping @MainActor () -> Void = {}
    ) {
        self.permission = permission
        self.requestPermission = requestPermission
        self.hasConnected = hasConnected
        self.connect = connect
        self.canPlayCatalog = canPlayCatalog
        self.becameReady = becameReady
        self.retrySync = retrySync
    }
}

/// En qué punto está quien abre Presto: sin permiso, sin sesión, sin red… o ya dentro.
///
/// Quien ya ha entrado alguna vez no espera a nada: la app sale en el primer fotograma y esto no pide nada.
/// El permiso solo se pide desde la pantalla de bienvenida, nunca por su cuenta.
@MainActor
@Observable
public final class FirstRunModel {
    public var sync: LibrarySyncStatus?
    /// Se está esperando al sistema o a Apple.
    public private(set) var isBusy = false
    /// Lo que impide entrar, sin contar la sesión cerrada en Presto.
    private var blocker: FirstRunStep?
    @ObservationIgnored private let probes: FirstRunProbes
    private let session: AccountSession
    /// Ya ha leído que no tiene suscripción: no se le vuelve a poner delante.
    @ObservationIgnored private var acceptsNoSubscription = false
    @ObservationIgnored private var pending: Task<Void, Never>?

    public init(session: AccountSession, probes: FirstRunProbes) {
        self.session = session
        self.probes = probes
        blocker = Self.gate(probes.permission()) ?? (probes.hasConnected() ? nil : .connecting)
    }

    public var step: FirstRunStep? { session.isSignedOut ? .signedOut : blocker }
    /// Lo que explica cada pantalla. Sin tienda (Apple la niega por la suscripción) no hay catálogo que prometer.
    func message(for step: FirstRunStep) -> L10n? {
        step == .noSubscription && !probes.hasConnected() ? .firstRunNoSubscriptionNoStoreMessage : step.message
    }
    var isSignedOut: Bool { session.isSignedOut }

    /// La ventana ha aparecido.
    public func start() {
        if step == .connecting { run { await $0.connect() } }
    }

    /// «Continuar» en la bienvenida.
    public func requestPermission() {
        guard step == .welcome else { return }
        run { model in
            if let gate = Self.gate(await model.probes.requestPermission()) {
                model.blocker = gate
            } else if model.probes.hasConnected() {
                model.enter()
            } else {
                await model.connect()
            }
        }
    }

    /// «Reintentar», «Volver a comprobar» y volver a la app: mira otra vez lo que faltaba.
    public func refresh() {
        guard !session.isSignedOut, pending == nil else { return }
        if let gate = Self.gate(probes.permission()) {
            blocker = gate
            return
        }
        switch blocker {
        // El permiso ya está y hay algo guardado: no hace falta esperar a la red.
        case .welcome, .permissionDenied, .permissionRestricted: if probes.hasConnected() { return enter() }
        case nil: if probes.hasConnected() || acceptsNoSubscription { return }
        default: break
        }
        run { await $0.connect() }
    }

    /// El sistema ha dejado de dar token: se ha cerrado la sesión del Mac o se ha quitado el permiso.
    public func sessionClosed() {
        guard !session.isSignedOut else { return }
        blocker = Self.gate(probes.permission()) ?? .noSession
    }

    public func signIn() {
        session.signIn()
        refresh()
    }

    /// La sesión se ha cerrado o abierto, aquí o desde Ajustes.
    func signedOutChanged(_ isSignedOut: Bool) {
        if isSignedOut {
            blocker = .connecting
            sync = nil
            acceptsNoSubscription = false
        } else {
            refresh()
        }
    }

    public func continueWithoutSubscription() {
        acceptsNoSubscription = true
        enter()
    }

    public func retrySync() { probes.retrySync() }

    /// Espera a que acabe lo que haya en marcha. Para las pruebas.
    public func settle() async {
        while let pending { await pending.value }
    }

    private static func gate(_ permission: FirstRunPermission) -> FirstRunStep? {
        switch permission {
        case .notDetermined: .welcome
        case .denied: .permissionDenied
        case .restricted: .permissionRestricted
        case .authorized: nil
        }
    }

    private static func step(for problem: ConnectionProblem) -> FirstRunStep {
        switch problem {
        case .permissionDenied: .permissionDenied
        case .noSession: .noSession
        case .privacyNotAccepted: .privacy
        case .offline: .offline
        case .serviceUnavailable: .unavailable
        case .noSubscription: .noSubscription
        }
    }

    private func connect() async {
        // La pantalla de un fallo se queda mientras se reintenta: pasar por «Conectando» parpadearía.
        switch blocker {
        case nil, .welcome, .permissionDenied, .permissionRestricted: blocker = .connecting
        default: break
        }
        var problem = await probes.connect()
        // Sin suscripción, Apple puede contestar mal a lo demás: se pregunta antes de culpar al servicio.
        if problem == nil || problem == .serviceUnavailable, !acceptsNoSubscription, await probes.canPlayCatalog() == false {
            problem = .noSubscription
        }
        if problem == .noSubscription, acceptsNoSubscription { problem = nil }
        // Con algo guardado, mejor enseñarlo (con sus avisos) que una pantalla que lo tape.
        if problem == .offline || problem == .serviceUnavailable, probes.hasConnected() { problem = nil }
        if let problem { blocker = Self.step(for: problem) } else { enter() }
    }

    private func enter() {
        blocker = nil
        probes.becameReady()
    }

    /// Una sola cosa a la vez.
    private func run(_ work: @escaping @MainActor (FirstRunModel) async -> Void) {
        guard pending == nil else { return }
        isBusy = true
        pending = Task { [weak self] in
            guard let self else { return }
            await work(self)
            isBusy = false
            pending = nil
        }
    }
}
