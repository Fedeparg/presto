import MapKit
import PrestoUI

/// Las ciudades de Mapas de Apple. Lo que se escribe en el campo se le manda a Apple para que proponga; la ubicación
/// del Mac, no.
@MainActor
final class MapCities: NSObject, CitySearching {
    /// Hasta que alguien escribe no se crea.
    private lazy var completer: MKLocalSearchCompleter = {
        let completer = MKLocalSearchCompleter()
        completer.delegate = self
        completer.resultTypes = .address
        completer.addressFilter = MKAddressFilter(including: .locality)
        return completer
    }()
    private var found: [MKLocalSearchCompletion] = []
    private var waiting: CheckedContinuation<Void, any Error>?

    func suggestions(for text: String) async throws -> [CitySuggestion] {
        // Lo mismo otra vez: el sistema no volvería a contestar.
        if completer.queryFragment != text || completer.isSearching {
            answer(.failure(CancellationError()))
            try await withCheckedThrowingContinuation {
                waiting = $0
                completer.queryFragment = text
            }
        }
        return found.enumerated().map { CitySuggestion(id: $0, title: $1.title, detail: $1.subtitle) }
    }

    func city(for suggestion: CitySuggestion) async throws -> ConcertCity? {
        guard found.indices.contains(suggestion.id), found[suggestion.id].title == suggestion.title else { return nil }
        let item = try await MKLocalSearch(request: .init(completion: found[suggestion.id])).start().mapItems.first
        guard let place = item?.location.coordinate, let zone = ConcertZone(latitude: place.latitude, longitude: place.longitude) else { return nil }
        return ConcertCity(name: item?.addressRepresentations?.cityWithContext ?? suggestion.title, zone: zone)
    }

    private func answer(_ result: Result<Void, any Error>) {
        waiting?.resume(with: result)
        waiting = nil
    }
}

// Avisa en el hilo principal, que es donde se creó.
extension MapCities: @preconcurrency MKLocalSearchCompleterDelegate {
    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        guard !completer.isSearching else { return }
        found = completer.results
        answer(.success(()))
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: any Error) { answer(.failure(error)) }
}

extension ConcertLocation {
    static func live() -> ConcertLocation { ConcertLocation(cities: MapCities()) { LocationReader() } }

    /// `PRESTO_CONCERTS_ZONE=gcpv`: los conciertos de ese sitio, sin tocar los ajustes ni pedir permiso. Es para las
    /// capturas y no existe en la compilación de publicación.
    static func fixedSearch(_ environment: [String: String]) -> ConcertSearch? {
#if !PRESTO_PUBLICA
        if let zone = environment["PRESTO_CONCERTS_ZONE"].flatMap(ConcertZone.init(code:)) { return ConcertSearch(zone: zone, id: "fija") }
#endif
        return nil
    }
}
