import MusicAPI
import PrestoUI
import VideoEngine

/// Averigua el número de catálogo de un vídeo, que es el único que sabe reproducir MusicKit JS.
@MainActor
struct VideoResolver {
    let access: APIAccess

    /// Lo que se sabe sin preguntar a Apple.
    static func knownCatalogID(of item: VideoItem) -> String? {
        if let id = item.catalogID { return id }
        if let id = PlayableMapper.catalogID(fromPlaylistID: item.id) { return id }
        return !item.id.isEmpty && item.id.allSatisfy { $0.isASCII && $0.isNumber } ? item.id : nil
    }

    func catalogID(of item: VideoItem) async throws -> String {
        if let id = Self.knownCatalogID(of: item) { return id }
        do {
            guard let id = try await access.ready().client.fetch(.libraryMusicVideoCatalog(id: item.id)).data.first?.id else { throw VideoError.notFound }
            return id
        } catch MusicAPIError.http(status: 404, _) {
            throw VideoError.notFound
        }
    }

    /// Con qué otro número está el mismo vídeo en la tienda de la cuenta. `nil` si no lo está.
    func equivalent(of id: String) async -> String? {
        try? await access.ready().client.fetch(.musicVideos(equivalentTo: id)).data.first { $0.id != id }?.id
    }
}
