import SwiftUI

/// Carátula de tamaño fijo. Pinta el color de fondo desde el primer fotograma y la
/// imagen en cuanto llega; si ya está en memoria, sale a la primera.
struct ArtworkView: View {
    let artwork: ArtworkSpec?
    let size: CGSize
    var cornerRadius: CGFloat = 8
    var isCircle = false
    var hasBorder = true
    /// Símbolo cuando no hay carátula.
    var placeholder = "music.note"

    @Environment(\.displayScale) private var displayScale
    @State private var holder = Holder()
    /// Cambia al llegar una imagen, para repintar.
    @State private var revision = 0

    /// Retiene la imagen que se está pintando. No es estado observable a propósito: una
    /// imagen que ya estaba en memoria se guarda aquí sin repintar la vista otra vez.
    private final class Holder {
        var request: ArtworkRequest?
        var image: NSImage?
    }

    init(_ artwork: ArtworkSpec?, side: CGFloat, cornerRadius: CGFloat = 8, isCircle: Bool = false, hasBorder: Bool = true, placeholder: String = "music.note") {
        self.init(artwork, size: CGSize(width: side, height: side), cornerRadius: cornerRadius, isCircle: isCircle, hasBorder: hasBorder, placeholder: placeholder)
    }

    init(_ artwork: ArtworkSpec?, size: CGSize, cornerRadius: CGFloat = 8, isCircle: Bool = false, hasBorder: Bool = true, placeholder: String = "music.note") {
        self.artwork = artwork
        self.size = size
        self.cornerRadius = cornerRadius
        self.isCircle = isCircle
        self.hasBorder = hasBorder
        self.placeholder = placeholder
    }

    var body: some View {
        let _ = revision
        let request = ArtworkRequest(artwork, size: size, scale: displayScale)
        let shape = RoundedRectangle(cornerRadius: isCircle ? min(size.width, size.height) / 2 : cornerRadius, style: isCircle ? .circular : .continuous)
        ZStack {
            if let image = image(for: request) {
                // Llega ya a su tamaño en píxeles: no hace falta remuestrear con calidad alta.
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                background
                if request == nil {
                    Image(systemName: placeholder)
                        .font(.system(size: min(size.width, size.height) * 0.36, weight: .light))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay { if hasBorder { ArtworkBorder(shape: shape) } }
        .accessibilityHidden(true)
        .task(id: request) { await load(request) }
    }

    @ViewBuilder private var background: some View {
        if let color = HexColor(artwork?.backgroundHex) {
            color.color
        } else {
            // Opaco, para que la sombra de la carátula no se vea a través.
            Rectangle().fill(.windowBackground).overlay(.quaternary)
        }
    }

    /// La imagen pedida o, mientras llega, la que ya hubiera: así ni cambiar de tamaño
    /// ni recibir otra URL para el mismo elemento produce un parpadeo.
    private func image(for request: ArtworkRequest?) -> NSImage? {
        guard let request else { return nil }
        if holder.request != request, let cached = request.cachedImage {
            holder.request = request
            holder.image = cached
            LastArtwork.shared.keep(cached, of: artwork)
        }
        // Una vista nueva tampoco parpadea si la misma carátula ya se ha visto a otro tamaño: al estrechar la ventana
        // cambian las columnas de una rejilla y con ellas las tarjetas. La suya se pide igual.
        return holder.image ?? LastArtwork.shared.image(of: artwork)
    }

    private func load(_ request: ArtworkRequest?) async {
        guard let request else {
            holder.request = nil
            holder.image = nil
            return
        }
        guard holder.request != request else { return }
        if holder.image != nil {
            // Ya se ve algo: probablemente se está cambiando el tamaño de la ventana.
            // Se espera a que pare para no pedir una imagen por cada paso.
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
        }
        guard let image = try? await request.load(), !Task.isCancelled else { return }
        holder.request = request
        holder.image = image
        LastArtwork.shared.keep(image, of: artwork)
        revision += 1
    }
}

/// La última imagen que se ha enseñado de cada carátula, sea del tamaño que sea. No la retiene: dura lo que la tenga
/// una vista o la caché de memoria.
@MainActor
final class LastArtwork {
    static let shared = LastArtwork()
    private let images = NSMapTable<NSString, NSImage>.strongToWeakObjects()

    func keep(_ image: NSImage, of artwork: ArtworkSpec?) {
        if let artwork { images.setObject(image, forKey: artwork.urlTemplate as NSString) }
    }

    func image(of artwork: ArtworkSpec?) -> NSImage? { artwork.flatMap { images.object(forKey: $0.urlTemplate as NSString) } }
}

/// El filo que separa una carátula de un fondo de su mismo color.
struct ArtworkBorder<Shape: InsettableShape>: View {
    let shape: Shape

    var body: some View { shape.strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
}
