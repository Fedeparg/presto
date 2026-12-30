import Foundation
import PrestoUI
import Store

extension LibraryService {
    /// Otra dirección para la carátula de una playlist cuya firma ha caducado. Pone al día la playlist,
    /// que es lo mismo que al abrirla, y devuelve la que quede guardada. `nil` si no es de ninguna.
    func freshArtworkAddress(replacing expired: URL) async throws -> String? {
        guard let owner = try await Self.playlist(showing: expired, in: store) else { return nil }
        try await refreshPlaylist(id: owner)
        return try store.playlist(id: owner)?.artwork?.urlTemplate
    }

    /// De qué playlist es una carátula. Lee todas y analiza sus direcciones, y pueden caducar muchas a
    /// la vez: fuera del hilo principal.
    @concurrent nonisolated static func playlist(showing url: URL, in store: LibraryStore) async throws -> String? {
        let resource = ArtworkPipeline.resourceID(of: url)
        return try store.recentlyAddedPlaylists(limit: .max).first { playlist in
            playlist.artwork.flatMap { URL(string: $0.urlTemplate) }.map(ArtworkPipeline.resourceID) == resource
        }?.id
    }
}
