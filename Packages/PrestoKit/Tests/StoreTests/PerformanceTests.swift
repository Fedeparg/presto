import Compression
import Foundation
import Metrics
import Testing
@testable import Store

/// Mide y escribe cifras. Las comprobaciones son holgadas, solo para detectar un desastre:
/// en depuración y con otros tests a la vez, los tiempos varían mucho. Para cifras fiables:
///
///     swift test -c release -Xswiftc -enable-testing --filter StoreTests.PerformanceTests
///
/// La memoria hay que medirla en un proceso limpio, con `--filter StoreTests.PerformanceTests/memory`.
/// La prueba con la caché llena (200 MB) solo se ejecuta con `PRESTO_STORE_HEAVY=1`.
@Suite(.serialized) struct PerformanceTests {
    /// Respuestas reales si están en `spikes/fixtures/me`, junto al repositorio (son privadas: se
    /// leen, no se copian), o sintéticas.
    private static let bodies: [(name: String, data: Data)] = {
        var folder = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { folder.deleteLastPathComponent() }
        folder.append(path: "spikes/fixtures/me")
        let files = [
            ("library-playlists", 20_000), ("library-playlist-tracks", 70_000),
            ("recommendations", 245_000), ("library-songs-include", 910_000),
        ]
        return files.map { name, size in
            if let data = try? Data(contentsOf: folder.appendingPathComponent(name + ".json")) { return (name, data) }
            return ("sintético", syntheticJSON(size: size))
        }
    }()

    @Test func compressionAlgorithms() throws {
        let algorithms = [
            ("LZ4", COMPRESSION_LZ4), ("LZBITMAP", COMPRESSION_LZBITMAP), ("LZFSE", COMPRESSION_LZFSE),
            ("ZLIB", COMPRESSION_ZLIB), ("BROTLI", COMPRESSION_BROTLI), ("LZMA", COMPRESSION_LZMA),
        ]
        for (name, body) in Self.bodies {
            for (algorithm, id) in algorithms {
                let source = [UInt8](body)
                var packed = [UInt8](repeating: 0, count: source.count + 4096)
                var unpacked = [UInt8](repeating: 0, count: source.count)
                var size = 0
                let pack = times(5) { size = compression_encode_buffer(&packed, packed.count, source, source.count, nil, id) }
                let unpack = times(31) {
                    _ = compression_decode_buffer(&unpacked, unpacked.count, packed, size, nil, id)
                }
                #expect(unpacked == source)
                report("compresión \(name) \(source.count) B · \(algorithm)", "\(size) B (\(size * 100 / source.count) %) · comprimir \(pack.median) · descomprimir \(unpack.median)")
            }
        }
    }

    @Test func openAndFirstRead() async throws {
        let folder = TestFolder()
        let body = Self.bodies[2].data
        var created: LocalStore?
        let creation = times(1) { created = LocalStore.open(at: folder.database) }
        try await created?.responses.store(body, forKey: "k")
        created = nil
        report("abrir creando el fichero", "\(creation.median)")

        var opens: [Double] = [], firsts: [Double] = []
        for _ in 0..<20 {
            var store: LocalStore?
            opens += times(1) { store = LocalStore.open(at: folder.database) }
            firsts += try times(1) { _ = try store?.responses.response(forKey: "k") }
        }
        report("abrir fichero existente", opens.summary)
        report("primera lectura tras abrir, \(body.count) B", firsts.summary)
        #expect(opens.median < 100)
    }

    @Test func syncAndAsyncReads() async throws {
        let cache = try LocalStore.temporary().responses
        for (name, body) in Self.bodies {
            try await cache.store(body, forKey: name)
            let sync = try times(300) { _ = try cache.response(forKey: name) }
            report("lectura síncrona \(name) \(body.count) B", sync.summary)
            var async: [Double] = []
            for _ in 0..<300 {
                let start = ContinuousClock.now
                _ = try await cache.loadResponse(forKey: name)
                async.append(start.elapsedMilliseconds)
            }
            report("lectura asíncrona \(name) \(body.count) B", async.summary)
            #expect(sync.median < 20)
        }
    }

    /// Lectura completa (SQLite + descompresión) según cómo esté guardado el cuerpo. Un cuerpo ya
    /// comprimido con LZ4 no encoge más, así que la caché lo guarda tal cual y sirve para comparar.
    @Test func endToEndByAlgorithm() async throws {
        let cache = try LocalStore.temporary().responses
        for (name, body) in Self.bodies {
            let source = [UInt8](body)
            var packed = [UInt8](repeating: 0, count: source.count + 4096)
            let size = compression_encode_buffer(&packed, packed.count, source, source.count, nil, COMPRESSION_LZ4)
            try await cache.store(body, forKey: "lzfse")
            try await cache.store(Data(packed[..<size]), forKey: "lz4")
            var unpacked = [UInt8](repeating: 0, count: source.count)
            let lzfse = try times(300) { _ = try cache.response(forKey: "lzfse") }
            let lz4 = try times(300) {
                let data = try cache.response(forKey: "lz4")!.body
                _ = data.withUnsafeBytes {
                    compression_decode_buffer(&unpacked, unpacked.count, $0.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_LZ4)
                }
            }
            #expect(unpacked == source)
            report("extremo a extremo \(name)", "LZFSE \(lzfse.summary) | LZ4 \(lz4.summary)")
        }
    }

    @Test func readsDuringWrites() async throws {
        let cache = try LocalStore.temporary().responses
        let body = Self.bodies[2].data
        try await cache.store(body, forKey: "leída")
        let alone = try times(500) { _ = try cache.response(forKey: "leída") }

        let writer = Task {
            var writes: [Double] = []
            while !Task.isCancelled {
                let start = ContinuousClock.now
                // GRDB interrumpe la escritura en curso al cancelar la tarea.
                do { try await cache.store(body, forKey: "escrita \(writes.count % 50)") } catch is CancellationError { break }
                writes.append(start.elapsedMilliseconds)
            }
            return writes
        }
        try await Task.sleep(for: .milliseconds(50))
        let busy = try times(1000) { _ = try cache.response(forKey: "leída") }
        writer.cancel()
        let writes = try await writer.value
        report("lectura síncrona \(body.count) B sin escrituras", alone.summary)
        report("lectura síncrona \(body.count) B con escrituras continuas", busy.summary)
        report("escritura \(body.count) B, compresión incluida (\(writes.count))", writes.summary)
        #expect(busy.median < 20)
    }

    /// Lo que espera el hilo principal si otras tareas tienen ocupadas todas las conexiones de lectura.
    @Test func syncReadsWithBusyReaders() async throws {
        let cache = try LocalStore.temporary().responses
        let body = Self.bodies[2].data
        try await cache.store(body, forKey: "k")
        let readers = (0..<16).map { _ in
            Task { while !Task.isCancelled { _ = try? await cache.loadResponse(forKey: "k") } }
        }
        try await Task.sleep(for: .milliseconds(50))
        let busy = try times(1000) { _ = try cache.response(forKey: "k") }
        for reader in readers { reader.cancel() }
        report("lectura síncrona \(body.count) B con 16 tareas leyendo sin parar", busy.summary)
    }

    /// Con `PRESTO_STORE_MEMORY_FILE`, la primera ejecución prepara ese fichero y las siguientes solo
    /// miden: así la memoria que deja libre la preparación no tapa la que se reserva después.
    @Test func memory() async throws {
        let folder = TestFolder()
        let bodies = Self.bodies
        let kept = ProcessInfo.processInfo.environment["PRESTO_STORE_MEMORY_FILE"].map { URL(fileURLWithPath: $0) }
        let database = kept ?? folder.database
        let isPrepared = FileManager.default.fileExists(atPath: database.path)
        if !isPrepared {
            let store = LocalStore.open(at: database)
            for index in 0..<100 { try await store.responses.store(bodies[index % 3].data, forKey: "k\(index)") }
        }
        let start = MemoryProbe.footprintMB()
        let store = LocalStore.open(at: database)
        let opened = MemoryProbe.footprintMB()
        for index in 0..<100 { _ = try store.responses.response(forKey: "k\(index)") }
        let read = MemoryProbe.footprintMB()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<100 { group.addTask { _ = try await store.responses.loadResponse(forKey: "k\(index)") } }
            try await group.waitForAll()
        }
        let concurrent = MemoryProbe.footprintMB()
        for index in 0..<100 { try await store.responses.store(bodies[index % 3].data, forKey: "k\(index)") }
        let written = MemoryProbe.footprintMB()
        store.releaseMemory()
        try await Task.sleep(for: .milliseconds(200))
        let released = MemoryProbe.footprintMB()
        func delta(_ value: Double) -> String { String(format: "%+.2f MB", value - start) }
        report("memoria respecto a antes de abrir (\(String(format: "%.1f", start)) MB, proceso \(isPrepared ? "limpio" : "con la preparación hecha"))", """
            abierta \(delta(opened)) · 100 lecturas síncronas \(delta(read)) · 100 asíncronas a la vez \(delta(concurrent)) \
            · 100 escrituras \(delta(written)) · tras releaseMemory \(delta(released))
            """)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["PRESTO_STORE_HEAVY"] != nil))
    func fullCache() async throws {
        let folder = TestFolder()
        let store = LocalStore.open(at: folder.database)
        let cache = store.responses
        let count = 7_000
        for index in 0..<count { try await cache.store(randomBody(30_000), forKey: "/v1/me/library/songs?offset=\(index)") }
        try await cache.store(Self.bodies[2].data, forKey: "leída")
        let before = try await cache.statistics()
        report("caché llena", "\(before)")
        #expect(before.storedBytes <= 210 * 1_048_576)
        report("lectura síncrona 245 KB con la caché llena", try times(300) { _ = try cache.response(forKey: "leída") }.summary)

        let reader = Task {
            var reads: [Double] = []
            while !Task.isCancelled {
                reads += try times(1) { _ = try cache.response(forKey: "leída") }
                try? await Task.sleep(for: .milliseconds(1))
            }
            return reads
        }
        let start = ContinuousClock.now
        let result = try await cache.prune(maximumBytes: 100 * 1_048_576)
        let elapsed = start.elapsedMilliseconds
        reader.cancel()
        report("poda de 200 a 100 MB", String(format: "%.0f ms", elapsed) + " · \(result)")
        report("lecturas durante la poda", try await reader.value.summary)
        report("tras la poda", "\(try await cache.statistics())")
        var reopened: LocalStore?
        report("abrir con 100 MB", times(5) { reopened = LocalStore.open(at: folder.database) }.summary)
        _ = reopened
    }
}

private func report(_ name: String, _ value: String) { print("MEDIDA \(name): \(value)") }

private func times(_ count: Int, _ operation: () throws -> Void) rethrows -> [Double] {
    var result: [Double] = []
    for _ in 0..<count {
        let start = ContinuousClock.now
        try operation()
        result.append(start.elapsedMilliseconds)
    }
    return result
}

private extension ContinuousClock.Instant {
    var elapsedMilliseconds: Double { duration(to: .now) / .milliseconds(1) }
}

private extension [Double] {
    var median: Double { (percentile(0.5) * 1000).rounded() / 1000 }
    func percentile(_ fraction: Double) -> Double { isEmpty ? 0 : sorted()[Int(Double(count - 1) * fraction)] }
    var summary: String {
        String(format: "mediana %.3f · p99 %.3f · máx. %.3f ms", percentile(0.5), percentile(0.99), percentile(1))
    }
}
