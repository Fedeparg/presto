import CoreLocation
import PrestoUI

/// La ubicación del Mac, según macOS. Se pide aproximada y de una en una; las coordenadas no salen de aquí.
@MainActor
final class LocationReader: NSObject, LocationReading {
    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<ConcertZone, any Error>] = []
    /// Lo último que ha avisado macOS. Avisa siempre al crear el gestor, aunque no haya cambiado nada: hasta entonces, lo
    /// que dice `permission` puede no ser definitivo.
    private var last: LocationPermission?
    var onPermissionChange: ((LocationPermission) -> Void)?

    override init() {
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyReduced
        manager.delegate = self
    }

    var permission: LocationPermission { Self.permission(manager.authorizationStatus) }

    static func permission(_ status: CLAuthorizationStatus) -> LocationPermission {
        switch status {
        case .notDetermined: .undecided
        case .authorizedAlways, .authorizedWhenInUse: .granted
        // Lo prohíbe el usuario o quien administra el Mac, o la localización está apagada para todo.
        default: .denied
        }
    }

    func ask() { manager.requestWhenInUseAuthorization() }

    func read() async throws -> ConcertZone {
        try await withCheckedThrowingContinuation { continuation in
            waiting.append(continuation)
            if waiting.count == 1 { manager.requestLocation() }
        }
    }

    private func answer(_ result: Result<ConcertZone, any Error>) {
        let waiting = waiting
        self.waiting = []
        waiting.forEach { $0.resume(with: result) }
    }
}

// `CLLocationManager` avisa en el hilo donde se creó, que es el principal.
extension LocationReader: @preconcurrency CLLocationManagerDelegate {
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let zone = locations.last.flatMap { ConcertZone(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
        answer(zone.map(Result.success) ?? .failure(CLError(.locationUnknown)))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) { answer(.failure(error)) }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let new = permission
        guard new != last else { return }
        last = new
        onPermissionChange?(new)
    }
}
