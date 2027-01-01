import CoreFoundation
import CoreLocation
import Metrics
import PrestoUI
import Synchronization

/// Quien habla con `locationd`. Se crea, se usa y se suelta en un hilo propio: cualquiera de sus llamadas puede tardar.
protocol LocationSystem: AnyObject {
    func ask()
    func locate()
}

/// Lo que contesta macOS.
enum LocationEvent: Sendable {
    case permission(LocationPermission)
    /// `nil`: no se ha podido saber.
    case fix(LocationFix?)
}

/// La ubicación del Mac, según macOS. Se pide aproximada y de una en una. De las coordenadas solo sale la zona; para saber cómo
/// se llama el sitio se le dan a Mapas de Apple (`MapPlaces`), y no se guardan.
///
/// Crear el gestor y preguntarle por el permiso esperan a `locationd`, que un día tardó 56 segundos en contestar con la app
/// sin ventana. Por eso de eso se ocupa otro hilo, y al principal solo llega la respuesta, cuando la hay.
@MainActor
final class LocationReader: LocationReading {
    /// Solo se toca en su hilo.
    private final class Box: @unchecked Sendable { var system: (any LocationSystem)? }

    private let thread = RunLoopThread(name: "app.presto.location")
    private let box = Box()
    private var waiting: [CheckedContinuation<LocationFix, any Error>] = []
    private var last: LocationPermission?
    var onPermissionChange: ((LocationPermission) -> Void)?

    /// - Parameter makeSystem: se llama en el otro hilo. Las pruebas dan uno que no pregunta a macOS.
    init(makeSystem: @escaping @Sendable (_ report: @escaping @Sendable (LocationEvent) -> Void) -> any LocationSystem = { CoreLocationSystem(report: $0) }) {
        // Por la cola principal y no con una tarea por aviso, que no aseguran el orden.
        let report: @Sendable (LocationEvent) -> Void = { [weak self] event in
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.receive(event) } }
        }
        thread.perform { [box] in box.system = makeSystem(report) }
    }

    deinit { thread.finish { [box] in box.system = nil } }

    func ask() { thread.perform { [box] in box.system?.ask() } }

    func read() async throws -> LocationFix {
        try await withCheckedThrowingContinuation { continuation in
            waiting.append(continuation)
            if waiting.count == 1 { thread.perform { [box] in box.system?.locate() } }
        }
    }

    private func receive(_ event: LocationEvent) {
        switch event {
        case .permission(let new):
            guard new != last else { return }
            last = new
            onPermissionChange?(new)
        case .fix(let fix):
            let waiting = waiting
            self.waiting = []
            waiting.forEach { $0.resume(with: fix.map(Result.success) ?? .failure(CLError(.locationUnknown))) }
        }
    }
}

/// El de verdad.
private final class CoreLocationSystem: NSObject, LocationSystem, CLLocationManagerDelegate {
    private let manager = MainThreadWait.watch(.service, "crear el gestor de la ubicación") { CLLocationManager() }
    private let report: @Sendable (LocationEvent) -> Void

    init(report: @escaping @Sendable (LocationEvent) -> Void) {
        self.report = report
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyReduced
        manager.delegate = self
    }

    func ask() { MainThreadWait.watch(.service, "pedir el permiso de la ubicación") { manager.requestWhenInUseAuthorization() } }
    func locate() { MainThreadWait.watch(.service, "leer la ubicación") { manager.requestLocation() } }

    // `CLLocationManager` avisa en el hilo donde se creó.

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        report(.fix(locations.last.flatMap { location in
            ConcertZone(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude).map { zone in
                // Con la posición y no con el centro de la zona, que puede caer en el pueblo de al lado.
                LocationFix(zone: zone) { try await MapPlaces.name(of: location) }
            }
        }))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) { report(.fix(nil)) }

    /// Llega siempre al crear el gestor, aunque no haya cambiado nada. Lo que dijera `authorizationStatus` antes podría no ser
    /// definitivo, y por eso no se mira.
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        report(.permission(LocationPermission(MainThreadWait.watch(.permission, "ubicación") { manager.authorizationStatus })))
    }
}

extension LocationPermission {
    init(_ status: CLAuthorizationStatus) {
        self = switch status {
        case .notDetermined: .undecided
        case .authorizedAlways, .authorizedWhenInUse: .granted
        // Lo prohíbe el usuario o quien administra el Mac, o la localización está apagada para todo.
        default: .denied
        }
    }
}

/// Un hilo con su bucle de eventos. Quien le manda algo no espera, ni a que lo haga ni a que el hilo haya arrancado.
final class RunLoopThread: Sendable {
    private struct State {
        var loop: CFRunLoop?
        /// Lo que se ha mandado antes de que hubiera bucle.
        var early: [@Sendable () -> Void] = []
        var isFinished = false
    }

    private let state = Mutex(State())

    init(name: String) {
        let thread = Thread { [self] in run() }
        thread.name = name
        thread.qualityOfService = .utility
        thread.start()
    }

    /// En orden de llegada.
    func perform(_ work: @escaping @Sendable () -> Void) {
        state.withLock { state in
            guard let loop = state.loop else { return state.early.append(work) }
            CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue, work)
            CFRunLoopWakeUp(loop)
        }
    }

    /// Lo último que hace. Lo que se mande después se pierde.
    func finish(_ work: @escaping @Sendable () -> Void) {
        perform { [self] in
            work()
            state.withLock { $0.isFinished = true }
            CFRunLoopStop(CFRunLoopGetCurrent())
        }
    }

    private func run() {
        // Sin nada a lo que atender, el bucle se acabaría solo.
        RunLoop.current.add(Port(), forMode: .default)
        let early = state.withLock { state in
            state.loop = CFRunLoopGetCurrent()
            defer { state.early = [] }
            return state.early
        }
        for work in early { autoreleasepool(invoking: work) }
        while !state.withLock({ $0.isFinished }) { CFRunLoopRun() }
    }
}
