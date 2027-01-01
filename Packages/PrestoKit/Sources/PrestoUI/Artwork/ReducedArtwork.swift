import Combine
import Foundation
import ImageIO
import Nuke
import Synchronization
import UniformTypeIdentifiers

/// Pide otra dirección para una que ha dejado de funcionar. `nil` si no hay de dónde sacarla; lanza
/// un error si no se ha podido preguntar, y entonces se volverá a intentar.
public typealias ArtworkRenewal = @Sendable (URL) async throws -> String?

/// Baja una imagen: sus bytes y el estado HTTP. Se cambia en las pruebas.
typealias ArtworkDownload = @Sendable (URL) async throws -> (Data, Int)

/// Las imágenes que no admiten pedir un tamaño, como las carátulas que sube el dueño de la cuenta.
///
/// Llegan enteras (una pesaba 16 MB) y con una dirección firmada que cambia en cada petición y caduca.
/// Se bajan una sola vez: en disco queda una copia reducida, guardada por lo que identifica a la imagen
/// y no por la dirección. De ella se decodifica cada tamaño que se pinta.
final class ReducedArtworkStore: Sendable {
    /// Lado corto de la copia que se guarda, en píxeles. Cubre lo más grande que pinta la app con
    /// una de estas carátulas (520 pt a densidad 2); a un hueco mayor le toca el siguiente múltiplo.
    static let storedSide = 1200

    struct Failure: Error {
        let status: Int
    }

    private struct State {
        /// Cambia al olvidarlo todo: lo que se estuviera bajando ya no se guarda.
        var generation = 0
        /// Por qué dirección se cambió cada una que caducó. Puede ser una plantilla con tamaño.
        var renewed: [URL: String] = [:]
        /// Las que no se pudieron renovar: no se vuelve a preguntar por ellas.
        var givenUp: Set<URL> = []
    }

    /// Los estados que quieren decir que esa dirección ya no vale. El resto (500, 503, 429…) son pasajeros.
    private static let expiredStatuses: Set<Int> = [400, 401, 403, 404, 410]

    private let disk: (any DataCaching)?
    private let download: ArtworkDownload
    private let renew: ArtworkRenewal?
    private let state = Mutex(State())
    /// Las preguntas por direcciones caducadas. Nuke ya sabe juntar las repetidas, cancelar la que nadie
    /// espera y hacer seis a la vez; con una cola aparte, las descargas no esperan a que contesten.
    private let renewals: ImagePipeline
    /// De una en una: descomprimir una imagen grande ocupa decenas de megabytes.
    private let reducer = Reducer()

    init(disk: (any DataCaching)?, download: @escaping ArtworkDownload, renew: ArtworkRenewal?) {
        self.disk = disk
        self.download = download
        self.renew = renew
        var configuration = ImagePipeline.Configuration(dataLoader: DataLoader(configuration: .ephemeral))
        configuration.imageCache = nil
        renewals = ImagePipeline(configuration: configuration)
    }

    static func side(covering pixels: Int) -> Int {
        max(1, (pixels + storedSide - 1) / storedSide) * storedSide
    }

    /// Lo que identifica a la imagen aunque cambie la firma: la dirección sin los parámetros `X-Amz-`,
    /// que son los que Apple cambia en cada petición en las carátulas subidas (la ruta se queda).
    /// No se quita nada más: en los mosaicos de `mzstatic` la ruta es la misma para todos y lo que
    /// distingue a cada uno son sus parámetros. Quitar de menos solo cuesta volver a bajarla.
    static func resourceID(of url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        let kept = (parts.percentEncodedQueryItems ?? []).filter { !$0.name.lowercased().hasPrefix("x-amz-") }
        parts.percentEncodedQueryItems = kept.isEmpty ? nil : kept.sorted { ($0.name, $0.value ?? "") < ($1.name, $1.value ?? "") }
        return parts.string ?? url.absoluteString
    }

    /// Lo que Nuke necesita para pedir los bytes, cancelable. Con `ImageRequest(id:data:)` ejecutaría el
    /// cierre en una `Task` suelta: la descarga seguiría aunque ya no la esperara nadie.
    static func publisher(_ work: @escaping @Sendable () async throws -> Data) -> AnyPublisher<Data, any Error> {
        DataWork(work: work).eraseToAnyPublisher()
    }

    /// Cambia con `forget()`. Quien pide una imagen lo apunta: si entretanto se cierra la sesión, lo
    /// suyo ni se comparte con lo que se pida después, ni se baja, ni se guarda.
    var generation: Int { state.withLock { $0.generation } }

    /// Si ya está la copia reducida en disco. Solo mira si existe el archivo.
    func hasCopy(of resource: String, side: Int) -> Bool {
        disk?.containsData(for: Self.key(resource, side: side)) == true
    }

    static func key(_ resource: String, side: Int) -> String { "reducida|\(side)|\(resource)" }

    /// La copia reducida: del disco o, si no está, bajada de `url`.
    /// - Parameter download: otra forma de bajarla, para lo que no corre prisa.
    func data(for resource: String, side: Int, from url: URL, generation: Int, download: ArtworkDownload? = nil) async throws -> Data {
        // Se pidió antes de cerrar la sesión y le ha tocado el turno después.
        guard generation == self.generation else { throw CancellationError() }
        let key = Self.key(resource, side: side)
        if let stored = disk?.cachedData(for: key) {
            if let data = Self.unsealed(stored) { return data }
            // Se quedó a medio escribir: fuera, y como si no estuviera.
            disk?.removeData(for: key)
        }
        let original = try await fetch(url, with: download ?? self.download)
        guard let small = await reducer.reduce(original, side: side) else { throw URLError(.cannotDecodeContentData) }
        try state.withLock { state in
            // La sesión se ha cerrado mientras se bajaba: es de la cuenta anterior.
            guard state.generation == generation else { throw CancellationError() }
            disk?.storeData(Self.sealed(small), for: key)
        }
        return small
    }

    /// Lo que se guarda en disco: la imagen y, detrás, cuántos bytes tiene. `DataCache` no escribe de forma
    /// atómica y se calla los errores: con el disco lleno deja el archivo vacío o cortado, e ImageIO da por
    /// buena una imagen cortada.
    static func sealed(_ image: Data) -> Data { image + seal(image.count) }

    private static func seal(_ count: Int) -> Data { withUnsafeBytes(of: UInt64(count).littleEndian) { Data($0) } }

    /// La imagen de un archivo guardado con `sealed`. `nil` si no está entera.
    static func unsealed(_ stored: Data) -> Data? {
        let image = stored.dropLast(MemoryLayout<UInt64>.size)
        return !image.isEmpty && stored.suffix(MemoryLayout<UInt64>.size) == seal(image.count) ? image : nil
    }

    /// Antes de borrar el disco: nada de lo que esté en marcha debe volver a escribir en él.
    func forget() {
        state.withLock { $0 = State(generation: $0.generation + 1) }
    }

    /// Por qué dirección se cambió `url` cuando caducó. `nil` si sigue valiendo la suya.
    func renewedAddress(of url: URL) -> String? { state.withLock { $0.renewed[url] } }

    /// Si una carga ha fallado porque la dirección ya no vale.
    static func isExpired(_ error: any Error) -> Bool {
        guard let failure = (error as? ImagePipeline.Error)?.dataLoadingError as? Failure else { return false }
        return expiredStatuses.contains(failure.status)
    }

    /// Cambia la dirección de `url`, que ha fallado con `rejected` (la suya o la de una renovación
    /// anterior). Lanza un error si no hay otra que probar.
    func renew(_ url: URL, rejected: String?, generation: Int) async throws {
        let answer = ReducedArtworkStore.publisher { [self] in
            Data(try await ask(for: url, rejected: rejected, generation: generation).utf8)
        }
        _ = try await renewals.data(for: ImageRequest(id: "\(generation)|\(url.absoluteString)", dataPublisher: answer))
    }

    private func ask(for url: URL, rejected: String?, generation: Int) async throws -> String {
        // Con la sesión cerrada no se pregunta por las playlists de la cuenta anterior.
        guard let renew, generation == self.generation else { throw CancellationError() }
        let (known, isGivenUp) = state.withLock { ($0.renewed[url], $0.givenUp.contains(url)) }
        guard !isGivenUp else { throw URLError(.resourceUnavailable) }
        // Otra carga de la misma imagen ya la ha renovado.
        if let known, known != rejected { return known }
        let current = known.flatMap(URL.init(string:)) ?? url
        guard let fresh = try await renew(current), let address = ArtworkURL.url(template: fresh, size: .init(width: 1, height: 1)), address != current
        else {
            giveUp(url, generation: generation)
            throw URLError(.resourceUnavailable)
        }
        // Se apunta antes de probarla: si falla por algo pasajero, la próxima vez se va directo a ella.
        state.withLock { if $0.generation == generation { $0.renewed[url] = fresh } }
        return fresh
    }

    /// La dirección renovada tampoco vale: no se vuelve a preguntar.
    func giveUp(_ url: URL, generation: Int) {
        state.withLock { if $0.generation == generation { _ = $0.givenUp.insert(url) } }
    }

    private func fetch(_ url: URL, with download: ArtworkDownload) async throws -> Data {
        let (data, status) = try await download(url)
        guard (200..<300).contains(status) else { throw Failure(status: status) }
        return data
    }

    /// Baja a un archivo y lo proyecta en memoria: los megabytes del original no llegan a ocuparla.
    static func download(with configuration: URLSessionConfiguration) -> ArtworkDownload {
        let session = URLSession(configuration: configuration)
        return { url in
            let (file, response) = try await session.download(from: url)
            defer { try? FileManager.default.removeItem(at: file) }
            return (try Data(contentsOf: file, options: .alwaysMapped), (response as? HTTPURLResponse)?.statusCode ?? 200)
        }
    }

    private actor Reducer {
        func reduce(_ data: Data, side: Int) -> Data? {
            autoreleasepool { ReducedArtworkStore.reduced(data, side: side) }
        }
    }

    /// La imagen con el lado corto a `side` píxeles como mucho. `nil` si los bytes no son una imagen.
    static func reduced(_ data: Data, side: Int) -> Data? {
        let lazy = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, lazy),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, lazy) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { return nil }
        let short = min(width, height)
        // Ya es pequeña: recodificarla solo le quitaría calidad.
        if short <= side, data.count <= 1_048_576 { return data }
        let scale = min(1, Double(side) / Double(short))
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int((Double(max(width, height)) * scale).rounded()),
        ] as [CFString: Any] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        let output = NSMutableData()
        let type = (properties[kCGImagePropertyHasAlpha] as? Bool == true ? UTType.png : .jpeg).identifier as CFString
        guard let destination = CGImageDestinationCreateWithData(output, type, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}

/// Un trabajo que da unos bytes, como publicador: empieza al suscribirse y se cancela con la suscripción.
///
/// No se hace con `Future`, tampoco a través de `ImageRequest(id:data:)`: si el resultado llega desde otro hilo mientras
/// se está suscribiendo, `Future` (macOS 27.3) suelta los bytes una vez de más. La carátula no se descodificaba, se daba
/// por rota y se borraba del disco, o la app se cerraba.
private struct DataWork: Publisher {
    typealias Output = Data
    typealias Failure = any Error

    let work: @Sendable () async throws -> Data

    func receive<S: Subscriber>(subscriber: S) where S.Input == Data, S.Failure == any Error {
        subscriber.receive(subscription: Running(subscriber: AnySubscriber(subscriber), work: work))
    }

    /// `@unchecked` por `AnySubscriber`: se saca con el candado puesto, así que solo lo usa quien se lo lleva.
    private final class Running: Subscription, @unchecked Sendable {
        private let lock = NSLock()
        private var subscriber: AnySubscriber<Data, any Error>?
        private var task: Task<Void, Never>?
        private let work: @Sendable () async throws -> Data

        init(subscriber: AnySubscriber<Data, any Error>, work: @escaping @Sendable () async throws -> Data) {
            (self.subscriber, self.work) = (subscriber, work)
        }

        func request(_ demand: Subscribers.Demand) {
            guard demand > .none else { return }
            lock.withLock {
                guard subscriber != nil, task == nil else { return }
                task = Task { [self, work] in
                    do { finish(.success(try await work())) } catch { finish(.failure(error)) }
                }
            }
        }

        func cancel() {
            let (_, task) = take()
            task?.cancel()
        }

        private func finish(_ result: Result<Data, any Error>) {
            guard let subscriber = take().subscriber else { return }
            switch result {
            case .success(let data):
                _ = subscriber.receive(data)
                subscriber.receive(completion: .finished)
            case .failure(let error): subscriber.receive(completion: .failure(error))
            }
        }

        private func take() -> (subscriber: AnySubscriber<Data, any Error>?, task: Task<Void, Never>?) {
            lock.withLock {
                defer { (subscriber, task) = (nil, nil) }
                return (subscriber, task)
            }
        }
    }
}
