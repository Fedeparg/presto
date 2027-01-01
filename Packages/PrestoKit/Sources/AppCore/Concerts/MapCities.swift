import MapKit
import PrestoUI

/// Las ciudades de Mapas de Apple. Lo que se escribe en el campo se le manda a Apple para que proponga. Aquí la ubicación del
/// Mac no interviene: de ella solo se pregunta el nombre, en `MapPlaces`.
@MainActor
final class MapCities: NSObject, CitySearching {
    private let makeCompleter: @MainActor () -> MKLocalSearchCompleter
    /// Hasta que alguien escribe no se crea. Tras un fallo se hace otro: con el mismo texto, el que falló no vuelve a
    /// preguntar.
    private var completer: MKLocalSearchCompleter?
    private var found: [MKLocalSearchCompletion] = []
    private var waiting: CheckedContinuation<Void, any Error>?

    /// - Parameter makeCompleter: las pruebas dan uno que no pregunta a nadie.
    init(makeCompleter: @escaping @MainActor () -> MKLocalSearchCompleter = { MKLocalSearchCompleter() }) { self.makeCompleter = makeCompleter }

    private func connected() -> MKLocalSearchCompleter {
        if let completer { return completer }
        let completer = makeCompleter()
        completer.delegate = self
        completer.resultTypes = .address
        completer.addressFilter = MKAddressFilter(including: .locality)
        self.completer = completer
        return completer
    }

    func suggestions(for text: String) async throws -> [CitySuggestion] {
        let completer = connected()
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
        guard completer === self.completer, !completer.isSearching else { return }
        found = completer.results
        answer(.success(()))
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: any Error) {
        guard completer === self.completer else { return }
        self.completer = nil
        found = []
        answer(.failure(error))
    }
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
