// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import AppKit
import Foundation
import Metrics
import MusicAPI

/// Sonda de la API de Apple Music: averigua con la cuenta de verdad qué llamadas funcionan antes de
/// escribir la función que las usaría. La lanza `Scripts/api-probe.sh` con `PRESTO_API_PROBE=/ruta.json`.
///
/// Como `EditCheck`, solo crea cosas de prueba y las quita después:
/// - antes de escribir guarda los identificadores de todo lo que hay en la cuenta;
/// - cada escritura pasa por `ProbePermit`, que solo deja tocar lo que ha creado la prueba o lo del
///   catálogo que se ha comprobado que no estaba;
/// - las escrituras no se repiten: cualquier respuesta que no sea la esperada para esa parte;
/// - al acabar vuelve a pedirlo todo y lo compara; lo que sobre y sea de la prueba, lo borra.
///
/// No pasa por `MusicAPIClient` porque interesa la respuesta tal cual (código, cuerpo) y un solo intento.
/// El informe describe las respuestas por sus claves y tipos (`JSONShape`), nunca por su contenido. El
/// `.state.json` que deja al lado sí lleva identificadores de la cuenta: sirve para repetir la limpieza con
/// `PRESTO_API_PROBE_RESUME=/ruta.state.json` y no debe salir de su carpeta temporal.
///
/// Con `PRESTO_API_PROBE_GET=/lista.json` no hace nada de lo anterior: pide esas rutas y guarda lo que contestan.
@MainActor
enum APIProbe {
    enum Area: String, CaseIterable {
        case stations = "emisora", credits = "creditos", routes = "rutas", suggestLess = "sugerir-menos"
        case video, folders = "carpetas", nestedFolders = "carpetas-anidadas", pins = "fijados"

        /// No escriben nada: también se hacen en el ensayo.
        var isReadOnly: Bool { self == .stations || self == .credits }
    }

    struct Report: Codable {
        struct Call: Codable {
            var area: String
            var note: String
            var method: String
            /// Sin identificadores.
            var path: String
            var body: String?
            var usesUserToken: Bool
            /// 0: no hubo respuesta.
            var status = 0
            var milliseconds = 0.0
            var error: String?
            var shape: [String] = []
            /// Lo que tarda después una lectura en enseñar el cambio, desde que Apple contesta.
            var settleMs: Double?
            /// Se ha dejado de esperar sin verlo.
            var neverSettled: Bool?
        }

        var areas: [String] = []
        var calls: [Call] = []
        var findings: [String] = []
        var notes: [String] = []
        var cleanup: [String] = []
        var before: ProbeSnapshot.Counts?
        var after: ProbeSnapshot.Counts?
        /// La cuenta ha quedado como estaba.
        var restored: Bool?
        var leftovers: [String] = []
        /// Lo de la prueba que aún contesta por su identificador, y si es solo una lápida.
        var traces: [String: Int]?
        var screenLocked = false
    }

    /// Se guarda antes de cada escritura, para poder limpiar aunque la app se cierre a medias.
    struct State: Codable {
        var before = ProbeSnapshot()
        var after: ProbeSnapshot?
        var permit = ProbePermit()
        /// Números de catálogo de lo que se ha valorado y añadido.
        var rated: Set<String> = []
        var videos: Set<String> = []
    }

    private struct Reply {
        var status: Int
        var json: [String: Any]
        /// Posición en el informe.
        var call = -1

        var data: [[String: Any]] { json["data"] as? [[String: Any]] ?? [] }
        var firstID: String? { data.first?["id"] as? String }
    }

    /// Para una parte de la sonda. Lo que hubiera creado se limpia igual.
    private struct Stop: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    private struct Loose: Decodable, Sendable {}

    private static var report = Report()
    private static var state = State()
    private static var output = URL(fileURLWithPath: "/dev/null")
    private static var area = ""
    private static var allowsWrites = false
    private static var context = APIContext(storefront: "")
    private static var developerTokens: WebDeveloperTokenProvider!
    private static var developerToken = ""
    private static var userToken = ""

    private static var environment: AppEnvironment { .shared }

    // MARK: Guion

    static func run(output: URL) async -> Never {
        self.output = output
        let variables = ProcessInfo.processInfo.environment
        report.screenLocked = ScreenLock.isLocked
        // Por si algo se queda colgado. La limpieza se puede repetir aparte con el `.state.json`.
        Task.detached {
            try? await Task.sleep(for: .seconds(1800))
            exit(3)
        }
        let isDry = variables["PRESTO_API_PROBE_DRY"] == "1"
        allowsWrites = !isDry && LibraryEditor.writesAllowed(variables)
        do {
            context = try await environment.access.ready().context
            developerTokens = WebDeveloperTokenProvider(cacheFile: environment.paths.developerToken)
            developerToken = try await developerTokens.developerToken(replacing: nil)
            userToken = try await SystemUserTokens().userToken(developerToken: developerToken, forceRefresh: false)
        } catch {
            report.notes.append("Sin acceso a la API: \(describe(error))")
            finish(code: 1)
        }

        if let list = variables["PRESTO_API_PROBE_GET"], !list.isEmpty { await readings(from: URL(fileURLWithPath: list)) }

        if let resume = variables["PRESTO_API_PROBE_RESUME"], !resume.isEmpty {
            guard allowsWrites, let saved = try? JSONDecoder().decode(State.self, from: Data(contentsOf: URL(fileURLWithPath: resume))) else {
                report.notes.append("No se puede leer el estado guardado, o las escrituras están apagadas.")
                finish(code: 1)
            }
            state = saved
            report.before = state.before.counts
            report.notes.append("Solo limpieza, a partir de un estado guardado.")
            await restore()
            finish(code: report.restored == true ? 0 : 1)
        }

        // La sincronización de la app también pide la biblioteca entera: se la deja acabar.
        await waitForSync(timeout: .seconds(240))
        do {
            state.before = try await snapshot()
        } catch {
            report.notes.append("No se ha podido leer la cuenta antes de empezar: \(describe(error)). No se ha escrito nada.")
            finish(code: 1)
        }
        state.permit.token = String(UUID().uuidString.prefix(6))
        report.before = state.before.counts
        save()

        let chosen = (variables["PRESTO_API_PROBE_ONLY"] ?? "").split(separator: ",").map(String.init)
        let unknown = chosen.filter { Area(rawValue: $0) == nil }
        guard unknown.isEmpty else {
            report.notes.append("No existe: \(unknown.joined(separator: ", ")). Valen: \(Area.allCases.map(\.rawValue).joined(separator: ", ")).")
            finish(code: 1)
        }
        for next in Area.allCases where chosen.isEmpty || chosen.contains(next.rawValue) {
            area = next.rawValue
            guard next.isReadOnly || allowsWrites else {
                await rehearse(next)
                continue
            }
            report.areas.append(area)
            do {
                switch next {
                case .stations: try await stations()
                case .credits: try await credits()
                case .routes: try await routes()
                case .suggestLess: try await suggestLess()
                case .video: try await video()
                case .folders: try await folders()
                case .nestedFolders: try await nestedFolders()
                case .pins: try await pins()
                }
            } catch {
                report.notes.append("\(area): se ha parado. \(describe(error))")
            }
            if !next.isReadOnly { await cleanUp() }
            save()
        }
        area = "final"
        if allowsWrites {
            await restore()
        } else {
            do {
                let again = try await snapshot()
                state.after = again
                report.after = again.counts
                report.leftovers = state.before.differences(to: again)
                report.restored = report.leftovers.isEmpty
            } catch {
                report.notes.append("La segunda lectura de la cuenta ha fallado: \(describe(error))")
            }
        }
        finish(code: report.restored == true ? 0 : 1)
    }

    /// Ensayo de una parte que escribe: solo se mira si hay con qué probarla.
    private static func rehearse(_ next: Area) async {
        do {
            switch next {
            case .suggestLess:
                for kind in ProbePermit.rated {
                    let found = try await outsider(kind) != nil
                    report.notes.append("Ensayo: alguno de \(kind) de las listas sin biblioteca ni valoración: \(found).")
                }
            case .video:
                let video = try await outsiderVideo()
                report.notes.append("Ensayo: vídeo de las listas que no está en la biblioteca, sin álbum: \(video != nil); sus artistas ya están en la biblioteca: \(video.map { "\($0.artistsAreKnown)" } ?? "—").")
            case .folders, .nestedFolders:
                let children = state.before.tree[ProbePermit.root] ?? []
                report.notes.append("Ensayo: la raíz tiene \(children.count) elementos y la cuenta \(state.before.counts.folders) carpetas.")
            case .pins:
                let reply = try await read("Los fijados de ahora", pinsPath, ["limit": "25"])
                report.notes.append("Ensayo: \(reply.data.count) fijados; tipos en orden: \(reply.data.map { $0["type"] as? String ?? "?" }.joined(separator: ", ")).")
            case .stations, .credits, .routes: break
            }
        } catch {
            report.notes.append("Ensayo de \(next.rawValue): \(describe(error))")
        }
    }

    // MARK: Emisoras y créditos (solo lectura)

    private static func stations() async throws {
        let songs = try await chart("songs", limit: 10)
        guard songs.count >= 3 else { throw Stop("la lista de éxitos no trae canciones") }
        var artists: [String] = []
        for (index, song) in songs.prefix(3).enumerated() {
            let reply = try await read("Emisora de una canción (\(index + 1) de 3)", catalog("songs/\(song)/station"))
            finding("Emisora de la canción \(index + 1): \(reply.data.count) elemento, id = ra.<id de la canción>: \(reply.firstID == "ra.\(song)")")
            if let artist = items(try await json(catalog("songs/\(song)/artists"))).first?["id"] as? String, !artists.contains(artist) { artists.append(artist) }
        }
        try await read("La misma, sin token de usuario", catalog("songs/\(songs[0])/station"), user: false)
        for (index, artist) in artists.enumerated() {
            let reply = try await read("Emisora de un artista (\(index + 1) de \(artists.count))", catalog("artists/\(artist)/station"))
            finding("Emisora del artista \(index + 1): \(reply.data.count) elemento, id = ra.<id del artista>: \(reply.firstID == "ra.\(artist)")")
        }
        try await read("Pedir la emisora por su id construido (canción)", catalog("stations/ra.\(songs[0])"))
        if let artist = artists.first {
            try await read("Emisora de un artista, sin token de usuario", catalog("artists/\(artist)/station"), user: false)
            try await read("Pedir la emisora por su id construido (artista)", catalog("stations/ra.\(artist)"))
        }
    }

    private static func credits() async throws {
        let songs = try await chart("songs", limit: 10)
        // 5 es la música clásica en todas las tiendas.
        let classical = try await chart("songs", limit: 5, genre: "5")
        guard songs.count >= 2 else { throw Stop("la lista de éxitos no trae canciones") }
        let chosen = [songs[0], songs[songs.count - 1]] + classical.prefix(1)
        for (index, song) in chosen.enumerated() {
            let name = index == 2 ? "canción 3, de la lista de clásica" : "canción \(index + 1)"
            for user in [false, true] {
                let token = user ? "con token de usuario" : "sin token de usuario"
                let included = try await read("include=credits, \(name), \(token)", catalog("songs/\(song)"), ["include": "credits"], user: user)
                describeCredits((included.data.first?["relationships"] as? [String: Any])?["credits"] as? [String: Any], "include=credits, \(name), \(token)")
                let direct = try await read("/credits, \(name), \(token)", catalog("songs/\(song)/credits"), user: user)
                describeCredits(direct.json, "/credits, \(name), \(token)")
            }
        }
        for language in ["en-GB", "es-ES"] {
            let reply = try await read("/credits en \(language)", catalog("songs/\(songs[0])/credits"), ["l": language], user: false)
            describeCredits(reply.json, "/credits en \(language)")
        }
        // ¿Qué contesta cuando no hay? Se busca una entre las listas de varios géneros.
        var asked = 0
        for genre in [nil, "5", "11", "7", "6"] {
            for song in try await chart("songs", limit: 30, genre: genre) {
                asked += 1
                let reply = try await exchange("GET", catalog("songs/\(song)/credits"), [:], body: nil, user: false)
                guard reply.status != 200 || reply.data.isEmpty else { continue }
                try await read("Una canción sin créditos, /credits", catalog("songs/\(song)/credits"), user: false)
                try await read("Una canción sin créditos, include=credits", catalog("songs/\(song)"), ["include": "credits"], user: false)
                return finding("La primera canción sin créditos es la número \(asked) de las preguntadas")
            }
        }
        finding("Las \(asked) canciones de las listas preguntadas tienen créditos: no se ha visto qué contesta cuando no hay")
    }

    /// Grupos y cuántas personas, sin sus nombres. Los títulos de los grupos los pone Apple.
    private static func describeCredits(_ page: [String: Any]?, _ name: String) {
        guard let page else { return finding("\(name): sin la relación «credits»") }
        let groups = items(page).map { group -> String in
            let people = items((group["relationships"] as? [String: Any])?["credit-artists"] as? [String: Any])
            let roles = people.reduce(0) { $0 + ((attributes($1)["roleNames"] as? [Any])?.count ?? 0) }
            return "\(attributes(group)["kind"] ?? "?") «\(attributes(group)["title"] ?? "?")»: \(people.count) personas, \(roles) papeles"
        }
        finding("\(name): \(groups.isEmpty ? "ningún grupo" : groups.joined(separator: "; "))")
    }

    // MARK: ¿Existen las rutas de borrado?

    /// `DELETE` de identificadores inventados que Apple dice que no existen: no cambia nada, y enseña si
    /// Apple atiende ese método en esa ruta. Se hace antes de crear nada que luego haya que borrar.
    /// Borrar playlists funciona (comprobado con `EditCheck`) y borrar artistas no tiene sentido: son la
    /// referencia de cada lado.
    private static func routes() async throws {
        for (kind, prefix) in [("playlists", "p"), ("playlist-folders", "p"), ("music-videos", "i"), ("artists", "r")] {
            let id = prefix + "." + String((0..<15).map { _ in "abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789".randomElement()! })
            guard !state.before.contains(id) else { throw Stop("el identificador inventado existe") }
            let found = try await read("Leer un identificador inventado de \(kind)", "/v1/me/library/\(kind)/\(id)")
            guard found.status == 404, found.data.isEmpty else {
                report.notes.append("rutas: \(kind) no responde 404 a un identificador inventado; no se prueba su borrado.")
                continue
            }
            state.permit.invented.insert(id)
            let reply = try await write("Borrar un identificador inventado de \(kind)", "DELETE", "/v1/me/library/\(kind)/\(id)", expecting: 200...599)
            finding("DELETE \(kind)/{inventado}: \(reply.status) \(report.calls[reply.call].error ?? "")")
        }
    }

    // MARK: Sugerir menos

    /// Con una canción, un álbum y una playlist. Cada uno se deja como estaba antes de pasar al siguiente.
    private static func suggestLess() async throws {
        for kind in ProbePermit.rated {
            guard let id = try await outsider(kind) else { throw Stop("en las listas no hay ninguno de \(kind) sin biblioteca y sin valoración") }
            state.permit.outsiders.insert(id)
            state.rated.insert("\(kind)/\(id)")
            let all = "/v1/me/ratings/\(kind)", path = "\(all)/\(id)"
            try await read("Antes: sin valoración, por ids", all, ["ids": id])
            try await read("Antes: sin valoración, de una en una", path)
            let put = try await write("Sugerir menos", "PUT", path, body: ["type": "rating", "attributes": ["value": -1]])
            guard await settle(put, { try await rating(kind, id) == -1 }) else { throw Stop("la valoración no aparece") }
            try await read("Leer la valoración, por ids", all, ["ids": id])
            try await read("Leer la valoración, de una en una", path)
            finding("Sugerir menos en \(kind) lo mete en la biblioteca: \(try await counterpart(kind, id) != nil)")
            let undo = try await write("Deshacerlo", "DELETE", path)
            guard await settle(undo, { try await rating(kind, id) == nil }) else { throw Stop("la valoración no se va") }
            try await read("Después: sin valoración", all, ["ids": id])
        }
    }

    // MARK: Vídeo musical

    private static func video() async throws {
        guard let video = try await outsiderVideo() else { throw Stop("ningún vídeo de las listas está fuera de la biblioteca y sin álbum") }
        finding("El vídeo elegido no tiene álbum; sus artistas ya estaban en la biblioteca: \(video.artistsAreKnown)")
        state.permit.outsiders.insert(video.id)
        state.videos.insert(video.id)
        try await read("Antes: el vídeo no está en la biblioteca", catalog("music-videos/\(video.id)/library"))
        let add = try await write("Añadir el vídeo", "POST", "/v1/me/library", ["ids[music-videos]": video.id, "representation": "ids"])
        var id: String?
        await settle(add) { id = try await counterpart("music-videos", video.id); return id != nil }
        guard let id else { throw Stop("el vídeo no aparece en la biblioteca") }
        guard state.permit.claim(id, before: state.before) else { throw Stop("el vídeo ya estaba en la biblioteca con ese identificador: no se quita") }
        save()
        try await read("El vídeo ya en la biblioteca", catalog("music-videos/\(video.id)/library"))
        try await read("El vídeo por su id de biblioteca", "/v1/me/library/music-videos/\(id)")
        let listed = await wait(60) { try await list("music-videos").contains { $0["id"] as? String == id } }
        finding("El vídeo sale en la lista de vídeos de la biblioteca: \(listed)")
        let during = try await snapshot()
        finding("Con el vídeo añadido, la cuenta cambia en: \(state.before.differences(to: during).joined(separator: "; "))")

        let remove = try await write("Quitar el vídeo", "DELETE", "/v1/me/library/music-videos/\(id)")
        guard await settle(remove, { try await counterpart("music-videos", video.id) == nil }) else { throw Stop("el vídeo sigue ahí") }
        try await read("Después: el vídeo por su id de biblioteca", "/v1/me/library/music-videos/\(id)")
        try await read("Después: el vídeo ya no está en la biblioteca", catalog("music-videos/\(video.id)/library"))
        let unlisted = await wait(60) { try await !list("music-videos").contains { $0["id"] as? String == id } }
        finding("El vídeo deja de salir en la lista: \(unlisted)")
    }

    // MARK: Carpetas

    private static func folders() async throws {
        let name = ProbePermit.namePrefix + state.permit.token
        let folder = try await create("playlist-folders", name: name + " carpeta", note: "Crear una carpeta")
        try await read("La carpeta", folderPath(folder))
        try await read("Lo que hay dentro, vacía", folderPath(folder) + "/children")

        let inside = try await create("playlists", name: name + " dentro", parent: folder, note: "Crear una playlist dentro de la carpeta")
        try await read("Lo que hay dentro, con una playlist", folderPath(folder) + "/children")
        try await read("La carpeta de esa playlist", "/v1/me/library/playlists/\(inside)/parent")

        let outside = try await create("playlists", name: name + " fuera", note: "Crear una playlist en la raíz")
        try await read("La carpeta de una playlist de la raíz", "/v1/me/library/playlists/\(outside)/parent")

        try await move("playlists", outside, to: folder, note: "Mover una playlist a la carpeta")
        try await move("playlists", outside, to: ProbePermit.root, note: "Sacarla a la raíz")

        let renamed = name + " carpeta bis"
        let rename = try await write("Cambiar el nombre de la carpeta", "PATCH", folderPath(folder), body: ["attributes": ["name": renamed]])
        let isRenamed = await settle(rename) { attributes(items(try await json(folderPath(folder))).first ?? [:])["name"] as? String == renamed }
        finding("La carpeta cambia de nombre: \(isRenamed)")

        try await move("playlists", inside, to: ProbePermit.root, note: "Vaciar la carpeta: sacar la otra playlist")
        try await deleteFolder(folder)
        for id in [inside, outside] {
            let stillThere = try await tree()[ProbePermit.root]?.contains(id) == true
            finding("Al borrar la carpeta vacía, la playlist que salió de ella sigue en la raíz: \(stillThere)")
            try await deletePlaylist(id)
        }
    }

    private static func nestedFolders() async throws {
        let name = ProbePermit.namePrefix + state.permit.token
        let outer = try await create("playlist-folders", name: name + " fuera", note: "Crear una carpeta en la raíz")
        let inner = try await create("playlist-folders", name: name + " dentro", parent: outer, note: "Crear una carpeta dentro de otra")
        try await move("playlist-folders", inner, to: ProbePermit.root, note: "Sacar la carpeta a la raíz")
        try await move("playlist-folders", inner, to: outer, note: "Mover una carpeta a otra")
        try await move("playlist-folders", inner, to: ProbePermit.root, note: "Sacarla otra vez, para borrarlas vacías")
        try await deleteFolder(inner)
        try await deleteFolder(outer)
    }

    /// Crea algo con un nombre de la prueba y espera a verlo en su carpeta.
    private static func create(_ kind: String, name: String, parent: String? = nil, note: String) async throws -> String {
        var body: [String: Any] = ["attributes": ["name": name]]
        if let parent { body["relationships"] = ["parent": ["data": [["id": parent, "type": "library-playlist-folders"]]]] }
        let reply = try await write(note, "POST", "/v1/me/library/\(kind)", body: body)
        var id = reply.firstID
        if id == nil {
            await wait(30) {
                id = try await children(parent ?? ProbePermit.root).first { attributes($0)["name"] as? String == name }?["id"] as? String
                return id != nil
            }
        }
        guard let id, state.permit.claim(id, before: state.before) else { throw Stop("no se sabe qué identificador tiene lo creado") }
        save()
        let folder = parent ?? ProbePermit.root
        guard await settle(reply, { try await children(folder).contains { $0["id"] as? String == id } }) else { throw Stop("lo creado no aparece en su carpeta") }
        return id
    }

    private static func move(_ kind: String, _ id: String, to folder: String, note: String) async throws {
        let reply = try await write(note, "PUT", "/v1/me/library/\(kind)/\(id)/parent", body: ["data": [["id": folder, "type": "library-playlist-folders"]]])
        guard await settle(reply, {
            let tree = try await tree()
            return tree.filter { $0.value.contains(id) }.map(\.key) == [folder]
        }) else { throw Stop("«\(note)»: el cambio no se ve") }
    }

    /// Solo si es de la prueba, lleva su nombre y no tiene nada dentro.
    private static func deleteFolder(_ id: String) async throws {
        guard state.permit.mine.contains(id), let item = items(try await json(folderPath(id))).first, item["id"] as? String == id,
              item["type"] as? String == "library-playlist-folders", state.permit.isOwnName(attributes(item)["name"] as? String) else { throw Stop("la carpeta no es la de la prueba: no se borra") }
        guard try await children(id).isEmpty else { throw Stop("la carpeta no está vacía: no se borra") }
        let reply = try await write("Borrar la carpeta vacía", "DELETE", folderPath(id))
        let start = ContinuousClock.now
        guard await settle(reply, { try await !tree().values.contains { $0.contains(id) } }) else { throw Stop("la carpeta sigue en la lista") }
        // Sale de la lista antes de que Apple deje de contestar a su identificador con lo que tenía.
        let isGone = await wait(180) { items(try await json(folderPath(id))).allSatisfy(isTombstone) }
        finding("La carpeta borrada deja de contestar con su nombre: \(isGone ? "a los \(Int(start.duration(to: .now).milliseconds.rounded())) ms" : "no, en 3 minutos")")
        try await read("La carpeta borrada, por su id", folderPath(id))
    }

    private static func deletePlaylist(_ id: String) async throws {
        let reply = try await write("Borrar una playlist de prueba", "DELETE", "/v1/me/library/playlists/\(id)")
        await settle(reply) { try await !tree().values.contains { $0.contains(id) } }
        try await read("La playlist borrada, por su id", "/v1/me/library/playlists/\(id)")
    }

    private static func isTombstone(_ item: [String: Any]) -> Bool { attributes(item)["name"] == nil }

    // MARK: Fijados

    private static let pinsPath = "/v1/me/library/pins"
    private static let maximumPins = 6

    private static func pins() async throws {
        let original = state.before.pins
        guard try await pinned() == original else { throw Stop("los fijados han cambiado desde la foto") }
        finding("Fijados al empezar: \(original.count)")
        try await read("Los fijados, con su sitio y lo que hacen al pulsarlos", pinsPath, ["limit": "25", "meta": "libraryPin"])
        let details = try await pinDetails()
        finding("Acciones que trae Apple, sin repetir: \(Set(details.values.compactMap { $0["action"] as? String }).sorted().joined(separator: ", "))")
        let name = ProbePermit.namePrefix + state.permit.token
        let first = try await create("playlists", name: name + " fijada", note: "Crear una playlist para fijarla")

        guard original.count < maximumPins else {
            let reply = try await write("Fijar con \(original.count) ya fijados: debe rechazarlo", "POST", "\(pinsPath)/\(first)", expecting: 200...499)
            finding("Fijar el séptimo: \(reply.status)")
            if (200..<300).contains(reply.status) {
                await settle(reply) { try await pinned().contains(first) }
                finding("Con el séptimo aceptado, los de antes siguen todos: \(Set(try await pinned()).isSuperset(of: original))")
                try await unpin(first)
            }
            return try await deletePlaylist(first)
        }

        try await pin(first)
        try await read("Los fijados, con el de la prueba", pinsPath, ["limit": "25"])
        // Para cambiar de sitio hace falta otro. Si no había ninguno, se fija una segunda playlist de prueba.
        var second: String?
        if original.isEmpty {
            second = try await create("playlists", name: name + " fijada dos", note: "Crear otra playlist para fijarla")
            if let second { try await pin(second) }
        }
        let others = try await pinned().filter { $0 != first }
        guard let place = try await pinned().firstIndex(of: first), let anchor = others.first else { throw Stop("no se ve el fijado") }
        finding("Un fijado nuevo entra en el puesto \(place + 1) de \(others.count + 1)")
        try await movePin(first, after: "top", expecting: [first] + others, note: "Llevar el fijado al principio (after=top)")
        // `after` no admite el identificador del otro fijado (500 «Missing location reference»), sino su `positionUUID`.
        try await movePin(first, after: try await position(anchor), expecting: [anchor, first] + others.dropFirst(), note: "Ponerlo detrás de otro (after={positionUUID})")
        try await movePin(first, after: place == 0 ? "top" : try await position(others[place - 1]), expecting: Array(others[..<place]) + [first] + others[place...], note: "Devolverlo a su sitio (after={positionUUID})")

        for id in [first, second].compactMap({ $0 }) { try await unpin(id) }
        finding("Al desfijar, los fijados son los de antes y en el mismo orden: \(try await pinned() == original)")
        let after = try await pinDetails()
        finding("Los de antes conservan su positionUUID y su acción: \(details.allSatisfy { id, detail in after[id]?["positionUUID"] as? String == detail["positionUUID"] as? String && after[id]?["action"] as? String == detail["action"] as? String })")
        for id in [first, second].compactMap({ $0 }) { try await deletePlaylist(id) }
    }

    /// Fijado → su `positionUUID` y su `action`. Sin `meta=libraryPin`, Apple no los manda.
    private static func pinDetails() async throws -> [String: [String: Any]] {
        var details: [String: [String: Any]] = [:]
        for item in items(try await json(pinsPath, ["limit": "25", "meta": "libraryPin"])) {
            guard let id = item["id"] as? String else { continue }
            details[id] = (item["meta"] as? [String: Any])?["libraryPin"] as? [String: Any] ?? [:]
        }
        return details
    }

    private static func position(_ id: String) async throws -> String {
        guard let position = try await pinDetails()[id]?["positionUUID"] as? String else { throw Stop("no se conoce el sitio de un fijado") }
        return position
    }

    // MARK: Solo lecturas

    private struct Reading: Encodable {
        var name: String
        var status: Int
        var milliseconds: Double
        /// Lo que ha viajado, comprimido, y lo que ocupa abierto.
        var wireBytes: Int64
        var bytes: Int
    }

    private final class Timing: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        var bytes: Int64 = 0
        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            bytes = metrics.transactionMetrics.last?.countOfResponseBodyBytesReceived ?? 0
        }
    }

    /// Pide lo que diga la lista y deja cada respuesta entera junto al informe. Solo sabe hacer GET y sale sin
    /// tocar nada más. Las respuestas llevan datos de la cuenta: no deben salir de su carpeta temporal.
    private static func readings(from list: URL) async -> Never {
        var done: [Reading] = []
        do {
            for wanted in try ProbeReading.list(from: Data(contentsOf: list)) {
                var query = wanted.query
                if let language = context.language, query["l"] == nil { query["l"] = language }
                let path = wanted.path.replacingOccurrences(of: "{storefront}", with: context.storefront)
                guard let url = URL(string: MusicAPIClient.defaultBaseURL.absoluteString + APIRequest<Loose>(path: path, parameters: query).cacheKey) else { throw Stop("ruta no válida: \(wanted.name)") }
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
                request.setValue("Bearer \(developerToken)", forHTTPHeaderField: "Authorization")
                request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
                request.setValue(userToken, forHTTPHeaderField: "Music-User-Token")
                let timing = Timing(), start = ContinuousClock.now
                let (data, response) = try await MusicAPIClient.defaultSession.data(for: request, delegate: timing)
                let elapsed = (ContinuousClock.now - start) / .milliseconds(1)
                done.append(Reading(name: wanted.name, status: (response as? HTTPURLResponse)?.statusCode ?? 0, milliseconds: elapsed, wireBytes: timing.bytes, bytes: data.count))
                try data.write(to: output.deletingLastPathComponent().appending(path: wanted.name + ".json"))
            }
            try JSONEncoder().encode(done).write(to: output)
            exit(0)
        } catch {
            report.notes.append("Lecturas: \(describe(error))")
            finish(code: 1)
        }
    }

    private static func pin(_ id: String) async throws {
        let reply = try await write("Fijar", "POST", "\(pinsPath)/\(id)")
        guard await settle(reply, { try await pinned().contains(id) }) else { throw Stop("lo fijado no aparece") }
    }

    private static func unpin(_ id: String) async throws {
        let reply = try await write("Desfijar", "DELETE", "\(pinsPath)/\(id)")
        guard await settle(reply, { try await !pinned().contains(id) }) else { throw Stop("lo desfijado sigue ahí") }
    }

    private static func movePin(_ id: String, after: String, expecting: [String], note: String) async throws {
        let reply = try await write(note, "POST", "\(pinsPath)/\(id)", ["after": after])
        let isMoved = await settle(reply, within: 20) { try await pinned() == expecting }
        finding("\(note): \(isMoved)")
    }

    // MARK: Limpiar y comparar

    /// Cuándo se mandó borrar cada cosa en la limpieza, para no repetirlo mientras Apple se pone al día.
    private static var cleaned: [String: ContinuousClock.Instant] = [:]

    /// Quita lo que quede de la prueba. No toca nada más: `ProbePermit` no lo dejaría.
    private static func cleanUp() async {
        guard allowsWrites else { return }
        do {
            for id in try await pinned() where state.permit.mine.contains(id) {
                await remove("un fijado de la prueba", "\(pinsPath)/\(id)")
            }
            for item in state.rated {
                // Las de antes eran solo canciones, sin decirlo.
                let parts = item.split(separator: "/").map(String.init), kind = parts.count == 2 ? parts[0] : "songs", id = parts.last ?? item
                if try await rating(kind, id) == -1 { await remove("un «sugerir menos» de la prueba", "/v1/me/ratings/\(kind)/\(id)") }
            }
            if !state.videos.isEmpty {
                for item in try await list("music-videos") {
                    guard let id = item["id"] as? String, state.videos.contains(catalogID(item)), state.permit.claim(id, before: state.before) else { continue }
                    await remove("un vídeo de la prueba", "/v1/me/library/music-videos/\(id)")
                }
            }
            // Las playlists antes que las carpetas: así se borran vacías.
            var folders: [String] = []
            for (_, item) in try await treeItems() {
                guard let id = item["id"] as? String else { continue }
                if !state.permit.mine.contains(id) {
                    guard state.permit.isOwnName(attributes(item)["name"] as? String), state.permit.claim(id, before: state.before) else { continue }
                }
                if item["type"] as? String == "library-playlist-folders" { folders.append(id) } else { await remove("una playlist de la prueba", "/v1/me/library/playlists/\(id)") }
            }
            for id in folders where try await children(id).isEmpty { await remove("una carpeta de la prueba", folderPath(id)) }
        } catch {
            report.notes.append("Limpieza de \(area): \(describe(error))")
        }
        save()
    }

    private static func remove(_ what: String, _ path: String) async {
        if let last = cleaned[path], ContinuousClock.now - last < .seconds(90) { return }
        cleaned[path] = .now
        do {
            try await write("Limpieza: quitar \(what)", "DELETE", path)
            report.cleanup.append("Quitado en la limpieza \(what).")
        } catch {
            report.cleanup.append("No se ha podido quitar \(what): \(describe(error))")
        }
    }

    /// Limpia y compara con la foto de antes hasta que coincida, 10 minutos como mucho: las listas de
    /// Apple tardan en ponerse al día.
    private static func restore() async {
        let start = ContinuousClock.now
        area = "limpieza"
        repeat {
            await cleanUp()
            do {
                let now = try await snapshot()
                state.after = now
                report.after = now.counts
                report.leftovers = state.before.differences(to: now)
                report.restored = report.leftovers.isEmpty
            } catch {
                report.leftovers = ["No se ha podido comprobar la cuenta: \(describe(error))"]
                report.restored = false
            }
            await lookForTraces()
            save()
            if report.restored == true { return }
            try? await Task.sleep(for: .seconds(15))
        } while ContinuousClock.now - start < .seconds(600)
    }

    /// Lo creado por la prueba, preguntado uno a uno. De lo borrado queda una lápida: no sale en ninguna
    /// lista, pero contesta 200 por su identificador, sin nombre y sin permiso para borrarla ni cambiarla.
    private static func lookForTraces() async {
        var alive: [String: Int] = [:]
        for id in state.permit.mine.sorted() {
            for kind in id.hasPrefix("i.") ? ["music-videos"] : ["playlists", "playlist-folders"] {
                do {
                    let reply = try await read("¿Contesta aún algo de la prueba?", "/v1/me/library/\(kind)/\(id)")
                    guard reply.status == 200, let item = reply.data.first else { continue }
                    alive[(isTombstone(item) ? "lápida: " : "") + "\(item["type"] ?? kind)", default: 0] += 1
                } catch {
                    alive["\(kind) sin comprobar", default: 0] += 1
                }
            }
        }
        report.traces = alive
        if alive.keys.contains(where: { !$0.hasPrefix("lápida") }) { report.restored = false }
    }

    // MARK: Peticiones

    private static func catalog(_ path: String) -> String { "/v1/catalog/\(context.storefront)/\(path)" }
    private static func folderPath(_ id: String) -> String { "/v1/me/library/playlist-folders/\(id)" }

    /// Lectura que se apunta en el informe.
    @discardableResult
    private static func read(_ note: String, _ path: String, _ query: [String: String] = [:], user: Bool = true) async throws -> Reply {
        try await recorded(note, "GET", path, query, body: nil, user: user)
    }

    /// Escritura: un solo intento, y solo si `ProbePermit` la deja pasar.
    @discardableResult
    private static func write(
        _ note: String, _ method: String, _ path: String, _ query: [String: String] = [:], body: [String: Any]? = nil, expecting: ClosedRange<Int> = 200...299
    ) async throws -> Reply {
        guard allowsWrites else { throw Stop("las escrituras están apagadas") }
        if let refusal = state.permit.refusal(method, path, query: query, body: body) { throw Stop("«\(note)» no se ha enviado: \(refusal)") }
        save()
        let reply = try await recorded(note, method, path, query, body: body, user: true)
        guard expecting.contains(reply.status) else { throw Stop("«\(note)» ha respondido \(reply.status)") }
        return reply
    }

    private static func recorded(_ note: String, _ method: String, _ path: String, _ query: [String: String], body: [String: Any]?, user: Bool) async throws -> Reply {
        let data = try body.map { try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys, .withoutEscapingSlashes]) }
        let shown = path + (query.isEmpty ? "" : "?" + query.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&"))
        var call = Report.Call(area: area, note: note, method: method, path: JSONShape.anonymous(shown.replacing("/catalog/\(context.storefront)/", with: "/catalog/{sf}/")), usesUserToken: user)
        call.body = data.map { JSONShape.anonymous(String(decoding: $0, as: UTF8.self)).replacing(state.permit.token, with: "…") }
        let start = ContinuousClock.now
        defer { save() }
        do {
            var reply = try await exchange(method, path, query, body: data, user: user)
            call.status = reply.status
            call.milliseconds = start.duration(to: .now).milliseconds.rounded()
            if let error = (reply.json["errors"] as? [[String: Any]])?.first {
                let text = JSONShape.anonymous([error["title"], error["detail"]].compactMap { $0 as? String }.joined(separator: " · "))
                call.error = "\(error["code"] ?? "sin código") · \(text)"
            }
            call.shape = JSONShape.lines(reply.json)
            reply.call = report.calls.count
            report.calls.append(call)
            return reply
        } catch {
            call.error = describe(error)
            report.calls.append(call)
            throw error
        }
    }

    /// Las lecturas se repiten ante un token caducado, un 429 o un 5xx. Las escrituras, nunca.
    private static func exchange(_ method: String, _ path: String, _ query: [String: String], body: Data?, user: Bool) async throws -> Reply {
        var parameters = query
        if let language = context.language, parameters["l"] == nil { parameters["l"] = language }
        guard let url = URL(string: MusicAPIClient.defaultBaseURL.absoluteString + APIRequest<Loose>(path: path, parameters: parameters).cacheKey) else { throw Stop("ruta no válida") }
        var attempt = 0
        while true {
            attempt += 1
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.httpBody = body
            if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
            request.setValue("Bearer \(developerToken)", forHTTPHeaderField: "Authorization")
            request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
            if user { request.setValue(userToken, forHTTPHeaderField: "Music-User-Token") }
            let (data, response) = try await MusicAPIClient.defaultSession.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if method == "GET", attempt < 4 {
                switch http.statusCode {
                case 401:
                    developerToken = try await developerTokens.developerToken(replacing: developerToken)
                    continue
                case 429, 500...599:
                    let wait = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? Double(attempt * 5)
                    try await Task.sleep(for: .seconds(min(wait, 60)))
                    continue
                default: break
                }
            }
            return Reply(status: http.statusCode, json: (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:])
        }
    }

    /// Lectura que no se apunta. `nil` si Apple responde 404.
    private static func json(_ path: String, _ query: [String: String] = [:]) async throws -> [String: Any]? {
        let reply = try await exchange("GET", path, query, body: nil, user: true)
        if reply.status == 404 { return nil }
        guard reply.status == 200 else { throw Stop("leer \(JSONShape.anonymous(path)) ha respondido \(reply.status)") }
        return reply.json
    }

    /// Lee hasta que el cambio se ve y lo apunta en la escritura que lo hizo.
    @discardableResult
    private static func settle(_ reply: Reply, within seconds: Double = 60, _ check: () async throws -> Bool) async -> Bool {
        let start = ContinuousClock.now
        let isSettled = await wait(seconds, check)
        if report.calls.indices.contains(reply.call) {
            if isSettled { report.calls[reply.call].settleMs = start.duration(to: .now).milliseconds.rounded() } else { report.calls[reply.call].neverSettled = true }
        }
        save()
        return isSettled
    }

    @discardableResult
    private static func wait(_ seconds: Double, _ check: () async throws -> Bool) async -> Bool {
        let start = ContinuousClock.now
        while true {
            if (try? await check()) == true { return true }
            if ContinuousClock.now - start > .seconds(seconds) { return false }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    // MARK: Lecturas

    private static func items(_ json: [String: Any]?) -> [[String: Any]] { json?["data"] as? [[String: Any]] ?? [] }
    private static func attributes(_ item: [String: Any]) -> [String: Any] { item["attributes"] as? [String: Any] ?? [:] }
    private static func catalogID(_ item: [String: Any]) -> String { (attributes(item)["playParams"] as? [String: Any])?["catalogId"] as? String ?? "" }

    /// Todas las páginas de una lista. Vacía, Apple responde 404 en algunas.
    private static func all(_ path: String, _ query: [String: String] = [:]) async throws -> [[String: Any]] {
        var all: [[String: Any]] = []
        while true {
            let page = try await json(path, query.merging(["limit": "100", "offset": String(all.count)]) { $1 })
            all += items(page)
            if items(page).isEmpty || page?["next"] == nil { return all }
        }
    }

    private static func list(_ kind: String, _ query: [String: String] = [:]) async throws -> [[String: Any]] { try await all("/v1/me/library/\(kind)", query) }

    private static func children(_ folder: String) async throws -> [[String: Any]] { try await all(folderPath(folder) + "/children") }

    /// Todo lo que hay en el árbol de playlists, con la carpeta en la que está.
    private static func treeItems() async throws -> [(folder: String, item: [String: Any])] {
        var found: [(folder: String, item: [String: Any])] = []
        var pending = [ProbePermit.root]
        while let folder = pending.popLast() {
            for item in try await children(folder) {
                found.append((folder, item))
                if item["type"] as? String == "library-playlist-folders", let id = item["id"] as? String { pending.append(id) }
            }
        }
        return found
    }

    /// Carpeta → lo que tiene dentro, en orden.
    private static func tree() async throws -> [String: [String]] {
        var tree: [String: [String]] = [ProbePermit.root: []]
        for (folder, item) in try await treeItems() {
            guard let id = item["id"] as? String else { continue }
            tree[folder, default: []].append(id)
            if item["type"] as? String == "library-playlist-folders", tree[id] == nil { tree[id] = [] }
        }
        return tree
    }

    private static func pinned() async throws -> [String] {
        items(try await json(pinsPath, ["limit": "25"])).compactMap { $0["id"] as? String }
    }

    private static func snapshot() async throws -> ProbeSnapshot {
        var snapshot = ProbeSnapshot()
        for item in try await list("songs") { if let id = item["id"] as? String { snapshot.songs[id] = catalogID(item) } }
        for item in try await list("albums") { if let id = item["id"] as? String { snapshot.albums.insert(id) } }
        for item in try await list("artists", ["include": "catalog", "fields[artists]": "name", "omit[resource:artists]": "relationships"]) {
            guard let id = item["id"] as? String else { continue }
            let catalog = (item["relationships"] as? [String: Any])?["catalog"] as? [String: Any]
            snapshot.artists[id] = items(catalog).first?["id"] as? String ?? ""
        }
        for item in try await list("music-videos") { if let id = item["id"] as? String { snapshot.videos[id] = catalogID(item) } }
        for item in try await list("playlists") { if let id = item["id"] as? String { snapshot.playlists[id] = attributes(item)["lastModifiedDate"] as? String ?? "" } }
        snapshot.tree = try await tree()
        snapshot.pins = try await pinned()
        return snapshot
    }

    /// Identificador en la biblioteca de algo del catálogo. `nil` si no está.
    private static func counterpart(_ kind: String, _ id: String) async throws -> String? {
        items(try await json(catalog("\(kind)/\(id)/library"))).first?["id"] as? String
    }

    private static func rating(_ kind: String, _ id: String) async throws -> Int? {
        let item = items(try await json("/v1/me/ratings/\(kind)", ["ids": id])).first { $0["id"] as? String == id }
        return item.flatMap { attributes($0)["value"] as? Int }
    }

    // MARK: Con qué probar

    /// Números de catálogo de una lista de éxitos.
    private static func chart(_ kind: String, limit: Int, genre: String? = nil) async throws -> [String] {
        var query = ["types": kind, "limit": String(limit)]
        query["genre"] = genre
        let results = try await json(catalog("charts"), query)?["results"] as? [String: Any]
        return ((results?[kind] as? [[String: Any]]) ?? []).flatMap { items($0) }.compactMap { $0["id"] as? String }
    }

    /// Canción, álbum o playlist de las listas que no está en la biblioteca y no tiene valoración.
    private static func outsider(_ kind: String) async throws -> String? {
        let known = kind == "songs" ? Set(state.before.songs.values) : []
        for id in try await chart(kind, limit: 30) where !known.contains(id) {
            if try await counterpart(kind, id) == nil, try await rating(kind, id) == nil { return id }
        }
        return nil
    }

    /// Vídeo de las listas que no está en la biblioteca. Sin álbum, porque quitar lo último de un álbum
    /// puede dejarlo vacío en la lista (`fase-5-letras.md`), y mejor de artistas que ya estén.
    private static func outsiderVideo() async throws -> (id: String, artistsAreKnown: Bool)? {
        let known = Set(state.before.videos.values), artists = Set(state.before.artists.values)
        var fallback: String?
        for id in try await chart("music-videos", limit: 50) where !known.contains(id) {
            guard try await counterpart("music-videos", id) == nil,
                  let item = items(try await json(catalog("music-videos/\(id)"), ["include": "artists,albums"])).first,
                  attributes(item)["playParams"] != nil, let relationships = item["relationships"] as? [String: Any],
                  items(relationships["albums"] as? [String: Any]).isEmpty else { continue }
            let own = items(relationships["artists"] as? [String: Any]).compactMap { $0["id"] as? String }
            if !own.isEmpty, artists.isSuperset(of: own) { return (id, true) }
            fallback = fallback ?? id
        }
        return fallback.map { ($0, false) }
    }

    // MARK: Ayudas

    private static func finding(_ text: String) { report.findings.append("\(area) · \(text)") }

    private static func describe(_ error: any Error) -> String { String(JSONShape.anonymous(String(describing: error)).prefix(240)) }

    private static func waitForSync(timeout: Duration) async {
        let start = ContinuousClock.now
        while environment.library.lastSync == nil, ContinuousClock.now - start < timeout { try? await Task.sleep(for: .milliseconds(200)) }
    }


    private static func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try? encoder.encode(report).write(to: output, options: .atomic)
        try? encoder.encode(state).write(to: output.deletingPathExtension().appendingPathExtension("state.json"), options: .atomic)
    }

    private static func finish(code: Int32) -> Never {
        save()
        try? environment.store.flushBlocking()
        exit(code)
    }
}
#endif
