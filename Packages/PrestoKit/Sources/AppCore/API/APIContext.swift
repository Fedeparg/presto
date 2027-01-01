import Foundation
import MusicAPI

/// Tienda e idioma con los que se piden los datos. Forman parte de la clave de caché,
/// así que hay que conocerlos para leer la caché sin tocar la red.
struct APIContext: Sendable, Hashable, Codable {
    var storefront: String
    var language: String?
}

/// Petición sin el tipo de su respuesta: su clave de caché y la forma de pedir los bytes.
struct RawRequest: Sendable {
    /// Todo lo que se guarda con este principio se borra al cambiar de cuenta.
    static let accountPrefix = "/v1/me/"
    /// Y dentro de eso, delante de las rutas del catálogo que dependen de quién las pide.
    static let personalCatalogPrefix = accountPrefix + "~"

    let cacheKey: String
    /// Con la que lo guardaba la 0.1, que llevaba el desfase horario. Solo se lee.
    private(set) var formerKey: String?
    let fetch: @Sendable (MusicAPIClient) async throws -> Data

    /// - Parameter timeZone: el desfase horario se mira al pedir: una página sigue montada durante un viaje o un
    ///   cambio de hora.
    init<Response>(
        _ request: APIRequest<Response>, context: APIContext,
        timeZone: @escaping @Sendable () -> TimeZone = { .current }, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        let resolved = request.resolved(storefront: context.storefront, language: context.language)
        // Lo que depende de quién lo pide se guarda con lo demás de la cuenta, aunque su ruta sea del catálogo
        // (la emisora personal, la letra): es lo que se borra al cerrar la sesión. Solo cambia la clave, no la URL.
        // El desfase horario tampoco cuenta: con el cambio de hora o en un viaje, Inicio saldría en blanco.
        let isPersonal = resolved.requiresUserToken && !resolved.path.hasPrefix(Self.accountPrefix)
        let prefix = isPersonal ? Self.personalCatalogPrefix : ""
        cacheKey = prefix + resolved.setting("timezone", to: nil).cacheKey
        formerKey = resolved["timezone"] == nil ? nil : prefix + resolved.updatingTimeZone(timeZone(), date: now()).cacheKey
        fetch = { try await $0.data(for: resolved.updatingTimeZone(timeZone(), date: now())) }
    }

    init(cacheKey: String, fetch: @escaping @Sendable (MusicAPIClient) async throws -> Data) {
        self.cacheKey = cacheKey
        self.fetch = fetch
    }
}

/// Elige el idioma de los textos que manda Apple (títulos de las filas de Inicio, géneros…).
enum LanguageChooser {
    /// El primer idioma del usuario que la tienda admita; si ninguno, el de la tienda.
    ///
    /// - Parameters:
    ///   - preferred: idiomas del sistema por orden de preferencia, p. ej. `["en-GB", "es-ES"]`.
    ///   - supported: los que admite la tienda, p. ej. `["es-ES", "en-GB", "ca"]`.
    static func choose(preferred: [String], supported: [String], fallback: String?) -> String? {
        for wanted in preferred {
            if let exact = supported.first(where: { $0.caseInsensitiveCompare(wanted) == .orderedSame }) { return exact }
            let wantedParts = parts(wanted)
            // Mismo idioma con otra región. Si los dos llevan escritura (zh-Hans, zh-Hant), tiene que coincidir.
            let partial = supported.first { candidate in
                let candidateParts = parts(candidate)
                guard candidateParts.language == wantedParts.language else { return false }
                if let a = candidateParts.script, let b = wantedParts.script { return a == b }
                return true
            }
            if let partial { return partial }
        }
        return fallback
    }

    private static func parts(_ tag: String) -> (language: String, script: String?) {
        let pieces = tag.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" })
        let script = pieces.dropFirst().first { $0.count == 4 }.map(String.init)
        return (pieces.first.map(String.init) ?? tag.lowercased(), script)
    }
}
