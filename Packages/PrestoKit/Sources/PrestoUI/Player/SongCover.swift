import SwiftUI

/// La carátula de lo que suena. Al cambiar de canción se queda la anterior hasta que la nueva está lista, y entonces se
/// cambia en un pintado: nunca se ve el hueco, ni se funden.
struct SongCover: View {
    let artwork: ArtworkSpec?
    let side: CGFloat
    let cornerRadius: CGFloat
    /// La de la canción siguiente: se deja cargada, para que entonces cambie a la vez que el título.
    var next: @MainActor () -> ArtworkSpec?

    @Environment(\.displayScale) private var displayScale
    @State private var shown = Shown()
    /// Cambia cuando la nueva está lista, para repintar.
    @State private var revision = 0

    /// Fuera del estado observable: si la imagen ya estaba en memoria, guardarla no repinta.
    private final class Shown { var artwork: ArtworkSpec? }

    var body: some View {
        let _ = revision
        ArtworkView(visible, side: side, cornerRadius: cornerRadius)
            // Otra vista: si la nueva no llega a cargar, sale su color y no la imagen de la anterior.
            .id(visible)
            .task(id: artwork) { await load() }
    }

    private var visible: ArtworkSpec? {
        // Sin carátula, o si no se veía ninguna, no hay nada que esperar.
        if artwork == nil || shown.artwork == nil || request(artwork)?.cachedImage != nil { shown.artwork = artwork }
        return shown.artwork
    }

    private func request(_ artwork: ArtworkSpec?) -> ArtworkRequest? { ArtworkRequest(artwork, size: CGSize(width: side, height: side), scale: displayScale) }

    private func load() async {
        if shown.artwork != artwork {
            _ = try? await request(artwork)?.load()
            guard !Task.isCancelled else { return }
            shown.artwork = artwork
            revision += 1
        }
        if let next = request(next()), next.cachedImage == nil { _ = try? await next.load() }
    }
}
