import SwiftUI

/// Carátula de tamaño fijo. Pinta el color de fondo desde el primer fotograma y la
/// imagen en cuanto llega; si ya está en memoria, sale a la primera.
struct ArtworkView: View {
    static let cornerRadius: CGFloat = 8

    let artwork: ArtworkSpec?
    let size: CGSize
    var cornerRadius = Self.cornerRadius
    var isCircle = false
    var hasBorder = true
    /// Símbolo cuando no hay carátula.
    var placeholder = "music.note"
    /// La imagen que se pide, si no es justo la del tamaño al que se pinta. En las tarjetas, un escalón: ver `ArtworkStep`.
    var loadSize: CGSize?
    /// La vista pasa de una carátula a otra, como en una lista que cambia con cada letra: la anterior no se queda mientras
    /// llega la nueva, que sería la de otra cosa. Rehacer la vista con `id` también lo evita, pero cuesta varias veces más.
    var isReused = false
    /// Algo que hay que hacer con la imagen recién llegada antes de enseñarla.
    var prepare: (@MainActor (NSImage) async -> Void)?

    @Environment(\.displayScale) private var displayScale
    @State private var holder = Holder()
    /// Cambia al llegar una imagen, para repintar.
    @State private var revision = 0

    /// Retiene la imagen que se está pintando. No es estado observable a propósito: una
    /// imagen que ya estaba en memoria se guarda aquí sin repintar la vista otra vez.
    private final class Holder {
        var request: ArtworkRequest?
        var image: NSImage?
        /// De qué carátula es y de qué tamaño se pidió, en píxeles.
        var artwork: ArtworkSpec?
        var width: CGFloat = 0
    }

    init(_ artwork: ArtworkSpec?, side: CGFloat, cornerRadius: CGFloat = Self.cornerRadius, isCircle: Bool = false, hasBorder: Bool = true, placeholder: String = "music.note", loadSize: CGSize? = nil, isReused: Bool = false, prepare: (@MainActor (NSImage) async -> Void)? = nil) {
        self.init(artwork, size: CGSize(width: side, height: side), cornerRadius: cornerRadius, isCircle: isCircle, hasBorder: hasBorder, placeholder: placeholder, loadSize: loadSize, isReused: isReused, prepare: prepare)
    }

    init(_ artwork: ArtworkSpec?, size: CGSize, cornerRadius: CGFloat = Self.cornerRadius, isCircle: Bool = false, hasBorder: Bool = true, placeholder: String = "music.note", loadSize: CGSize? = nil, isReused: Bool = false, prepare: (@MainActor (NSImage) async -> Void)? = nil) {
        self.artwork = artwork
        self.size = size
        self.cornerRadius = cornerRadius
        self.isCircle = isCircle
        self.hasBorder = hasBorder
        self.placeholder = placeholder
        self.loadSize = loadSize
        self.isReused = isReused
        self.prepare = prepare
    }

    var body: some View {
        let _ = revision
        let request = ArtworkRequest(artwork, size: loadSize ?? size, scale: displayScale)
        let shape = RoundedRectangle(cornerRadius: isCircle ? min(size.width, size.height) / 2 : cornerRadius, style: isCircle ? .circular : .continuous)
        ZStack {
            if let image = image(for: request) {
                // Llega a su tamaño en píxeles, o poco mayor: no hace falta remuestrear con calidad alta.
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Self.background(of: artwork)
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
        // Con la suya ya en memoria no hay nada que esperar, y una tarea por carátula se nota.
        .background { if holder.request != request || holder.image == nil { ArtworkLoad(request: request) { await load(request) } } }
    }

    /// Lo que se ve mientras llega la imagen.
    @ViewBuilder static func background(of artwork: ArtworkSpec?) -> some View {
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
        if isReused, holder.image != nil, holder.artwork != artwork { holder.image = nil }
        if holder.request != request, let cached = request.cachedImage { keep(cached, from: request) }
        // Una vista nueva tampoco parpadea si la misma carátula ya se ha visto a otro tamaño: al estrechar la ventana
        // cambian las columnas de una rejilla y con ellas las tarjetas. La suya se pide igual. Si hay que hacer algo con ella
        // antes de enseñarla, no vale: aquí no ha pasado por ahí, y si la suya no llegara se quedaría así.
        return holder.image ?? (prepare == nil ? LastArtwork.shared.image(of: artwork) : nil)
    }

    private func keep(_ image: NSImage, from request: ArtworkRequest) {
        (holder.request, holder.image, holder.artwork, holder.width) = (request, image, artwork, wantedWidth)
        LastArtwork.shared.keep(image, of: artwork)
    }

    private var wantedWidth: CGFloat { (loadSize ?? size).width * displayScale }

    /// La que ya hay es de esta carátula y basta: la ventana se ha estrechado. Más del doble de grande, reducirla al
    /// pintar la estropea.
    private var isEnough: Bool { holder.image != nil && holder.artwork == artwork && (wantedWidth...wantedWidth * 2).contains(holder.width) }

    private func load(_ request: ArtworkRequest?) async {
        guard let request else {
            holder.request = nil
            holder.image = nil
            return
        }
        guard holder.request != request else { return }
        if holder.image != nil {
            guard !isEnough else {
                holder.request = request
                return
            }
            // Ya se ve algo: probablemente se está cambiando el tamaño de la ventana.
            // Se espera a que pare para no pedir una imagen por cada paso.
            try? await Task.sleep(for: .milliseconds(200))
            await PageResizing.shared.settled()
            guard !Task.isCancelled else { return }
        }
        // Si solo hay en el disco una copia más pequeña, se ve esa mientras baja la buena. A las que se preparan antes de
        // enseñarlas no: se prepararían dos veces.
        var preview: (@MainActor (NSImage) -> Void)?
        if prepare == nil, self.image(for: request) == nil {
            preview = { small in
                guard !Task.isCancelled else { return }
                (holder.image, holder.artwork, holder.width) = (small, artwork, 0)
                revision += 1
            }
        }
        guard let image = try? await request.load(preview: preview), !Task.isCancelled else { return }
        if let prepare {
            await prepare(image)
            guard !Task.isCancelled else { return }
        }
        keep(image, from: request)
        revision += 1
    }
}

/// Asks for a cover while it is missing, and only on the page being seen: one that failed, without network, is asked for
/// again on coming back to it. It is a view of its own so that the covers that are already there do not depend on that.
private struct ArtworkLoad: View {
    let request: ArtworkRequest?
    let load: () async -> Void

    @Environment(\.isPageShown) private var isPageShown

    private struct Key: Hashable { let request: ArtworkRequest?, isPageShown: Bool }

    var body: some View {
        Color.clear.task(id: Key(request: request, isPageShown: isPageShown)) { if isPageShown { await load() } }
    }
}

/// Cuándo se ha dejado de cambiar el ancho de la página: arrastrando el borde de la ventana o al abrir un panel.
@MainActor
final class PageResizing {
    static let shared = PageResizing()
    /// Lo que tiene que llevar quieta.
    static let settling = Duration.milliseconds(300)

    private var last: ContinuousClock.Instant?

    func changed() { last = .now }

    func settled() async {
        while let last, !Task.isCancelled {
            let end = last + Self.settling
            guard end > .now else { return }
            try? await Task.sleep(until: end)
        }
    }
}

/// A qué tamaño se decodifican las carátulas de las tarjetas, que cambian de lado con cada punto de la ventana: el
/// siguiente múltiplo de 20. Así, al redimensionar, casi siempre vale la que ya hay, y nunca se amplía. Lo que se baja
/// y se guarda va por escalones mucho mayores: ver `ArtworkURL.steps`.
enum ArtworkStep {
    static let points: CGFloat = 20

    static func size(_ side: CGFloat) -> CGFloat { (side / points).rounded(.up) * points }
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
