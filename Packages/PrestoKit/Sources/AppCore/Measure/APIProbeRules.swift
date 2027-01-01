// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import Foundation

// Lo que la sonda de la API (`APIProbe`) decide sin red: qué puede escribir, cómo describe una
// respuesta sin copiar lo que trae y en qué se diferencian dos fotos de la cuenta.

/// Lo único que la sonda puede cambiar en la cuenta. Toda escritura pasa por aquí antes de salir:
/// una ruta que no esté prevista, o un identificador que no sea de la prueba, no se envía.
struct ProbePermit: Codable, Equatable {
    static let root = "p.playlistsroot"
    static let namePrefix = "Prueba Presto "
    /// Lo que se marca con «Sugerir menos».
    static let rated = ["songs", "albums", "playlists"]

    /// Trozo único que llevan los nombres de lo que se crea. Vacío, no se puede crear nada.
    var token = ""
    /// Identificadores de biblioteca de lo que ha creado o añadido la prueba.
    var mine: Set<String> = []
    /// Números de catálogo comprobados: ni estaban en la biblioteca ni tenían valoración.
    var outsiders: Set<String> = []
    /// Identificadores inventados que Apple dice que no existen. Solo valen para `DELETE`: sirven para
    /// saber si una ruta de borrado existe antes de crear algo que después haya que borrar.
    var invented: Set<String> = []

    /// Apunta algo como de la prueba, salvo que ya estuviera en la cuenta.
    mutating func claim(_ id: String, before: ProbeSnapshot) -> Bool {
        guard !id.isEmpty, id != Self.root, !before.contains(id) else { return false }
        mine.insert(id)
        return true
    }

    func isOwnName(_ name: String?) -> Bool {
        guard let name, !token.isEmpty else { return false }
        return name.hasPrefix(Self.namePrefix) && name.contains(token)
    }

    /// Por qué no se puede enviar. `nil`: adelante.
    func refusal(_ method: String, _ path: String, query: [String: String] = [:], body: [String: Any]? = nil) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count > 3, parts[0].isEmpty, parts[1] == "v1", parts[2] == "me",
              parts.dropFirst().allSatisfy({ $0.wholeMatch(of: /[A-Za-z0-9.\-]+/) != nil && $0 != ".." }) else { return "ruta que no es de la prueba" }
        let attributes = body?["attributes"] as? [String: Any]
        let isPlain = query.isEmpty

        switch (method, Array(parts.dropFirst(3))) {
        case ("POST", ["library", "playlist-folders"]), ("POST", ["library", "playlists"]):
            guard isPlain, isOwnName(attributes?["name"] as? String) else { return "el nombre no es de la prueba" }
            guard let relationships = body?["relationships"] as? [String: Any] else { return nil }
            guard Set(relationships.keys) == ["parent"], let parent = Self.target(relationships["parent"]), mine.contains(parent) else { return "la carpeta no es de la prueba" }
            return nil
        case ("PUT", let path) where path.count == 4 && path[0] == "library" && ["playlists", "playlist-folders"].contains(path[1]) && path[3] == "parent":
            guard isPlain, mine.contains(path[2]) else { return "lo que se mueve no es de la prueba" }
            guard let target = Self.target(body), target == Self.root || mine.contains(target) else { return "el destino no es de la prueba" }
            return nil
        case ("PATCH", let path) where path.count == 3 && path[0] == "library" && path[1] == "playlist-folders":
            guard isPlain, mine.contains(path[2]), isOwnName(attributes?["name"] as? String) else { return "la carpeta no es de la prueba" }
            return nil
        case ("DELETE", let path) where path.count == 3 && path[0] == "library" && ["playlist-folders", "playlists", "music-videos", "artists"].contains(path[1]):
            guard isPlain, mine.contains(path[2]) || invented.contains(path[2]) else { return "lo que se borra no es de la prueba" }
            return nil
        case ("POST", let path) where path.count == 3 && path[0] == "library" && path[1] == "pins":
            guard mine.contains(path[2]), Set(query.keys).isSubset(of: ["after"]) else { return "lo que se fija no es de la prueba" }
            return nil
        case ("DELETE", let path) where path.count == 3 && path[0] == "library" && path[1] == "pins":
            guard isPlain, mine.contains(path[2]) else { return "lo que se desfija no es de la prueba" }
            return nil
        case ("POST", ["library"]):
            guard Set(query.keys) == ["ids[music-videos]", "representation"], let id = query["ids[music-videos]"], outsiders.contains(id) else { return "el vídeo no es de la prueba" }
            return nil
        case ("PUT", let path) where path.count == 3 && path[0] == "ratings" && Self.rated.contains(path[1]):
            guard isPlain, outsiders.contains(path[2]), attributes?["value"] as? Int == -1 else { return "lo que se valora no es de la prueba" }
            return nil
        case ("DELETE", let path) where path.count == 3 && path[0] == "ratings" && Self.rated.contains(path[1]):
            guard isPlain, outsiders.contains(path[2]) else { return "lo que se valora no es de la prueba" }
            return nil
        default:
            return "escritura que la sonda no conoce"
        }
    }

    /// El único destino de `{"data":[{"id":…}]}`.
    private static func target(_ value: Any?) -> String? {
        guard let data = (value as? [String: Any])?["data"] as? [[String: Any]], data.count == 1 else { return nil }
        return data[0]["id"] as? String
    }
}

/// Una lectura suelta de la sonda. Siempre es un GET.
struct ProbeReading: Decodable, Equatable {
    /// Nombre del archivo donde queda la respuesta.
    var name: String
    /// `{storefront}` se cambia por la tienda de la cuenta.
    var path: String
    var query: [String: String]

    struct Refused: Error, CustomStringConvertible {
        var description: String
    }

    /// Solo rutas de la API y nombres que no salgan de la carpeta del informe.
    static func list(from data: Data) throws -> [ProbeReading] {
        let all = try JSONDecoder().decode([ProbeReading].self, from: data)
        for reading in all {
            guard reading.name.wholeMatch(of: /[a-z0-9-]+/) != nil else { throw Refused(description: "nombre no válido") }
            guard reading.path.hasPrefix("/v1/"), !reading.path.contains("?"), !reading.path.contains("..") else { throw Refused(description: "ruta que no es de la API: \(reading.name)") }
        }
        return all
    }
}

/// Identificadores de lo que hay en la cuenta. Solo se guarda junto al informe, nunca en el repositorio.
struct ProbeSnapshot: Codable, Equatable {
    struct Counts: Codable, Equatable {
        var songs = 0, albums = 0, artists = 0, videos = 0, playlists = 0, folders = 0, pins = 0
    }

    /// De biblioteca → de catálogo (vacío si no tiene).
    var songs: [String: String] = [:]
    var albums: Set<String> = []
    var artists: [String: String] = [:]
    var videos: [String: String] = [:]
    /// Playlist → fecha de su último cambio.
    var playlists: [String: String] = [:]
    /// Carpeta → lo que tiene dentro, en orden. La raíz siempre está.
    var tree: [String: [String]] = [:]
    /// En orden.
    var pins: [String] = []

    var counts: Counts {
        .init(songs: songs.count, albums: albums.count, artists: artists.count, videos: videos.count,
              playlists: playlists.count, folders: tree.keys.count { $0 != ProbePermit.root }, pins: pins.count)
    }

    func contains(_ id: String) -> Bool {
        songs[id] != nil || albums.contains(id) || artists[id] != nil || videos[id] != nil || playlists[id] != nil
            || tree[id] != nil || pins.contains(id) || tree.values.contains { $0.contains(id) }
    }

    /// Qué ha cambiado, sin identificadores. Vacío: la cuenta está igual.
    func differences(to now: ProbeSnapshot) -> [String] {
        var lines: [String] = []
        func compare(_ kind: String, _ old: Set<String>, _ new: Set<String>) {
            let added = new.subtracting(old).count, missing = old.subtracting(new).count
            if added > 0 { lines.append("\(kind): \(added) de más") }
            if missing > 0 { lines.append("\(kind): faltan \(missing)") }
        }
        compare("canciones", Set(songs.keys), Set(now.songs.keys))
        compare("álbumes", albums, now.albums)
        compare("artistas", Set(artists.keys), Set(now.artists.keys))
        compare("vídeos", Set(videos.keys), Set(now.videos.keys))
        compare("playlists", Set(playlists.keys), Set(now.playlists.keys))
        compare("carpetas", Set(tree.keys), Set(now.tree.keys))
        let dates = playlists.count { now.playlists[$0.key] != nil && now.playlists[$0.key] != $0.value }
        if dates > 0 { lines.append("playlists con otra fecha de cambio: \(dates)") }
        for (folder, children) in tree {
            guard let current = now.tree[folder], current != children else { continue }
            let what = Set(current) == Set(children) ? "otro orden" : "otro contenido"
            lines.append(folder == ProbePermit.root ? "raíz de playlists: \(what)" : "una carpeta: \(what)")
        }
        if pins != now.pins { lines.append(Set(pins) == Set(now.pins) ? "fijados: otro orden" : "fijados: otro contenido") }
        return lines
    }
}

/// Describe un JSON por sus claves y sus tipos, sin copiar lo que dice.
enum JSONShape {
    /// Claves cuyo valor es parte de la forma y no del contenido.
    private static let literal: Set<String> = ["type", "kind", "code", "status", "value"]

    /// `data[].attributes.name: texto`, una línea por ruta. Los elementos de una lista se suman.
    static func lines(_ value: Any) -> [String] {
        var found: [String: Set<String>] = [:]
        walk(value, path: "", key: "", into: &found)
        return found.map { "\($0.key): \($0.value.sorted().joined(separator: " | "))" }.sorted()
    }

    private static func walk(_ value: Any, path: String, key: String, into found: inout [String: Set<String>]) {
        switch value {
        case let object as [String: Any]:
            if object.isEmpty { found[path, default: []].insert("objeto vacío") }
            for (name, inner) in object {
                let safe = anonymous(name)
                walk(inner, path: path.isEmpty ? safe : path + "." + safe, key: name, into: &found)
            }
        case let list as [Any]:
            if list.isEmpty { found[path + "[]", default: []].insert("lista vacía") }
            for inner in list { walk(inner, path: path + "[]", key: key, into: &found) }
        default:
            found[path, default: []].insert(scalar(value, key: key))
        }
    }

    private static func scalar(_ value: Any, key: String) -> String {
        if value is NSNull { return "null" }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "sí" : "no" }
            return literal.contains(key) ? "\(number)" : "número"
        }
        guard let text = value as? String else { return "otro" }
        // El código de un error es un número largo, pero no identifica nada.
        if key == "code" { return "«\(text)»" }
        if literal.contains(key) { return "«\(anonymous(text))»" }
        if key == "id" || key.hasSuffix("Id") || key.hasSuffix("ID") {
            if text.allSatisfy(\.isNumber) { return "id numérico" }
            if let match = text.prefixMatch(of: /(ra|pl|[a-z])\./) { return "id \(match.output.0)…" }
            return "id"
        }
        if text.hasPrefix("https://") || text.hasPrefix("http://") { return "URL" }
        if text.hasPrefix("/v1/") { return "ruta" }
        if text.wholeMatch(of: /\d{4}-\d{2}-\d{2}(T.*)?/) != nil { return "fecha" }
        return text.isEmpty ? "texto vacío" : "texto"
    }

    /// Sin identificadores de la cuenta ni del catálogo. Deja la raíz de las playlists, que es la misma para todos.
    static func anonymous(_ text: String) -> String {
        text.replacing(/\b(ra|pl)\.[A-Za-z0-9\-]+/) { "\($0.output.1).{id}" }
            .replacing(/\b([pilr])\.[A-Za-z0-9\-]+/) { $0.output.0 == ProbePermit.root ? ProbePermit.root : "\($0.output.1).{id}" }
            .replacing(/[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}/, with: "{uuid}")
            .replacing(/\d{5,}/, with: "{id}")
    }
}
#endif
