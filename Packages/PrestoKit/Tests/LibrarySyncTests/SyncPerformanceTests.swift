import Foundation
import Metrics
import LibraryTestSupport
import MusicAPI
import Store
import Synchronization
import Testing
@testable import LibrarySync

/// Contesta con respuestas ya preparadas: lo que se mide es decodificar y guardar, no la red.
private final class RecordedTransport: LibraryTransport {
    private let source: FakeAppleMusic
    private let replies = Mutex<[String: Data]>([:])
    init(_ source: FakeAppleMusic) { self.source = source }

    func data<Response>(for request: APIRequest<Response>) async throws -> Data {
        if let data = replies.withLock({ $0[request.cacheKey] }) { return data }
        let data = try await source.data(for: request)
        replies.withLock { $0[request.cacheKey] = data }
        return data
    }

    var bytes: Int { replies.withLock { $0.values.reduce(0) { $0 + $1.count } } }
}

/// Para cifras fiables:
///
///     swift test -c release -Xswiftc -enable-testing --filter LibrarySyncTests.SyncPerformanceTests
@Suite(.serialized) struct SyncPerformanceTests {
    @Test func initialSyncWithoutNetwork() async throws {
        let transport = RecordedTransport(FakeAppleMusic(.realSize))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SyncPerformance-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        for round in 0..<3 {
            let store = LocalStore.open(at: folder.appendingPathComponent("\(round).sqlite"))
            let sync = LibrarySynchronizer(library: store.library, transport: transport)
            let before = MemoryProbe.footprintMB()
            // Mientras tanto, alguien pinta la primera ventana sin parar, como haría el hilo principal.
            let reader = Task {
                var reads: [Double] = [], peak = 0.0
                while !Task.isCancelled {
                    let start = ContinuousClock.now
                    _ = try store.library.songs(limit: 100)
                    reads.append(start.duration(to: .now) / .milliseconds(1))
                    peak = max(peak, MemoryProbe.footprintMB())
                    try? await Task.sleep(for: .milliseconds(1))
                }
                return (reads.sorted(), peak)
            }
            let start = ContinuousClock.now
            try await sync.sync()
            let elapsed = start.duration(to: .now) / .milliseconds(1)
            reader.cancel()
            let (reads, peak) = try await reader.value
            #expect(try store.library.count(of: .songs(.title)) == 3_031)
            // La primera ronda incluye preparar las respuestas.
            guard round > 0 else { continue }
            print(String(
                format: "MEDIDA lectura inicial sin red (%.1f MB de JSON): %.0f ms · memoria al empezar %.1f MB, pico %.1f MB · leer 100 canciones mientras tanto: mediana %.2f, p99 %.2f, máx. %.2f ms",
                Double(transport.bytes) / 1_048_576, elapsed, before, peak, reads[reads.count / 2], reads[(reads.count - 1) * 99 / 100], reads.last!
            ))
            let check = ContinuousClock.now
            #expect(try await sync.sync().changes.isEmpty)
            print(String(format: "MEDIDA comprobación sin cambios, sin red: %.1f ms", check.duration(to: .now) / .milliseconds(1)))
        }
    }
}
