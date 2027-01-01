import Foundation
import Metrics
import Nuke
import Synchronization

/// El disco de las carátulas: las de la biblioteca, que no se desalojan nunca, y las demás, de las que se van las
/// menos usadas. Quien lee no sabe en cuál está; lo que se baja al mirar va a las demás, y de ahí lo pasa `LibraryArtworkKeeper`.
final class ArtworkDisk: DataCaching, Sendable {
    let recent: DataCache
    let library: LibraryArtworkFolder

    init(recent: DataCache, library: LibraryArtworkFolder) { (self.recent, self.library) = (recent, library) }

    func cachedData(for key: String) -> Data? { MainThreadWait.watch(.file, "carátula") { library.data(for: key) ?? recent.cachedData(for: key) } }
    func containsData(for key: String) -> Bool { MainThreadWait.watch(.file, "carátula, si está") { library.contains(key) || recent.containsData(for: key) } }
    func storeData(_ data: Data, for key: String) { recent.storeData(data, for: key) }

    func removeData(for key: String) {
        MainThreadWait.watch(.file, "carátula, al borrarla") { library.remove(key) }
        recent.removeData(for: key)
    }

    func removeAll() {
        library.removeAll()
        recent.removeAll()
    }
}

/// Una carpeta sin tope: un archivo por carátula, con el mismo nombre que le daría Nuke.
final class LibraryArtworkFolder: Sendable {
    private let directory: URL
    /// Cambia al vaciarla: lo que se estuviera bajando era de la cuenta anterior, y ya no se guarda.
    private let current = Mutex(0)

    init(directory: URL) { self.directory = directory }

    var generation: Int { current.withLock { $0 } }

    static func name(of key: String) -> String { DataCache.filename(for: key) ?? "" }
    private func file(_ key: String) -> URL { directory.appending(path: Self.name(of: key), directoryHint: .notDirectory) }

    func data(for key: String) -> Data? { try? Data(contentsOf: file(key)) }
    func contains(_ key: String) -> Bool { FileManager.default.fileExists(atPath: file(key).path) }
    func remove(_ key: String) { try? FileManager.default.removeItem(at: file(key)) }

    var names: Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []) }

    /// Entera o nada: una cortada se quedaría para siempre, porque ImageIO la da por buena.
    func store(_ data: Data, for key: String, generation: Int) throws {
        try current.withLock {
            guard $0 == generation else { throw CancellationError() }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file(key), options: .atomic)
        }
    }

    /// Quita las que ya no son de la biblioteca: se han borrado, o la carátula es otra.
    func keepOnly(_ names: Set<String>, generation: Int) {
        current.withLock {
            guard $0 == generation else { return }
            for name in self.names.subtracting(names) { try? FileManager.default.removeItem(at: directory.appending(path: name)) }
        }
    }

    func removeAll() {
        current.withLock {
            $0 += 1
            try? FileManager.default.removeItem(at: directory)
        }
    }
}

/// Deja en el disco, de antemano, las carátulas de la biblioteca, para que abrir Álbumes no pida ninguna. Va detrás de
/// todo: unas pocas a la vez, con la prioridad de red más baja, y parada mientras haya carátulas a la vista por llegar o
/// una canción cargando.
@MainActor
final class LibraryArtworkKeeper {
    /// El escalón de las tarjetas. A una fila le sirve la misma, reducida.
    nonisolated static let side = 640
    private nonisolated static let atOnce = 4

    private let disk: ArtworkDisk
    private let reduced: ReducedArtworkStore
    private let download: ArtworkDownload
    private var running: Task<Void, Never>?
    /// Las que el servidor no da. No se insiste hasta la próxima vez que se abra la app.
    private var failed: Set<URL> = []

    init(disk: ArtworkDisk, reduced: ReducedArtworkStore, download: @escaping ArtworkDownload) {
        (self.disk, self.reduced, self.download) = (disk, reduced, download)
    }

    /// Una carátula por guardar, con el nombre que tendrá en el disco.
    private struct Item: Sendable {
        let key: String
        let url: URL
        /// Solo las que no admiten tamaño: lo que la identifica aunque cambie la dirección.
        let resource: String?
    }

    /// - Parameters:
    ///   - artworks: todas las de la biblioteca. Se lee fuera del hilo principal.
    ///   - isBusy: si hay algo más urgente en marcha.
    ///   - delay: las órdenes seguidas se juntan.
    func keep(_ artworks: @escaping @Sendable () throws -> [ArtworkSpec], isBusy: @escaping @MainActor () -> Bool, delay: Duration = .seconds(3)) {
        running?.cancel()
        running = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.run(artworks, isBusy: isBusy)
        }
    }

    func stop() {
        running?.cancel()
        running = nil
        failed = []
    }

    /// Para las pruebas.
    func finished() async { await running?.value }

    private func run(_ artworks: @Sendable () throws -> [ArtworkSpec], isBusy: @MainActor () -> Bool) async {
        let generation = disk.library.generation, session = reduced.generation
        let missing = await Self.prepare(artworks, in: disk, generation: generation)
        var left = missing.filter { !failed.contains($0.url) }[...]
        await withTaskGroup(of: (URL, Outcome).self) { [disk, reduced, download] group in
            var active = 0
            while !Task.isCancelled {
                while active < Self.atOnce, !left.isEmpty {
                    while isBusy(), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
                    guard !Task.isCancelled, let item = left.popFirst() else { break }
                    active += 1
                    group.addTask { (item.url, await Self.fetch(item, disk: disk, reduced: reduced, download: download, generation: generation, session: session)) }
                }
                guard let (url, outcome) = await group.next() else { return }
                active -= 1
                switch outcome {
                case .stored: break
                case .refused: failed.insert(url)
                // Sin red, con datos reducidos, con el disco lleno o con el servidor pidiendo calma: ya se seguirá otra vez.
                case .stop: left = []
                }
            }
        }
    }

    private enum Outcome: Sendable { case stored, refused, stop }

    /// Las que faltan. De paso, pasa a la biblioteca las que ya se habían bajado al mirarlas, y quita las que sobran.
    @concurrent
    private nonisolated static func prepare(_ artworks: @Sendable () throws -> [ArtworkSpec], in disk: ArtworkDisk, generation: Int) async -> [Item] {
        // Sin poder leer la biblioteca, o vacía, no se sabe cuáles sobran.
        guard let artworks = try? artworks(), !artworks.isEmpty else { return [] }
        var wanted: Set<String> = [], items: [Item] = []
        for artwork in artworks {
            guard let item = item(artwork), wanted.insert(LibraryArtworkFolder.name(of: item.key)).inserted else { continue }
            items.append(item)
        }
        disk.library.keepOnly(wanted, generation: generation)
        let stored = disk.library.names
        return items.filter { item in
            guard !Task.isCancelled, !stored.contains(LibraryArtworkFolder.name(of: item.key)) else { return false }
            guard let data = disk.recent.cachedData(for: item.key) else { return true }
            return (try? move(data, item.key, in: disk, generation: generation)) == nil
        }
    }

    private nonisolated static func item(_ artwork: ArtworkSpec) -> Item? {
        guard let request = ArtworkRequest(artwork, size: CGSize(width: side, height: side), scale: 1) else { return nil }
        guard request.decodeSize != nil else { return Item(key: request.url.absoluteString, url: request.url, resource: nil) }
        let resource = ReducedArtworkStore.resourceID(of: request.url)
        return Item(key: ReducedArtworkStore.key(resource, side: ReducedArtworkStore.storedSide), url: request.url, resource: resource)
    }

    private nonisolated static func move(_ data: Data, _ key: String, in disk: ArtworkDisk, generation: Int) throws {
        try disk.library.store(data, for: key, generation: generation)
        disk.recent.removeData(for: key)
    }

    @concurrent
    private nonisolated static func fetch(
        _ item: Item, disk: ArtworkDisk, reduced: ReducedArtworkStore, download: @escaping ArtworkDownload, generation: Int, session: Int
    ) async -> Outcome {
        do {
            if let resource = item.resource {
                _ = try await reduced.data(for: resource, side: ReducedArtworkStore.storedSide, from: item.url, generation: session, download: download)
                guard let data = disk.recent.cachedData(for: item.key) else { return .stop }
                try move(data, item.key, in: disk, generation: generation)
                return .stored
            }
            // Puede haberla bajado entretanto quien la tenga a la vista.
            if let data = disk.recent.cachedData(for: item.key) {
                try move(data, item.key, in: disk, generation: generation)
                return .stored
            }
            let (data, status) = try await download(item.url)
            guard (200..<300).contains(status), !data.isEmpty else { throw ReducedArtworkStore.Failure(status: status) }
            try disk.library.store(data, for: item.key, generation: generation)
            return .stored
        } catch let error as ReducedArtworkStore.Failure {
            return error.status == 429 || error.status >= 500 ? .stop : .refused
        } catch let error as URLError where [.cannotDecodeContentData, .badServerResponse].contains(error.code) {
            return .refused
        } catch {
            return .stop
        }
    }
}
