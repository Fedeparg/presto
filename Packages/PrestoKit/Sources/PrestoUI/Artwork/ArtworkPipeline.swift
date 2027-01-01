import AppKit
import Metrics
import Nuke

/// Descarga, decodificación y caché de carátulas.
///
/// En disco se guardan los ficheros tal como llegan de la red; en memoria, las últimas
/// imágenes, con un tope en megabytes. Las que no admiten pedir un tamaño son la excepción:
/// se guardan reducidas (ver `ReducedArtworkStore`). En macOS Nuke no las descomprime: lo hace CoreAnimation
/// al pintarlas, en superficies YCbCr de 1,5 bytes por píxel. El tope cuenta 4 bytes por píxel,
/// así que 20 MB son como mucho unos 7,5 MB reales.
@MainActor
public enum ArtworkPipeline {
    public struct Configuration: Sendable {
        public var memoryLimitMB: Int
        public var diskLimitMB: Int
        /// Carpeta de la caché en disco. Si es `nil`, no se guarda nada en disco: la carpeta de la app la da
        /// `AppEnvironment`, y así ni las pruebas ni `UIPreview` escriben en ella sin querer.
        public var directory: URL?
        /// A quién preguntar cuando una dirección que no admite tamaño ha caducado.
        public var renew: ArtworkRenewal?
        /// Cómo bajar esas mismas imágenes; solo para las pruebas.
        var download: ArtworkDownload?

        public init(memoryLimitMB: Int = 20, diskLimitMB: Int = 300, directory: URL? = nil, renew: ArtworkRenewal? = nil) {
            self.memoryLimitMB = memoryLimitMB
            self.diskLimitMB = diskLimitMB
            self.directory = directory
            self.renew = renew
        }
    }

    static var pipeline: ImagePipeline { current.pipeline }
    static var reduced: ReducedArtworkStore { current.reduced }
    private static var current = make(Configuration())

#if !PRESTO_PUBLICA
    /// Para pruebas y medidas: avisa de cada imagen que pide una carátula al pintarse.
    public static var onLoad: ((URL) -> Void)?
#endif

    /// Se llama una vez al arrancar, antes de crear la primera ventana. Si no se llama,
    /// se usa la configuración por defecto.
    public static func configure(_ configuration: Configuration = Configuration()) {
        current = make(configuration)
    }

    /// Lo que identifica a una imagen de dirección firmada aunque cambie la firma.
    public nonisolated static func resourceID(of url: URL) -> String { ReducedArtworkStore.resourceID(of: url) }

    /// Suelta las imágenes decodificadas. Las que están en pantalla siguen ahí; las demás
    /// se vuelven a leer del disco cuando hagan falta. Para avisos de presión de memoria.
    public static func purgeMemoryCache() {
        pipeline.configuration.imageCache?.removeAll()
    }

    /// Olvida todas las imágenes, también las del disco: entre ellas están la foto de la cuenta y las
    /// carátulas que ha subido su dueño. Vuelve cuando ya no están en el disco.
    public static func removeAll() async {
        reduced.forget()
        purgeMemoryCache()
        guard let disk = pipeline.configuration.dataCache as? DataCache else { return }
        disk.removeAll()
        // Nuke lo deja apuntado y lo borra un segundo después: si la app se cerrara antes, seguirían ahí.
        await Task.detached { disk.flush() }.value
    }

    /// Tope de la caché en memoria en uso.
    static var memoryLimitBytes: Int? { (pipeline.configuration.imageCache as? ImageCache)?.costLimit }

    private static func make(_ options: Configuration) -> (pipeline: ImagePipeline, reduced: ReducedArtworkStore) {
        let session = URLSessionConfiguration.default
        // La caché en disco la lleva Nuke: la de URLSession guardaría todo dos veces.
        session.urlCache = nil
        session.timeoutIntervalForRequest = 20

        let loader = DataLoader(configuration: session)
#if !PRESTO_PUBLICA
        if NetworkLog.isOn { loader.delegate = NetworkLog.Observer() }
#endif
        var configuration = ImagePipeline.Configuration(dataLoader: loader)
        let memory = ImageCache(costLimit: options.memoryLimitMB * 1_048_576)
        // Por defecto una imagen no puede ocupar más del 10 %; las tarjetas grandes se acercan.
        memory.entryCostLimit = 0.25
        configuration.imageCache = memory

        let disk = options.directory.flatMap { try? DataCache(path: $0) }
        if let disk {
            disk.sizeLimit = options.diskLimitMB * 1_048_576
            configuration.dataCache = disk
        }
        configuration.dataCachePolicy = .storeOriginalData
        configuration.imageDecodingQueue.maxConcurrentOperationCount = 3
        let reduced = ReducedArtworkStore(disk: disk, download: options.download ?? ReducedArtworkStore.download(with: session), renew: options.renew)
        return (ImagePipeline(configuration: configuration), reduced)
    }
}

/// Una carátula a un tamaño concreto, lista para pedírsela a Nuke.
struct ArtworkRequest: Hashable {
    let url: URL
    /// Tamaño al que reducir al decodificar; solo para las URL que no admiten tamaño.
    let decodeSize: ArtworkURL.PixelSize?

    /// `size` en puntos y `scale` de la pantalla.
    init?(_ artwork: ArtworkSpec?, size: CGSize, scale: CGFloat) {
        guard let artwork, !artwork.urlTemplate.isEmpty else { return nil }
        let target = ArtworkURL.PixelSize(width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()))
        var original: ArtworkURL.PixelSize?
        if let width = artwork.width, let height = artwork.height { original = .init(width: width, height: height) }
        let pixels = ArtworkURL.pixelSize(for: target, original: original, template: artwork.urlTemplate)
        guard let url = ArtworkURL.url(template: artwork.urlTemplate, size: pixels) else { return nil }
        self.url = url
        decodeSize = ArtworkURL.isResizable(artwork.urlTemplate) ? nil : target
    }

    /// - Parameter lookingOnDisk: `false` cuando solo se va a mirar la memoria, para no tocar el disco.
    @MainActor
    func imageRequest(priority: ImageRequest.Priority, lookingOnDisk: Bool = true) -> ImageRequest {
        var userInfo: [ImageRequest.UserInfoKey: Any] = [:]
        guard let decodeSize else { return ImageRequest(url: url, priority: priority) }
        let store = ArtworkPipeline.reduced
        var url = url
        // Si caducó y ya se sabe la nueva, todo va con ella, también el nombre con el que se guarda:
        // puede ser otra imagen, e incluso una que admita tamaño.
        if let template = store.renewedAddress(of: url) {
            let size = ArtworkURL.pixelSize(for: decodeSize, original: nil, template: template)
            url = ArtworkURL.url(template: template, size: size) ?? url
            if ArtworkURL.isResizable(template) { return ImageRequest(url: url, priority: priority) }
        }
        userInfo[.thumbnailKey] = ImageRequest.ThumbnailOptions(
            size: CGSize(width: decodeSize.width, height: decodeSize.height), unit: .pixels, contentMode: .aspectFill
        )
        // La identidad no lleva la firma: la misma imagen con otra dirección sale de la caché. El disco
        // lo lleva `ReducedArtworkStore`, porque Nuke buscaría por tamaño lo que guardó sin él.
        let resource = ReducedArtworkStore.resourceID(of: url)
        let side = ReducedArtworkStore.side(covering: max(decodeSize.width, decodeSize.height))
        let generation = store.generation
        let data = ReducedArtworkStore.publisher { [url] in
            try await store.data(for: resource, side: side, from: url, generation: generation)
        }
        var options: ImageRequest.Options = [.disableDiskCacheReads, .disableDiskCacheWrites]
        // La cola de carga es la de las descargas: leer lo que ya está en disco no espera turno en ella.
        if lookingOnDisk, store.hasCopy(of: resource, side: side) { options.insert(.skipDataLoadingQueue) }
        // Con la generación en el nombre, tras cerrar la sesión no se une a una descarga de antes.
        return ImageRequest(id: "\(generation)|\(side)|\(resource)", dataPublisher: data, priority: priority, options: options, userInfo: userInfo)
    }

    /// Imagen ya decodificada en memoria, si la hay. No toca el disco.
    @MainActor
    var cachedImage: NSImage? {
        ArtworkPipeline.pipeline.cache.cachedImage(for: imageRequest(priority: .normal, lookingOnDisk: false), caches: .memory)?.image
    }

    /// Si la dirección ha caducado, pregunta por otra y lo intenta una vez más. Se hace aquí, con la
    /// descarga ya terminada, para no ocupar un hueco de su cola mientras contesta Apple.
    @MainActor
    func load() async throws -> NSImage {
#if !PRESTO_PUBLICA
        ArtworkPipeline.onLoad?(url)
#endif
        PaintMonitor.shared.artworkStarted()
        defer { PaintMonitor.shared.artworkFinished() }
        let pipeline = ArtworkPipeline.pipeline, store = ArtworkPipeline.reduced
        let generation = store.generation, address = store.renewedAddress(of: url)
        do {
            return try await pipeline.image(for: imageRequest(priority: .high))
        } catch where decodeSize != nil && ReducedArtworkStore.isExpired(error) {
            // El error que cuenta es el de la imagen.
            do { try await store.renew(url, rejected: address, generation: generation) } catch _ { throw error }
        }
        guard generation == store.generation else { throw CancellationError() }
        do {
            return try await pipeline.image(for: imageRequest(priority: .high))
        } catch {
            if ReducedArtworkStore.isExpired(error) { store.giveUp(url, generation: generation) }
            throw error
        }
    }
}

/// Baja al disco, con prioridad mínima, carátulas que aún no están en pantalla.
@MainActor
final class ArtworkPrefetcher {
    private let prefetcher: ImagePrefetcher

    init() {
        prefetcher = ImagePrefetcher(pipeline: ArtworkPipeline.pipeline, destination: .diskCache, maxConcurrentRequestCount: 3)
        prefetcher.priority = .veryLow
    }

    func start(_ requests: [ArtworkRequest]) {
        prefetcher.startPrefetching(with: requests.map { $0.imageRequest(priority: .veryLow) })
    }

    func stop() { prefetcher.stopPrefetching() }
}
