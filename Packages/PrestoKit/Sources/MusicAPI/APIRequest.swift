import Foundation

/// Descripción de una petición GET a la API: ruta y parámetros, sin tokens ni servidor.
/// `Response` es el tipo con el que se decodifica la respuesta.
///
/// Los parámetros se guardan ya normalizados, así que dos peticiones equivalentes son
/// iguales y comparten `cacheKey` aunque se construyan en distinto orden.
public struct APIRequest<Response: Decodable & Sendable>: Hashable, Sendable {
    /// Ruta absoluta, p. ej. `/v1/me/library/albums`. En las de catálogo la tienda puede
    /// estar aún sin rellenar (`{storefront}`); la pone el cliente o `resolved(storefront:language:)`.
    public let path: String
    /// Parámetros ordenados por nombre, sin repetidos y sin codificar.
    public let parameters: [APIParameter]

    public init(path: String, parameters: [String: String] = [:]) {
        self.init(path: path, normalizing: parameters)
    }

    /// Petición a partir de una ruta relativa de la API, como las que llegan en `next` y `href`.
    /// `nil` si no es una ruta absoluta dentro del mismo servidor.
    public init?(relativeURL: String) {
        guard relativeURL.hasPrefix("/"), !relativeURL.hasPrefix("//") else { return nil }
        let parts = relativeURL.split(separator: "?", maxSplits: 1)
        var parameters: [String: String] = [:]
        if parts.count == 2 {
            for pair in parts[1].split(separator: "&") {
                let sides = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                parameters[Self.decodeQuery(sides[0])] = sides.count == 2 ? Self.decodeQuery(sides[1]) : ""
            }
        }
        self.init(path: String(parts[0]), normalizing: parameters)
    }

    private init(path: String, normalizing parameters: [String: String]) {
        self.path = path
        self.parameters = parameters
            .compactMap { name, value in
                // `offset=0` es lo mismo que no pedirlo.
                if name == "offset", value == "0" { return nil }
                return APIParameter(name: name, value: APIParameter.normalize(value, for: name))
            }
            .sorted { $0.name < $1.name }
    }

    /// Clave canónica y estable, apta como clave primaria de la caché. No contiene tokens.
    ///
    /// Solo distingue tienda e idioma si la petición ya los lleva: para guardar en caché, usa
    /// la clave de `resolved(storefront:language:)`.
    public var cacheKey: String {
        guard !parameters.isEmpty else { return path }
        return path + "?" + parameters.map { Self.encodeQuery($0.name) + "=" + Self.encodeQuery($0.value) }.joined(separator: "&")
    }

    /// Las rutas `/v1/me/` necesitan el token de usuario además del de la app. También la emisora
    /// personal, que está en una ruta de catálogo pero depende de quién la pida.
    public var requiresUserToken: Bool {
        path.hasPrefix("/v1/me/") || self["filter[identity]"] == "personal"
            // La relación con la biblioteca de un recurso del catálogo.
            || (path.hasPrefix("/v1/catalog/") && path.hasSuffix("/library"))
            // La letra va con la suscripción: sin el token de usuario Apple responde 404, igual
            // que si la canción no tuviera letra (comprobado con canciones que sí la tienen).
            || (path.hasPrefix("/v1/catalog/") && (path.hasSuffix("/lyrics") || path.hasSuffix("/syllable-lyrics")))
    }

    /// Indica si falta por rellenar la tienda.
    public var needsStorefront: Bool { path.contains(APIPath.storefrontPlaceholder) }

    public subscript(name: String) -> String? { parameters.first { $0.name == name }?.value }

    /// Copia con un parámetro cambiado, o quitado si el valor es `nil`.
    public func setting(_ name: String, to value: String?) -> Self {
        var all = dictionary
        all[name] = value
        return Self(path: path, normalizing: all)
    }

    /// Copia con el desfase horario de esa fecha, si la petición lleva uno.
    public func updatingTimeZone(_ timeZone: TimeZone = .current, date: Date = Date()) -> Self {
        self["timezone"] == nil ? self : setting("timezone", to: APIParameter.offset(of: timeZone, at: date))
    }

    /// Copia que empieza en otro elemento. Con `Page.total` permite pedir varias páginas a la vez.
    public func at(offset: Int) -> Self { setting("offset", to: String(offset)) }

    /// Copia con la tienda y el idioma puestos. No pisa un idioma que la petición ya lleve.
    public func resolved(storefront: String?, language: String?) -> Self {
        var all = dictionary
        if let language, all["l"] == nil { all["l"] = language }
        let path = storefront.map { self.path.replacingOccurrences(of: APIPath.storefrontPlaceholder, with: $0) } ?? path
        return Self(path: path, normalizing: all)
    }

    /// Petición de la página siguiente a partir del `next` de la respuesta.
    ///
    /// Apple no repite en `next` parámetros como `limit`, `include`, `fields` o `platform`; sin
    /// reponerlos, la segunda página llegaría con otro tamaño, sin relaciones y con todos los campos. En Inicio, sin
    /// `name` y `timezone` sería además la de la portada antigua.
    public func following(_ next: String?) -> Self? {
        guard let next, let base = Self(relativeURL: next) else { return nil }
        var all = base.dictionary
        for parameter in parameters where parameter.isInheritedByNextPage && all[parameter.name] == nil {
            all[parameter.name] = parameter.value
        }
        return Self(path: base.path, normalizing: all)
    }

    /// Decodifica bytes ya descargados (de la red o de la caché). Es síncrona: no la llames
    /// desde el hilo principal con respuestas grandes.
    public func decode(_ data: Data) throws -> Response {
        try MusicAPIDecoder.decode(Response.self, from: data)
    }

    private var dictionary: [String: String] {
        Dictionary(parameters.map { ($0.name, $0.value) }, uniquingKeysWith: { $1 })
    }

    private static func encodeQuery(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: APIPath.queryAllowed) ?? text
    }

    private static func decodeQuery(_ text: Substring) -> String {
        // Apple escribe los espacios como `+` en `next`.
        let spaced = text.replacingOccurrences(of: "+", with: " ")
        return spaced.removingPercentEncoding ?? spaced
    }
}

extension APIRequest {
    /// Petición de la página siguiente, o `nil` si esta es la última.
    public func next<Element>(after page: Page<Element>) -> Self? where Response == Page<Element> {
        following(page.next)
    }

    /// Petición de la página siguiente de una lista que vino dentro de la respuesta: el contenido de
    /// una sala, las canciones de una playlist, una vista de un artista… `nil` si no hay más.
    ///
    /// Conserva los campos pedidos en la petición principal, pero no lo que solo valía para ella:
    /// `limit`, `include` o `extend` sin tipo se referían al recurso, no a esta lista. La página
    /// siguiente que se pida a partir de esta ya se obtiene con `next(after:)`.
    public func next<Element>(within page: Page<Element>, limit: Int? = nil) -> APIRequest<Page<Element>>? {
        guard let next = page.next, let base = APIRequest<Page<Element>>(relativeURL: next) else { return nil }
        var all = Dictionary(parameters.filter(\.isInheritedByNestedPage).map { ($0.name, $0.value) }, uniquingKeysWith: { $1 })
        for parameter in base.parameters { all[parameter.name] = parameter.value }
        if let limit { all["limit"] = String(limit) }
        return APIRequest<Page<Element>>(path: base.path, parameters: all)
    }
}

/// Parámetro de una petición, sin codificar.
public struct APIParameter: Hashable, Sendable {
    public let name: String
    public let value: String

    /// Desfase horario como lo quiere Apple: `+01:00`.
    static func offset(of timeZone: TimeZone, at date: Date) -> String {
        let seconds = timeZone.secondsFromGMT(for: date), minutes = abs(seconds) / 60
        return (seconds < 0 ? "-" : "+") + String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    /// Nombre sin lo que va entre corchetes: `include[songs]` → `include`.
    private static func base(_ name: String) -> Substring { name.prefix { $0 != "[" } }

    var isInheritedByNextPage: Bool {
        ["limit", "include", "extend", "fields", "filter", "omit", "sort", "format", "art", "l", "platform", "name", "timezone", "types", "meta"].contains(Self.base(name))
    }

    /// Lo que también vale para una lista que cuelga del recurso pedido: qué campos se quieren de
    /// cada tipo y las relaciones con tipo (`include[songs]`). Also typed `meta`: the rest of a long album needs it again.
    var isInheritedByNestedPage: Bool {
        switch Self.base(name) {
        case "fields", "omit", "format", "art", "l", "platform": true
        case "include", "extend", "meta": name.hasSuffix("]")
        default: false
        }
    }

    /// Ordena las listas en las que el orden no significa nada. `ids` se deja como viene: fija
    /// el orden de la respuesta.
    static func normalize(_ value: String, for name: String) -> String {
        guard value.contains(","), ["include", "extend", "types", "kinds", "views", "with", "fields", "omit"].contains(base(name)) else { return value }
        return Set(value.split(separator: ",")).sorted().joined(separator: ",")
    }
}

enum APIPath {
    static let storefrontPlaceholder = "{storefront}"

    static let queryAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~,")

    /// Ruta de catálogo con la tienda por rellenar.
    static func catalog(_ components: String...) -> String { join("/v1/catalog/" + storefrontPlaceholder, components) }

    /// Ruta editorial (Novedades, Radio, salas) con la tienda por rellenar.
    static func editorial(_ components: String...) -> String { join("/v1/editorial/" + storefrontPlaceholder, components) }

    static func recommendation(_ components: String...) -> String { join("/v1/me/recommendations", components) }

    static func library(_ components: String...) -> String { join("/v1/me/library", components) }

    static func ratings(_ components: String...) -> String { join("/v1/me/ratings", components) }

    private static func join(_ root: String, _ components: [String]) -> String {
        components.reduce(root) { $0 + "/" + ($1.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? $1) }
    }
}
