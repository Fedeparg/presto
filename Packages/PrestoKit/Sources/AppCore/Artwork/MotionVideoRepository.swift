import Foundation
import Metrics
import MusicAPI
import PrestoUI
import Store

extension MotionSource {
    fileprivate var type: ResourceType {
        switch kind {
        case .album: .albums
        case .playlist: .playlists
        case .artist: .artists
        case .station: .stations
        }
    }
}

extension EditorialVideos {
    fileprivate func video(for source: MotionSource) -> URL? {
        if source.needsTallVideo { return playlists[.tall] }
        return source.isTall ? tallCard : header
    }
}

/// Averigua qué carátulas tienen versión en movimiento y dónde está.
///
/// Las que se preguntan casi a la vez, como las tarjetas de una página, van juntas: una petición por
/// cada cien álbumes y otra por cada cien playlists. La respuesta se guarda por separado para cada una,
/// también si no tiene vídeo, así que da igual que se vuelva a ver en una tarjeta o en su página.
@MainActor
final class MotionVideoRepository {
    /// Las direcciones de los vídeos no caducan, pero Apple los cambia de vez en cuando.
    nonisolated static let lifetime: TimeInterval = 7 * 24 * 3600
    /// Un disco nuevo puede recibir la suya días después de salir.
    nonisolated static let absentLifetime: TimeInterval = 24 * 3600

    private struct Key: Hashable { var type: ResourceType; var id: String }

    private struct Known {
        /// `nil`: no tiene.
        var videos: EditorialVideos?
        var fetchedAt: Date

        var isFresh: Bool {
            -fetchedAt.timeIntervalSinceNow < (videos?.playlists.isEmpty == false ? MotionVideoRepository.lifetime : MotionVideoRepository.absentLifetime)
        }
    }

    private static let empty = Data(#"{"data":[]}"#.utf8)
    /// Unos cientos de bytes cada una.
    private static let maximumKnown = 2000

    private let access: APIAccess
    private let cache: ResponseCache
    /// Lo que se espera a que lleguen más preguntas para hacerlas juntas.
    private let gathering: Duration
    /// Tras un fallo (sin red, sin sesión) no se pregunta nada en este tiempo.
    private let retryDelay: Duration

    private var context: APIContext?
    /// Para no leer el disco cada vez que una tarjeta entra en pantalla.
    private var known: [Key: Known] = [:]
    /// La consulta en la que va cada una, desde que se pide hasta que se sabe.
    private var asking: [Key: Task<Void, Never>] = [:]
    /// Las que irán en la próxima, y la tarea que la hará.
    private var gathered: [Key] = []
    private var next: Task<Void, Never>?
    /// Of each type: what Apple does not accept of one does not silence the others.
    private var quietUntil: [ResourceType: ContinuousClock.Instant] = [:]
    /// Lo último que se está guardando en disco.
    private(set) var saving: Task<Void, Never>?

    init(access: APIAccess, cache: ResponseCache, gathering: Duration = .milliseconds(50), retryDelay: Duration = .seconds(30)) {
        self.access = access
        self.cache = cache
        self.gathering = gathering
        self.retryDelay = retryDelay
    }

    /// Nunca falla: sin red, sin sesión o sin vídeo se queda la carátula fija. Que quien pregunta deje
    /// de esperar no interrumpe la consulta: lo que llegue queda guardado.
    func video(for source: MotionSource) async -> URL? {
        guard let ready = try? await access.ready() else { return nil }
        if ready.context != context {
            context = ready.context
            known = [:]
        }
        let key = Key(type: source.type, id: source.id)
        if known[key]?.isFresh != true { await ask(key, ready: ready) }
        return known[key]?.videos?.video(for: source)
    }

    private func ask(_ key: Key, ready: APIAccess.Ready) async {
        if let task = asking[key] { return await task.value }
        gathered.append(key)
        let task = next ?? Task {
            try? await Task.sleep(for: gathering)
            let keys = gathered
            gathered = []
            next = nil
            await find(keys, ready: ready)
            for key in keys { asking[key] = nil }
        }
        next = task
        asking[key] = task
        await task.value
    }

    /// Primero el disco; lo que falte o haya caducado, a Apple.
    private func find(_ keys: [Key], ready: APIAccess.Ready) async {
        if known.count + keys.count > Self.maximumKnown { known = [:] }
        var missing: [Key] = []
        for key in keys {
            if let stored = try? await cache.loadResponse(forKey: request(key, ready).cacheKey),
               let page = try? APIRequest.editorialVideos(key.type, id: key.id).decode(stored.body) {
                // Aunque haya caducado: sin red vale. Lo peor que puede pasar es que el vídeo ya no esté.
                remember(page.data.first, for: key, at: stored.fetchedAt, in: ready)
                if known[key]?.isFresh == true { continue }
            }
            missing.append(key)
        }
        // Cada tipo va en su petición, y todas a la vez: las playlists no esperan a los álbumes.
        await withTaskGroup { group in
            for (type, keys) in Dictionary(grouping: missing, by: \.type) {
                group.addTask { await self.fetch(all: keys, type: type, ready: ready) }
            }
        }
    }

    private func fetch(all keys: [Key], type: ResourceType, ready: APIAccess.Ready) async {
        // Los artistas solo salen en su página, de uno en uno.
        let size = type == .artists ? 1 : APIRequest.editorialVideosLimit
        for start in stride(from: 0, to: keys.count, by: size) {
            if let quiet = quietUntil[type], quiet > .now { return }
            await fetch(Array(keys[start..<min(start + size, keys.count)]), type: type, ready: ready)
        }
    }

    private func fetch(_ keys: [Key], type: ResourceType, ready: APIAccess.Ready) async {
        let typed: APIRequest = keys.count == 1 ? .editorialVideos(type, id: keys[0].id) : .editorialVideos(type, ids: keys.map(\.id))
        do {
            let body = try await Self.body(RawRequest(typed, context: ready.context), client: ready.client)
            let videos = Dictionary(try typed.decode(body).data.map { ($0.id, $0) }) { first, _ in first }
            let bodies = try await Self.split(body)
            let entries = keys.map { (request($0, ready).cacheKey, bodies[$0.id] ?? Self.empty) }
            for key in keys { remember(videos[key.id], for: key, at: .now, in: ready) }
            // Quien pregunta no espera al disco.
            saving = Task { [cache, saving] in
                await saving?.value
                for (key, body) in entries { try? await cache.store(body, forKey: key) }
            }
        } catch {
            quietUntil[type] = .now + retryDelay
        }
    }

    /// Lo que se pidió para una tienda no vale si la cuenta ha cambiado a otra mientras llegaba.
    private func remember(_ videos: EditorialVideos?, for key: Key, at date: Date, in ready: APIAccess.Ready) {
        guard ready.context == context else { return }
        known[key] = Known(videos: videos, fetchedAt: date)
    }

    /// La de una sola, aunque se haya preguntado por muchas: su clave es la que se usa para guardarla.
    private func request(_ key: Key, _ ready: APIAccess.Ready) -> RawRequest {
        RawRequest(APIRequest.editorialVideos(key.type, id: key.id), context: ready.context)
    }

    /// La respuesta que habría dado Apple al preguntar por cada uno.
    @concurrent
    private static func split(_ body: Data) async throws -> [String: Data] {
        let resources = (try JSONSerialization.jsonObject(with: body) as? [String: Any])?["data"] as? [[String: Any]] ?? []
        var bodies: [String: Data] = [:]
        for resource in resources {
            guard let id = resource["id"] as? String else { continue }
            bodies[id] = try JSONSerialization.data(withJSONObject: ["data": [resource]])
        }
        return bodies
    }

    /// Un recurso que ya no está en la tienda (404) es uno sin vídeo.
    private static func body(_ request: RawRequest, client: MusicAPIClient) async throws -> Data {
        do {
            return try await request.fetch(client)
        } catch MusicAPIError.http(status: 404, detail: _) {
            return empty
        }
    }
}
