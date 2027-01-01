import AppKit
import Metrics
import Nuke

/// Descarga, decodificación y caché de carátulas.
///
/// En disco se guardan los ficheros tal como llegan de la red; en memoria, las últimas
/// imágenes, con un tope en megabytes. Las que no admiten pedir un tamaño son la excepción:
/// se guardan reducidas (ver `ReducedArtworkStore`). Cada una ocupa 4 bytes por píxel, que son los que cuenta el
/// tope, y no el doble, porque CoreAnimation enseña esa misma copia (ver `ArtworkSurfaceDecoder`).
@MainActor
public enum ArtworkPipeline {
    public struct Configuration: Sendable {
        public var memoryLimitMB: Int
        public var diskLimitMB: Int
        /// Carpeta de la caché en disco. Si es `nil`, no se guarda nada en disco: la carpeta de la app la da
        /// `AppEnvironment`, y así ni las pruebas ni `UIPreview` escriben en ella sin querer.
        public var directory: URL?
        /// Carpeta de las carátulas de la biblioteca, sin tope. Si es `nil`, no se guardan aparte ni de antemano.
        public var libraryDirectory: URL?
        /// A quién preguntar cuando una dirección que no admite tamaño ha caducado.
        public var renew: ArtworkRenewal?
        /// Cómo bajar esas mismas imágenes; solo para las pruebas.
        var download: ArtworkDownload?

        public init(memoryLimitMB: Int = 20, diskLimitMB: Int = 300, directory: URL? = nil, libraryDirectory: URL? = nil, renew: ArtworkRenewal? = nil) {
            self.memoryLimitMB = memoryLimitMB
            self.diskLimitMB = diskLimitMB
            self.directory = directory
            self.libraryDirectory = libraryDirectory
            self.renew = renew
        }
    }

    static var pipeline: ImagePipeline { current.pipeline }
    static var reduced: ReducedArtworkStore { current.reduced }
    static var keeper: LibraryArtworkKeeper? { current.keeper }
    private static var current = make(Configuration())

#if !PRESTO_PUBLICA
    /// Para pruebas y medidas: avisa de cada imagen que pide una carátula al pintarse.
    public static var onLoad: ((URL) -> Void)?
    /// Avisa de las que no estaban en el disco y hay que bajar.
    public static var onDownload: ((URL) -> Void)?
#endif

    /// Se llama una vez al arrancar, antes de crear la primera ventana. Si no se llama,
    /// se usa la configuración por defecto.
    public static func configure(_ configuration: Configuration = Configuration()) {
        current.keeper?.stop()
        current = make(configuration)
    }

    /// Deja en el disco las carátulas de la biblioteca, sin competir con las que se están esperando. Se llama cada vez que
    /// la biblioteca queda al día: solo se bajan las que falten.
    /// - Parameters:
    ///   - artworks: todas. Se llama fuera del hilo principal.
    ///   - isBusy: si hay algo más urgente que no sean carátulas, como una canción cargando.
    public static func keepLibrary(_ artworks: @escaping @Sendable () throws -> [ArtworkSpec], unless isBusy: @escaping @MainActor () -> Bool = { false }) {
        keeper?.keep(artworks) { PaintMonitor.shared.isLoadingArtworks || isBusy() }
    }

    /// Lo que identifica a una imagen de dirección firmada aunque cambie la firma.
    public nonisolated static func resourceID(of url: URL) -> String { ReducedArtworkStore.resourceID(of: url) }

    /// Suelta las imágenes decodificadas y los textos de tarjeta ya pintados. Lo que está en pantalla sigue ahí; las
    /// demás se vuelven a leer del disco, o a pintar, cuando hagan falta. Para avisos de presión de memoria.
    public static func purgeMemoryCache() {
        pipeline.configuration.imageCache?.removeAll()
        CaptionPainter.shared.purge()
    }

    /// Olvida todas las imágenes, también las del disco: entre ellas están la foto de la cuenta y las
    /// carátulas que ha subido su dueño. Vuelve cuando ya no están en el disco.
    public static func removeAll() async {
        keeper?.stop()
        reduced.forget()
        purgeMemoryCache()
        guard let disk = pipeline.configuration.dataCache else { return }
        // Nuke lo deja apuntado y lo borra un segundo después: si la app se cerrara antes, seguirían ahí.
        await Task.detached {
            disk.removeAll()
            ((disk as? ArtworkDisk)?.recent ?? disk as? DataCache)?.flush()
        }.value
    }

    /// Para lo que se baja de antemano: cede el paso a todo lo demás, y ni con «Modo de datos reducidos» ni compartiendo
    /// la conexión del móvil gasta nada.
    private static func background() -> URLSessionConfiguration {
        let session = URLSessionConfiguration.default
        session.urlCache = nil
        session.timeoutIntervalForRequest = 20
        session.networkServiceType = .background
        session.allowsConstrainedNetworkAccess = false
        session.allowsExpensiveNetworkAccess = false
        return session
    }

    /// Tope de la caché en memoria en uso.
    static var memoryLimitBytes: Int? { (pipeline.configuration.imageCache as? ImageCache)?.costLimit }

    private static func make(_ options: Configuration) -> (pipeline: ImagePipeline, reduced: ReducedArtworkStore, keeper: LibraryArtworkKeeper?) {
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

        let recent = MainThreadWait.allow("al abrir la app: crea la carpeta de las carátulas") {
            MainThreadWait.watch(.file, "carpeta de las carátulas") { options.directory.flatMap { try? DataCache(path: $0) } }
        }
        recent?.sizeLimit = options.diskLimitMB * 1_048_576
        var disk: (any DataCaching)? = recent, whole: ArtworkDisk?
        if let recent, let library = options.libraryDirectory {
            whole = ArtworkDisk(recent: recent, library: LibraryArtworkFolder(directory: library))
            disk = whole
        }
        configuration.dataCache = disk
        configuration.dataCachePolicy = .storeOriginalData
        // Reducir una tarjeta son unos 4 ms: de tres en tres, una pantalla entera tardaría más de 40.
        configuration.imageDecodingQueue.maxConcurrentOperationCount = max(3, ProcessInfo.processInfo.activeProcessorCount / 2)
        configuration.makeImageDecoder = { ArtworkSurfaceDecoder.decoder(for: $0) }
        let reduced = ReducedArtworkStore(disk: disk, download: options.download ?? ReducedArtworkStore.download(with: session), renew: options.renew)
        let keeper = whole.map { LibraryArtworkKeeper(disk: $0, reduced: reduced, download: options.download ?? ReducedArtworkStore.download(with: background())) }
        return (ImagePipeline(configuration: configuration), reduced, keeper)
    }
}

/// Una carátula a un tamaño concreto, lista para pedírsela a Nuke.
struct ArtworkRequest: Hashable {
    /// La que se baja: la del escalón que cubre el hueco, no la del hueco. Ver `ArtworkURL.steps`.
    let url: URL
    /// Tamaño al que reducir al decodificar; solo para las URL que no admiten tamaño.
    let decodeSize: ArtworkURL.PixelSize?
    /// Lo que mide el hueco, en píxeles.
    private let target: ArtworkURL.PixelSize
    private let template: String
    private let original: ArtworkURL.PixelSize?

    /// `size` en puntos y `scale` de la pantalla.
    init?(_ artwork: ArtworkSpec?, size: CGSize, scale: CGFloat) {
        guard let artwork, !artwork.urlTemplate.isEmpty else { return nil }
        var original: ArtworkURL.PixelSize?
        if let width = artwork.width, let height = artwork.height { original = .init(width: width, height: height) }
        self.init(
            template: artwork.urlTemplate, original: original,
            target: .init(width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()))
        )
    }

    private init?(template: String, original: ArtworkURL.PixelSize?, target: ArtworkURL.PixelSize) {
        (self.template, self.original, self.target) = (template, original, target)
        let step = ArtworkURL.step(covering: max(target.width, target.height))
        guard let url = Self.address(template: template, target: target, original: original, step: step) else { return nil }
        self.url = url
        decodeSize = ArtworkURL.isResizable(template) ? nil : target
    }

    private static func address(template: String, target: ArtworkURL.PixelSize, original: ArtworkURL.PixelSize?, step: Int) -> URL? {
        ArtworkURL.url(template: template, size: ArtworkURL.pixelSize(for: ArtworkURL.scaled(target, to: step), original: original, template: template))
    }

    private var thumbnail: ImageRequest.ThumbnailOptions {
        .init(size: CGSize(width: target.width, height: target.height), unit: .pixels, contentMode: .aspectFill)
    }

    /// Una copia que ya está en el disco, del tamaño que sea.
    struct Stored: Sendable {
        let url: URL
        let data: Data
        /// Cubre el hueco: no hace falta bajar nada.
        let isEnough: Bool
    }

    /// Busca primero la suya, luego las mayores y por último las menores. Fuera del hilo principal, y sin esperar
    /// turno detrás de las descargas.
    @concurrent
    func stored(in disk: any DataCaching) async -> Stored? {
        guard decodeSize == nil else { return nil }
        for url in enough { if let data = disk.cachedData(for: url.absoluteString) { return Stored(url: url, data: data, isEnough: true) } }
        for url in addresses(ArtworkURL.steps.filter { $0 < step }.reversed()) {
            if let data = disk.cachedData(for: url.absoluteString) { return Stored(url: url, data: data, isEnough: false) }
        }
        return nil
    }

    @concurrent
    private static func remove(_ url: URL, from disk: any DataCaching) async { disk.removeData(for: url.absoluteString) }

    /// Si en el disco hay una copia que cubre el hueco. Solo mira si existe el archivo.
    func isStored(in disk: any DataCaching) -> Bool {
        decodeSize == nil && enough.contains { disk.containsData(for: $0.absoluteString) }
    }

    private var step: Int { ArtworkURL.step(covering: max(target.width, target.height)) }
    /// La suya y las mayores.
    private var enough: [URL] { [url] + addresses(ArtworkURL.steps.filter { $0 > step }) }
    private func addresses(_ steps: [Int]) -> [URL] {
        steps.compactMap { Self.address(template: template, target: target, original: original, step: $0) }
    }

    /// La imagen de una copia del disco, reducida a este hueco. En memoria queda con el nombre de la suya si la cubre.
    @MainActor
    private func image(from stored: Stored) async throws -> NSImage {
        let data = ReducedArtworkStore.publisher { stored.data }
        var userInfo: [ImageRequest.UserInfoKey: Any] = [.thumbnailKey: thumbnail]
        if stored.isEnough { userInfo[.imageIdKey] = url.absoluteString }
        let request = ImageRequest(
            id: "disco|\(stored.url.absoluteString)", dataPublisher: data, priority: .high,
            options: [.disableDiskCacheReads, .disableDiskCacheWrites, .skipDataLoadingQueue], userInfo: userInfo
        )
        return try await ArtworkPipeline.pipeline.image(for: request)
    }

    /// La que la sustituye, si caducó y la nueva admite tamaño: con ella, todo va como con cualquier otra.
    private func renewed(in store: ReducedArtworkStore) -> ArtworkRequest? {
        guard decodeSize != nil, let template = store.renewedAddress(of: url), ArtworkURL.isResizable(template) else { return nil }
        return ArtworkRequest(template: template, original: nil, target: target)
    }

    /// Con qué nombre se guarda la copia reducida, y de dónde se baja. Si caducó y ya se sabe la nueva, todo va con
    /// ella, también el nombre: puede ser otra imagen.
    private func reducedCopy(in store: ReducedArtworkStore) -> (resource: String, side: Int, url: URL) {
        let url = store.renewedAddress(of: url).flatMap(URL.init(string:)) ?? url
        return (ReducedArtworkStore.resourceID(of: url), ReducedArtworkStore.side(covering: max(target.width, target.height)), url)
    }

    /// Si la copia reducida ya está en el disco. Fuera del hilo principal, que no espera nunca al disco.
    @concurrent
    private func hasReducedCopy(in store: ReducedArtworkStore) async -> Bool {
        let copy = reducedCopy(in: store)
        return store.hasCopy(of: copy.resource, side: copy.side)
    }

    /// No toca el disco. Quien sepa que la copia ya está ahí lo dice con `isOnDisk`.
    @MainActor
    func imageRequest(priority: ImageRequest.Priority, isOnDisk: Bool = false) -> ImageRequest {
        let userInfo: [ImageRequest.UserInfoKey: Any] = [.thumbnailKey: thumbnail]
        guard decodeSize != nil else { return ImageRequest(url: url, priority: priority, userInfo: userInfo) }
        let store = ArtworkPipeline.reduced
        if let renewed = renewed(in: store) { return renewed.imageRequest(priority: priority) }
        // La identidad no lleva la firma: la misma imagen con otra dirección sale de la caché. El disco
        // lo lleva `ReducedArtworkStore`, porque Nuke buscaría por tamaño lo que guardó sin él.
        let (resource, side, url) = reducedCopy(in: store)
        let generation = store.generation
        let data = ReducedArtworkStore.publisher {
            try await store.data(for: resource, side: side, from: url, generation: generation)
        }
        var options: ImageRequest.Options = [.disableDiskCacheReads, .disableDiskCacheWrites]
        // La cola de carga es la de las descargas: leer lo que ya está en disco no espera turno en ella.
        if isOnDisk { options.insert(.skipDataLoadingQueue) }
        // Con la generación en el nombre, tras cerrar la sesión no se une a una descarga de antes.
        return ImageRequest(id: "\(generation)|\(side)|\(resource)", dataPublisher: data, priority: priority, options: options, userInfo: userInfo)
    }

    /// Para dejarla en el disco. Sin reducir: Nuke la buscaría en el disco por el tamaño reducido y la volvería a bajar.
    @MainActor
    var prefetchRequest: ImageRequest {
        decodeSize == nil ? ImageRequest(url: url, priority: .veryLow) : imageRequest(priority: .veryLow)
    }

    /// Imagen ya decodificada en memoria, si la hay. No toca el disco.
    @MainActor
    var cachedImage: NSImage? {
        ArtworkPipeline.pipeline.cache.cachedImage(for: imageRequest(priority: .normal), caches: .memory)?.image
    }

    /// Si la dirección ha caducado, pregunta por otra y lo intenta una vez más. Se hace aquí, con la
    /// descarga ya terminada, para no ocupar un hueco de su cola mientras contesta Apple.
    ///
    /// - Parameter preview: recibe la copia más pequeña que haya en el disco, para enseñarla mientras baja la buena.
    @MainActor
    func load(preview: (@MainActor (NSImage) -> Void)? = nil) async throws -> NSImage {
#if !PRESTO_PUBLICA
        ArtworkPipeline.onLoad?(url)
#endif
        PaintMonitor.shared.artworkStarted()
        defer { PaintMonitor.shared.artworkFinished() }
        let pipeline = ArtworkPipeline.pipeline, store = ArtworkPipeline.reduced
        let generation = store.generation
        if let renewed = renewed(in: store) { return try await renewed.load(preview: preview) }
        if let disk = pipeline.configuration.dataCache, let stored = await stored(in: disk) {
            try Task.checkCancellation()
            if stored.isEnough || preview != nil {
                do {
                    let image = try await image(from: stored)
                    if stored.isEnough { return image }
                    preview?(image)
                } catch {
                    try Task.checkCancellation()
                    // El archivo no es una imagen: fuera, y como si no estuviera.
                    await Self.remove(stored.url, from: disk)
                }
            }
        }
#if !PRESTO_PUBLICA
        if decodeSize == nil { ArtworkPipeline.onDownload?(url) }
#endif
        let isOnDisk = decodeSize == nil ? false : await hasReducedCopy(in: store)
        let address = store.renewedAddress(of: url)
        do {
            return try await pipeline.image(for: imageRequest(priority: .high, isOnDisk: isOnDisk))
        } catch where decodeSize != nil && ReducedArtworkStore.isExpired(error) {
            // El error que cuenta es el de la imagen.
            do { try await store.renew(url, rejected: address, generation: generation) } catch _ { throw error }
        }
        guard generation == store.generation else { throw CancellationError() }
        if let renewed = renewed(in: store) { return try await renewed.load(preview: preview) }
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

    private var task: Task<Void, Never>?

    func start(_ requests: [ArtworkRequest]) {
        let disk = ArtworkPipeline.pipeline.configuration.dataCache
        task = Task {
            let missing = await Self.missing(requests, in: disk)
            guard !Task.isCancelled else { return }
            prefetcher.startPrefetching(with: missing.map(\.prefetchRequest))
        }
    }

    func stop() {
        task?.cancel()
        prefetcher.stopPrefetching()
    }

    /// Las que no tienen en el disco una copia que valga.
    @concurrent
    private static func missing(_ requests: [ArtworkRequest], in disk: (any DataCaching)?) async -> [ArtworkRequest] {
        guard let disk else { return requests }
        return requests.filter { !$0.isStored(in: disk) }
    }
}
