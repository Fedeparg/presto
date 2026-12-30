import Foundation
import Metrics
import MusicAPI
import PrestoUI
import Store

extension MotionSource {
    /// `nil` para lo que no está en el catálogo o nunca tiene vídeo: las playlists que crea la gente.
    init?(_ kind: Kind, catalogID: String?) {
        guard let catalogID, !catalogID.isEmpty, !catalogID.hasPrefix("pl.u-") else { return nil }
        self.init(kind: kind, id: catalogID)
    }

    fileprivate var type: ResourceType {
        switch kind {
        case .album: .albums
        case .playlist: .playlists
        case .artist: .artists
        }
    }
}

/// Averigua si una carátula tiene versión en movimiento y dónde está. Son 1–2 KB por recurso, que
/// se guardan en la caché de respuestas; que no la tenga se recuerda igual.
@MainActor
final class MotionVideoRepository {
    /// Las direcciones de los vídeos no caducan, pero Apple los cambia de vez en cuando.
    static let lifetime: TimeInterval = 7 * 24 * 3600
    /// Un disco nuevo puede recibir la suya días después de salir.
    static let absentLifetime: TimeInterval = 24 * 3600

    private static let empty = Data(#"{"data":[]}"#.utf8)

    private let access: APIAccess
    private let cache: ResponseCache

    init(access: APIAccess, cache: ResponseCache) {
        self.access = access
        self.cache = cache
    }

    /// Nunca falla: sin red o sin vídeo se queda la carátula fija.
    func video(for source: MotionSource) async -> URL? {
        guard let ready = try? await access.ready() else { return nil }
        let typed = APIRequest.editorialVideos(source.type, id: source.id)
        let request = RawRequest(typed, context: ready.context)
        let stored = try? await cache.loadResponse(forKey: request.cacheKey)
        if let stored, let page = try? typed.decode(stored.body) {
            let video = page.data.first?.header
            if stored.age < (video == nil ? Self.absentLifetime : Self.lifetime) { return video }
        }
        do {
            let body = try await Self.body(request, client: ready.client)
            let video = try typed.decode(body).data.first?.header
            try? await cache.store(body, forKey: request.cacheKey)
            return video
        } catch {
            // Con una copia caducada basta: lo peor que puede pasar es que el vídeo ya no esté.
            return stored.flatMap { try? typed.decode($0.body).data.first?.header }
        }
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
