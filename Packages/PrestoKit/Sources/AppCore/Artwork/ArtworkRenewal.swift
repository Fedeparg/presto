import Foundation
import PrestoUI

extension LibraryService {
    /// Otra dirección para la carátula de una playlist cuya firma ha caducado. Pone al día la playlist,
    /// que es lo mismo que al abrirla, y devuelve la que quede guardada. `nil` si no es de ninguna.
    func freshArtworkAddress(replacing expired: URL) async throws -> String? {
        let resource = ArtworkPipeline.resourceID(of: expired)
        let owner = try store.recentlyAddedPlaylists(limit: .max).first { playlist in
            playlist.artwork.flatMap { URL(string: $0.urlTemplate) }.map(ArtworkPipeline.resourceID) == resource
        }
        guard let owner else { return nil }
        try await refreshPlaylist(id: owner.id)
        return try store.playlist(id: owner.id)?.artwork?.urlTemplate
    }
}
