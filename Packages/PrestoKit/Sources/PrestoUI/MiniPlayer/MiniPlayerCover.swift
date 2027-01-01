import Observation
import SwiftUI

/// La carátula que se ve en la ventana y el fondo de los controles, que sale de ella. Cambian a la vez: con cada cosa por
/// su lado, el fondo de la canción nueva se veía debajo de la carátula de la anterior.
@MainActor
@Observable
final class MiniPlayerCover {
    struct Shown {
        /// La que se pidió. `artwork` es otra cosa si no ha llegado.
        var requested: ArtworkSpec?
        var artwork: ArtworkSpec?
        var veil: ArtworkVeil?
    }

    /// `nil` hasta la primera: mientras, la carátula se pinta en cuanto llega, sin esperar a su fondo.
    private(set) var shown: Shown?
    @ObservationIgnored private let load: @MainActor (ArtworkRequest) async throws -> NSImage

    init(load: @escaping @MainActor (ArtworkRequest) async throws -> NSImage = { try await $0.load() }) { self.load = load }

    /// Enseña esa carátula cuando estén las dos cosas. Si no llega, no se queda la anterior, que es de otra canción: se ve
    /// el color que manda Apple para ella, igual que si no tuviera imagen.
    func show(_ artwork: ArtworkSpec?, request: ArtworkRequest?, brightest: Double) async {
        let veil = await veil(request, brightest: brightest)
        guard !Task.isCancelled else { return }
        shown = Shown(requested: artwork, artwork: veil == nil ? artwork.map { ArtworkSpec(urlTemplate: "", backgroundHex: $0.backgroundHex) } : artwork, veil: veil)
    }

    /// Con la fila pequeña no se prepara ninguna: si la canción cambia, al volver a la grande se vería la de la anterior.
    func forget(unless artwork: ArtworkSpec?) {
        if let shown, shown.requested != artwork { self.shown = nil }
    }

    private func veil(_ request: ArtworkRequest?, brightest: Double) async -> ArtworkVeil? {
        guard let request, let image = try? await load(request), !Task.isCancelled,
              let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return await ArtworkVeil.render(source, brightest: brightest)
    }
}

/// Prepara cada carátula con su fondo. Solo lleva consigo lo que se enseña, por lo mismo que `HoverReader`.
struct MiniPlayerCoverLoader: ViewModifier {
    let artwork: ArtworkSpec?
    let side: CGFloat
    let cover: MiniPlayerCover

    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorSchemeContrast) private var contrast

    private struct Key: Hashable {
        var artwork: ArtworkSpec?
        var request: ArtworkRequest?
        var brightest: Double
    }

    func body(content: Content) -> some View {
        // La misma petición que hace `ArtworkView`: cuando se le dice que la enseñe, ya está en la memoria y sale en el acto.
        let request = ArtworkRequest(artwork, size: CGSize(width: side, height: side), scale: displayScale)
        content.task(id: Key(artwork: artwork, request: request, brightest: ArtworkVeil.brightest(contrast))) { [cover, artwork] in
            await cover.show(artwork, request: request, brightest: ArtworkVeil.brightest(contrast))
        }
    }
}
