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
    /// Sin preguntar al usuario. El sistema tarda en contestar uno o dos fotogramas, y no se acuerda de la
    /// vez anterior. Puede tardar mucho más, o no contestar: se llama siempre fuera del hilo principal.
    public var permission: @Sendable () -> FirstRunPermission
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
    /// Vuelve cuando acaba. Devuelve si ha podido.
    public var retrySync: @MainActor () async -> Bool

    public init(
        permission: @escaping @Sendable () -> FirstRunPermission, requestPermission: @escaping @MainActor () async -> FirstRunPermission,
        hasConnected: @escaping @MainActor () -> Bool, connect: @escaping @MainActor () async -> ConnectionProblem?,
        canPlayCatalog: @escaping @MainActor () async -> Bool?, becameReady: @escaping @MainActor () -> Void = {},
        retrySync: @escaping @MainActor () async -> Bool = { true }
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
/// Quien ya ha entrado alguna vez no espera a nada: la app sale en el primer fotograma, y que siga habiendo
/// permiso se mira después, sin parar la interfaz. Sin nada guardado, la ventana sale igual, vacía hasta que se sabe qué toca.
/// El permiso solo se pide desde la pantalla de bienvenida, nunca por su cuenta.
@MainActor
@Observable
public final class FirstRunModel {
    public var sync: LibrarySyncStatus?
    /// Se está esperando al sistema o a Apple.
    public private(set) var isBusy = false
    private enum Entrance: Equatable {
        /// Sin nada guardado, y el sistema no ha dicho aún si hay permiso.
        case unknown
        case open, blocked(FirstRunStep)
    }
    private var entrance: Entrance
    /// Lo que impide entrar, sin contar la sesión cerrada en Presto. Ponerlo, aunque sea a `nil`, es que ya se sabe.
    private var blocker: FirstRunStep? {
        get { if case .blocked(let step) = entrance { step } else { nil } }
        set { entrance = newValue.map(Entrance.blocked) ?? .open }
    }
    /// Cuántas veces ha pedido el usuario comprobarlo otra vez y todo sigue igual: en pantalla no cambia nada.
    private(set) var failedRetries = 0
    /// Lo mismo con la sincronización en pausa.
    private(set) var failedSyncRetries = 0
    @ObservationIgnored private let probes: FirstRunProbes
    private let session: AccountSession
    /// Ya ha leído que no tiene suscripción: no se le vuelve a poner delante.
    @ObservationIgnored private var acceptsNoSubscription = false
    /// La ventana ya se ve.
    @ObservationIgnored private var hasStarted = false
    /// Lo último que se ha puesto en marcha, y cuánto queda por acabar contándolo.
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var unfinished = 0
    /// Se está mirando por qué se ha cerrado la sesión del Mac.
    @ObservationIgnored private var closing: Task<Void, Never>?

    public init(session: AccountSession, probes: FirstRunProbes) {
        self.session = session
        self.probes = probes
        entrance = probes.hasConnected() ? .open : session.isSignedOut ? .blocked(.connecting) : .unknown
        // Ya, y no con la ventana a la vista: lo normal es que conteste en unos milisegundos.
        if isUndecided { run(isBusy: false) { await $0.decide() } }
    }

    /// Solo averigua qué toca. Conectar sigue esperando a que se vea la ventana.
    private func decide() async {
        let gate = await gate()
        // Si entretanto se ha cerrado la sesión, aquí o en el Mac, lo que hay que enseñar ya se sabe.
        guard !session.isSignedOut, blocker == nil || blocker == .connecting else { return }
        blocker = gate ?? .connecting
        if gate == nil, hasStarted { await connect() }
    }

    /// Aún no se sabe si toca una pantalla o la app: no se enseña ninguna de las dos. `step` es `nil` mientras tanto.
    public var isUndecided: Bool { entrance == .unknown && !session.isSignedOut }
    public var step: FirstRunStep? { session.isSignedOut ? .signedOut : blocker }
    /// Lo que explica cada pantalla. Sin tienda (Apple la niega por la suscripción) no hay catálogo que prometer.
    func message(for step: FirstRunStep) -> L10n? {
        step == .noSubscription && !probes.hasConnected() ? .firstRunNoSubscriptionNoStoreMessage : step.message
    }
    var isSignedOut: Bool { session.isSignedOut }

    /// La ventana ya se ve. Lo que explica una pantalla se acaba de mirar; lo demás, no.
    public func start() {
        hasStarted = true
        if step == nil || step == .connecting { refresh() }
    }

    /// «Continuar» en la bienvenida.
    public func requestPermission() {
        guard step == .welcome else { return }
        run(isBusy: true) { model in
            // Mientras esperaba su turno puede haberse resuelto.
            guard model.step == .welcome else { return }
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
    /// - Parameter isAsked: lo ha pedido el usuario, y hay que decirle también que no ha servido.
    public func refresh(isAsked: Bool = false) {
        guard !session.isSignedOut, isAsked ? !isBusy : pending == nil else { return }
        let before = step
        run(isBusy: isAsked) { model in
            await model.check()
            if isAsked, let step = model.step, step == before { model.failedRetries += 1 }
        }
    }

    private func check() async {
        let gate = await gate()
        // Si justo ahora se ha cerrado la sesión, se parte de ahí.
        await closing?.value
        guard !session.isSignedOut else { return }
        if let gate {
            blocker = gate
            return
        }
        switch blocker {
        // El permiso ya está y hay algo guardado: no hace falta esperar a la red.
        case .welcome, .permissionDenied, .permissionRestricted: if probes.hasConnected() { return enter() }
        case nil: if probes.hasConnected() || acceptsNoSubscription { return }
        default: break
        }
        await connect()
    }

    /// El sistema ha dejado de dar token: se ha cerrado la sesión del Mac o se ha quitado el permiso.
    public func sessionClosed() {
        guard !session.isSignedOut else { return }
        closing?.cancel()
        closing = Task { [weak self] in
            guard let self else { return }
            let gate = await gate()
            guard !Task.isCancelled else { return }
            closing = nil
            if !session.isSignedOut { blocker = gate ?? .noSession }
        }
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

    public func retrySync() {
        Task {
            if await !probes.retrySync(), sync == .paused { failedSyncRetries += 1 }
        }
    }

    /// Espera a que acabe lo que haya en marcha. Para las pruebas.
    public func settle() async {
        while let task = closing ?? pending { await task.value }
    }

    private func gate() async -> FirstRunStep? { Self.gate(await Self.ask(probes.permission)) }

    @concurrent private nonisolated static func ask(_ permission: @Sendable () -> FirstRunPermission) async -> FirstRunPermission { permission() }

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
        isBusy = true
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
        closing?.cancel()
        closing = nil
        blocker = nil
        probes.becameReady()
    }

    /// Una sola cosa a la vez: si ya hay algo en marcha, espera a que acabe.
    private func run(isBusy: Bool, _ work: @escaping @MainActor (FirstRunModel) async -> Void) {
        let previous = pending
        if isBusy { self.isBusy = true }
        unfinished += 1
        pending = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            await work(self)
            unfinished -= 1
            guard unfinished == 0 else { return }
            self.isBusy = false
            pending = nil
        }
    }
}
