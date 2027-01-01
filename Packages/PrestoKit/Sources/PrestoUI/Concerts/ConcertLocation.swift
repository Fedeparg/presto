import Foundation
import Observation

/// Lo que deja macOS.
public enum LocationPermission: Hashable, Sendable {
    /// Aún no se ha preguntado, o se ha olvidado la respuesta.
    case undecided
    case granted, denied
}

/// Quien sabe dónde está el Mac. Una lectura cuando se le pide, sin seguir a nadie.
///
/// El permiso solo se sabe por el aviso. No hay a quién preguntárselo en el acto, y es a propósito: esa pregunta espera a
/// otro proceso, y quien la haría es el hilo principal.
@MainActor
public protocol LocationReading: AnyObject {
    /// Lo que deja macOS, en cuanto lo dice, y cada vez que cambia: el usuario ha contestado, o lo ha tocado en Ajustes del
    /// Sistema con la app abierta. Puede tardar, y puede no llegar nunca.
    var onPermissionChange: ((LocationPermission) -> Void)? { get set }
    /// Hace que macOS pregunte. Si ya se contestó, no hace nada.
    func ask()
    func read() async throws -> ConcertZone
}

/// Dónde buscar conciertos: la ubicación del Mac o una ciudad escrita.
///
/// La regla es de quien la usa: con la ubicación encendida y permitida, **siempre** la ubicación, aunque haya una
/// ciudad; si se apaga o se retira el permiso, la ciudad, si la hay; y si no hay nada, no se buscan. La ciudad no se
/// borra nunca sola.
///
/// Hasta que se enciende no se crea nada del sistema, y el permiso solo se pide al encenderla: nunca al abrir la app.
///
/// Nada de aquí espera a macOS. Al abrir vale lo guardado hasta que dice si hay permiso, y si no lo dice nunca, también.
@MainActor
@Observable
public final class ConcertLocation {
    /// De dónde sale la zona.
    public enum Choice: Hashable, Sendable {
        case location(ConcertZone), city(ConcertCity), nowhere

        public var zone: ConcertZone? {
            switch self {
            case .location(let zone): zone
            case .city(let city): city.zone
            case .nowhere: nil
            }
        }
    }

    /// Lo que enseña Ajustes debajo del interruptor.
    enum Status: Hashable {
        case off
        /// Encendida y permitida: manda ella.
        case inUse
        /// Todavía no se sabe dónde está, y no se ha sabido nunca.
        case looking, failed
        case undecided, denied
    }

    struct Reading: Hashable, Codable {
        var zone: ConcertZone
        var date: Date
    }

    /// - Parameter lastKnown: la última zona leída. Mientras llega otra lectura, o si falla, sigue valiendo: estar en
    ///   otra ciudad es lo raro, y cambiar a la escrita durante unos segundos en cada arranque mezclaría dos filas. Si
    ///   nunca ha habido ninguna, mientras tanto vale la ciudad.
    nonisolated static func choose(usesLocation: Bool, permission: LocationPermission, lastKnown: ConcertZone?, city: ConcertCity?) -> Choice {
        if usesLocation, permission == .granted, let lastKnown { return .location(lastKnown) }
        return city.map(Choice.city) ?? .nowhere
    }

    /// Cada cuánto se vuelve a mirar: quien viaja lo nota en el día, y nadie más.
    nonisolated static let readingInterval: TimeInterval = 6 * 3600
    /// Tras un fallo, sin wifi por ejemplo, se espera menos, pero se espera.
    nonisolated static let retryInterval: TimeInterval = 15 * 60

    private enum Key {
        static let usesLocation = "concerts.location", city = "concerts.city"
        static let reading = "concerts.lastLocation", search = "concerts.search"
    }

    private var isEnabled: Bool
    public private(set) var city: ConcertCity?
    /// `nil`: macOS aún no lo ha dicho.
    private(set) var permission: LocationPermission?
    private var reading: Reading?
    private var isReading = false
    private var hasFailed = false
    /// Lo que se busca ahora. Cambia de identificador cada vez que cambia la zona.
    public private(set) var search: ConcertSearch?
    /// La zona ha cambiado, o ya no hay ninguna.
    @ObservationIgnored public var onChange: ((ConcertSearch?) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let makeReader: @MainActor () -> any LocationReading
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var reader: (any LocationReading)?
    @ObservationIgnored private var lastAttempt: Date?
    /// Se acaba de encender: si macOS dice que no se ha decidido, se le pide que pregunte.
    @ObservationIgnored private var asksIfUndecided = false
    /// Al abrir la app no se mira dónde está hasta que la primera página está pintada.
    @ObservationIgnored private var canRead = false
    /// La lectura en marcha. Al apagar la ubicación o perder el permiso, lo que traiga ya no vale.
    @ObservationIgnored private var task: Task<Void, Never>?
    let finder: CityFinder

    public init(defaults: UserDefaults = .standard, cities: any CitySearching, now: @escaping () -> Date = Date.init, makeReader: @escaping @MainActor () -> any LocationReading) {
        self.defaults = defaults
        self.now = now
        self.makeReader = makeReader
        finder = CityFinder(cities: cities)
        isEnabled = defaults.bool(forKey: Key.usesLocation)
        city = Self.load(Key.city, from: defaults)
        search = Self.load(Key.search, from: defaults)
        // Como ciudad elegida y no como algo que se está escribiendo: si no, abrir Ajustes se la mandaría a Mapas.
        finder.finish(showing: city?.name ?? "")
        if isEnabled {
            // Lo guardado vale tal cual hasta que macOS diga algo, que puede tardar: ni se escribe ni se avisa a nadie.
            reading = Self.load(Key.reading, from: defaults)
            connect()
        } else {
            update()
        }
    }

    /// Mientras macOS no dice nada se cuenta con el permiso: si hay una lectura guardada es que lo había, porque al perderlo
    /// se borra; y si no la hay, da igual.
    public var choice: Choice { Self.choose(usesLocation: isEnabled, permission: permission ?? .granted, lastKnown: reading?.zone, city: city) }

    /// Encenderla es lo que pide el permiso.
    public var usesLocation: Bool {
        get { isEnabled }
        set {
            guard newValue != isEnabled else { return }
            isEnabled = newValue
            defaults.set(newValue, forKey: Key.usesLocation)
            if newValue {
                (asksIfUndecided, canRead) = (true, true)
                connect()
            } else {
                forgetReading()
                reader?.onPermissionChange = nil
                reader = nil
                permission = nil
            }
            update()
        }
    }

    /// `nil`: ninguna.
    public func setCity(_ new: ConcertCity?) {
        city = new
        finder.finish(showing: new?.name ?? "")
        save(new, Key.city)
        update()
    }

    /// Vuelve a preguntar, si macOS no tiene ya una respuesta.
    func ask() { reader?.ask() }

    /// Al abrir la app, con la primera página ya pintada, y al volver a ella. Mira dónde está solo si hace rato de la
    /// última vez.
    public func refresh() {
        canRead = true
        guard isEnabled, permission == .granted else { return }
        let elapsed = { (date: Date?) in date.map { self.now().timeIntervalSince($0) } ?? .infinity }
        if elapsed(reading?.date) >= Self.readingInterval, elapsed(lastAttempt) >= Self.retryInterval { read() }
    }

    var status: Status {
        guard isEnabled else { return .off }
        switch permission {
        // No se dice que falta el permiso sin saberlo.
        case nil: return reading != nil ? .inUse : .looking
        case .undecided: return .undecided
        case .denied: return .denied
        case .granted: return reading != nil ? .inUse : hasFailed && !isReading ? .failed : .looking
        }
    }

    // MARK: Por dentro

    private func connect() {
        let reader = makeReader()
        reader.onPermissionChange = { [weak self] in self?.permissionChanged($0) }
        self.reader = reader
    }

    private func permissionChanged(_ new: LocationPermission) {
        guard isEnabled else { return }
        let isNew = new != permission
        permission = new
        // Retirado, quizá con Presto cerrado.
        if new != .granted { forgetReading() } else if isNew, canRead { refresh() }
        if new == .undecided, asksIfUndecided { ask() }
        asksIfUndecided = false
        update()
    }

    private func read() {
        guard isEnabled, permission == .granted, task == nil, let reader else { return }
        lastAttempt = now()
        isReading = true
        task = Task { [weak self] in
            let zone = try? await reader.read()
            guard !Task.isCancelled else { return }
            self?.arrived(zone)
        }
    }

    private func arrived(_ zone: ConcertZone?) {
        task = nil
        isReading = false
        hasFailed = zone == nil
        if let zone {
            reading = Reading(zone: zone, date: now())
            save(reading, Key.reading)
        }
        update()
    }

    /// Sin permiso no se recuerda dónde estaba.
    private func forgetReading() {
        task?.cancel()
        task = nil
        (reading, lastAttempt, isReading, hasFailed) = (nil, nil, false, false)
        defaults.removeObject(forKey: Key.reading)
    }

    private func update() {
        let zone = choice.zone
        guard zone != search?.zone else { return }
        search = zone.map { ConcertSearch(zone: $0) }
        save(search, Key.search)
        onChange?(search)
    }

    private static func load<Value: Decodable>(_ key: String, from defaults: UserDefaults) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    private func save(_ value: (some Encodable)?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}
