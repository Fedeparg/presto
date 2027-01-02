import Foundation
import GRDB
import Testing
@testable import Store

@Suite struct ResponseCacheTests {
    @Test(arguments: [0, 1, 200, 1023, 1024, 20_000, 250_000, 1_048_576])
    func roundTripRandomBody(size: Int) async throws {
        let cache = try LocalStore.temporary().responses
        let body = randomBody(size)
        try await cache.store(body, forKey: "k")
        #expect(try cache.response(forKey: "k")?.body == body)
        #expect(try await cache.loadResponse(forKey: "k")?.body == body)
    }

    @Test(arguments: [200, 1024, 20_000, 250_000, 1_048_576])
    func roundTripJSON(size: Int) async throws {
        let cache = try LocalStore.temporary().responses
        let body = syntheticJSON(size: size)
        try await cache.store(body, forKey: "k")
        #expect(try cache.response(forKey: "k")?.body == body)
        let statistics = try await cache.statistics()
        #expect(statistics.entryCount == 1)
        #expect(statistics.originalBytes == body.count)
        if size >= 20_000 { #expect(statistics.storedBytes < body.count / 2) }
    }

    @Test func missingKey() async throws {
        let cache = try LocalStore.temporary().responses
        #expect(try cache.response(forKey: "nada") == nil)
        #expect(try await cache.loadResponse(forKey: "nada") == nil)
    }

    @Test func bodyTooLarge() async throws {
        let cache = try LocalStore.temporary().responses
        let size = ResponseCache.maximumBodySize + 1
        await #expect(throws: StoreError.bodyTooLarge(bytes: size)) {
            try await cache.store(Data(count: size), forKey: "k")
        }
    }

    @Test func overwriteReplacesBodyAndDate() async throws {
        let clock = TestClock()
        let store = try LocalStore.temporary(configuration: .test(clock: clock))
        try await store.responses.store(syntheticJSON(size: 30_000), forKey: "k")
        clock.advance(10)
        try await store.responses.store(Data("nuevo".utf8), forKey: "k")
        let response = try #require(try store.responses.response(forKey: "k"))
        #expect(response.body == Data("nuevo".utf8))
        #expect(response.fetchedAt == clock.now)
        #expect(try await store.responses.statistics().storedBytes == 5)
        // No queda ningún cuerpo huérfano.
        #expect(try store.connection.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM responseBody") } == 1)
    }

    @Test func olderResponseDoesNotReplaceNewer() async throws {
        let clock = TestClock()
        let cache = try LocalStore.temporary(configuration: .test(clock: clock)).responses
        try await cache.store(Data("nueva".utf8), forKey: "k", fetchedAt: clock.now)
        try await cache.store(Data("vieja".utf8), forKey: "k", fetchedAt: clock.now - 5)
        #expect(try cache.response(forKey: "k")?.body == Data("nueva".utf8))
    }

    @Test func dateInTheFutureCanBeReplaced() async throws {
        let clock = TestClock()
        let cache = try LocalStore.temporary(configuration: .test(clock: clock)).responses
        try await cache.store(Data("futura".utf8), forKey: "k", fetchedAt: clock.now + 1000)
        #expect(try cache.response(forKey: "k")?.age == 0)
        try await cache.store(Data("actual".utf8), forKey: "k")
        #expect(try cache.response(forKey: "k")?.body == Data("actual".utf8))
    }

    @Test func age() async throws {
        let clock = TestClock()
        let cache = try LocalStore.temporary(configuration: .test(clock: clock)).responses
        let start = clock.now
        try await cache.store(Data("a".utf8), forKey: "k")
        clock.advance(90)
        let response = try #require(try cache.response(forKey: "k"))
        #expect(response.age == 90)
        #expect(response.fetchedAt == start)
    }

    @Test func pruneRemovesLeastRecentlyUsed() async throws {
        let clock = TestClock()
        let cache = try LocalStore.temporary(configuration: .test(clock: clock)).responses
        for key in ["a", "b", "c", "d"] {
            try await cache.store(randomBody(10_000), forKey: key)
            clock.advance(1)
        }
        // «a» es la más antigua, pero se acaba de usar: deben caer «b» y «c».
        _ = try cache.response(forKey: "a")
        let result = try await cache.prune(maximumBytes: 20_000)
        #expect(result == .init(removedEntries: 2, removedBytes: 20_000))
        #expect(try cache.response(forKey: "a") != nil)
        #expect(try cache.response(forKey: "b") == nil)
        #expect(try cache.response(forKey: "c") == nil)
        #expect(try cache.response(forKey: "d") != nil)
    }

    @Test func pruneUnderLimitRemovesNothing() async throws {
        let cache = try LocalStore.temporary().responses
        try await cache.store(randomBody(10_000), forKey: "a")
        #expect(try await cache.prune() == .init(removedEntries: 0, removedBytes: 0))
        #expect(try await cache.prune(maximumBytes: 10_000).removedEntries == 0)
        #expect(try await cache.prune(maximumBytes: 9_999).removedEntries == 1)
    }

    @Test func pruneByAge() async throws {
        let clock = TestClock()
        let cache = try LocalStore.temporary(configuration: .test(clock: clock)).responses
        try await cache.store(randomBody(100), forKey: "vieja")
        clock.advance(1000)
        try await cache.store(randomBody(100), forKey: "nueva")
        // Leerla no la rejuvenece: cuenta la fecha en que se obtuvo.
        _ = try cache.response(forKey: "vieja")
        #expect(try await cache.prune(maximumAge: 500).removedEntries == 1)
        #expect(try cache.response(forKey: "vieja") == nil)
        #expect(try cache.response(forKey: "nueva") != nil)
    }

    @Test func writesKeepTheCacheUnderItsLimit() async throws {
        let clock = TestClock()
        let limit = 200_000
        let cache = try LocalStore.temporary(configuration: .test(clock: clock, maximumCacheBytes: limit)).responses
        for index in 0..<100 {
            try await cache.store(randomBody(5_000), forKey: "k\(index)")
            clock.advance(1)
            #expect(try await cache.statistics().storedBytes <= limit + limit / 20 + 5_000)
        }
        #expect(try cache.response(forKey: "k99") != nil)
        #expect(try cache.response(forKey: "k0") == nil)
    }

    @Test func accessesSurviveReopeningAfterFlush() async throws {
        let folder = TestFolder()
        let clock = TestClock()
        do {
            let store = LocalStore.open(at: folder.database, configuration: .test(clock: clock))
            for key in ["a", "b"] {
                try await store.responses.store(randomBody(5_000), forKey: key)
                clock.advance(1)
            }
            _ = try store.responses.response(forKey: "a")
            try store.flushBlocking()
        }
        let cache = LocalStore.open(at: folder.database, configuration: .test(clock: clock)).responses
        try await cache.prune(maximumBytes: 5_000)
        #expect(try cache.response(forKey: "a") != nil)
        #expect(try cache.response(forKey: "b") == nil)
    }

    @Test func readsAloneFlushAccessesInBatches() async throws {
        let clock = TestClock()
        let store = try LocalStore.temporary(configuration: .test(clock: clock))
        for index in 0..<64 { try await store.responses.store(Data("x".utf8), forKey: "k\(index)") }
        clock.advance(100)
        for index in 0..<64 { _ = try store.responses.response(forKey: "k\(index)") }
        let expected = clock.now.timeIntervalSince1970
        var written = 0
        for _ in 0..<200 where written < 64 {
            try await Task.sleep(for: .milliseconds(10))
            written = try store.connection.read {
                try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM response WHERE lastAccess = ?", arguments: [expected])!
            }
        }
        #expect(written == 64)
    }

    @Test func removeByKey() async throws {
        let cache = try LocalStore.temporary().responses
        try await cache.store(randomBody(10), forKey: "a")
        #expect(try await cache.remove(forKey: "a"))
        #expect(try await cache.remove(forKey: "a") == false)
        #expect(try cache.response(forKey: "a") == nil)
    }

    @Test func removeByPrefix() async throws {
        let store = try LocalStore.temporary()
        let cache = store.responses
        let kept = ["/v1/me/librarY/x", "/v1/me/library", "/v1/catalog/es/songs/1", "/v1/zzz", "/v1/me/%"]
        let removed = ["/v1/me/library/", "/v1/me/library/songs?limit=100", "/v1/me/library/ñandú", "/v1/me/library/😀"]
        for key in kept + removed { try await cache.store(Data("x".utf8), forKey: key) }
        #expect(try await cache.removeAll(withPrefix: "/v1/me/library/") == removed.count)
        for key in kept { #expect(try cache.response(forKey: key) != nil, "\(key)") }
        for key in removed { #expect(try cache.response(forKey: key) == nil, "\(key)") }
        // Los comodines de SQL se toman al pie de la letra.
        #expect(try await cache.removeAll(withPrefix: "/v1/me/%") == 1)
        #expect(try await cache.removeAll(withPrefix: "") == kept.count - 1)
        #expect(try store.connection.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM responseBody") } == 0)
    }

    @Test func removeByPrefixWithAnException() async throws {
        let cache = try LocalStore.temporary().responses
        let kept = ["/v1/me/~/songs/1", "/v1/me/~/songs/", "/v1/me/~popular/900", "/v1/catalog/1"], removed = ["/v1/me/~/songs", "/v1/me/~/Songs/1", "/v1/me/x"]
        for key in kept + removed { try await cache.store(Data("x".utf8), forKey: key) }
        let ticket = cache.ticket()
        #expect(try await cache.removeAll(withPrefix: "/v1/me/", except: ["/v1/me/~/songs/", "/v1/me/~popular/"]) == removed.count)
        for key in kept { #expect(try cache.response(forKey: key) != nil, "\(key)") }
        for key in removed { #expect(try cache.response(forKey: key) == nil, "\(key)") }
        // Lo que estaba de camino sigue la misma regla.
        for key in kept + removed { try await cache.store(Data("y".utf8), forKey: key, ticket: ticket) }
        for key in kept { #expect(try cache.response(forKey: key)?.body == Data("y".utf8), "\(key)") }
        for key in removed { #expect(try cache.response(forKey: key) == nil, "\(key)") }
        // Un borrado sin excepción sí las alcanza.
        try await cache.removeAll(withPrefix: "/v1/me/")
        try await cache.store(Data("z".utf8), forKey: kept[0], ticket: ticket)
        #expect(try cache.response(forKey: kept[0]) == nil)
    }

    /// Lo que se pidió antes de borrar no puede volver después; lo demás, sí.
    @Test func anAnswerAskedBeforeRemovingItsKeyIsNotStored() async throws {
        let cache = LocalStore.inMemory().responses
        let before = cache.ticket()
        try await cache.removeAll(withPrefix: "/v1/me/")
        try await cache.store(Data("vieja".utf8), forKey: "/v1/me/x", ticket: before)
        #expect(try cache.response(forKey: "/v1/me/x") == nil)
        try await cache.store(Data("catálogo".utf8), forKey: "/v1/catalog/x", ticket: before)
        #expect(try cache.response(forKey: "/v1/catalog/x") != nil)
        try await cache.store(Data("nueva".utf8), forKey: "/v1/me/x", ticket: cache.ticket())
        #expect(try cache.response(forKey: "/v1/me/x")?.body == Data("nueva".utf8))

        let other = cache.ticket()
        try await cache.removeAll()
        try await cache.store(Data("vieja".utf8), forKey: "/v1/catalog/x", ticket: other)
        #expect(try cache.response(forKey: "/v1/catalog/x") == nil)
    }

    @Test func removeAllReturnsSpace() async throws {
        let cache = try LocalStore.temporary().responses
        // Las tablas vacías de la biblioteca también ocupan: se compara con el fichero recién creado.
        let empty = try await cache.statistics().databaseBytes
        for index in 0..<20 { try await cache.store(randomBody(100_000), forKey: "k\(index)") }
        #expect(try await cache.statistics().databaseBytes > 2_000_000)
        try await cache.removeAll()
        let statistics = try await cache.statistics()
        #expect(statistics.entryCount == 0)
        #expect(statistics.databaseBytes <= empty)
    }

    @Test func undecodableBodyIsReported() async throws {
        let store = try LocalStore.temporary()
        try await store.responses.store(syntheticJSON(size: 20_000), forKey: "k")
        try store.connection.write { try $0.execute(sql: "UPDATE responseBody SET body = x'00112233'") }
        #expect(throws: StoreError.corruptBody(key: "k")) { try store.responses.response(forKey: "k") }
        // Guardar de nuevo la arregla.
        try await store.responses.store(Data("ok".utf8), forKey: "k")
        #expect(try store.responses.response(forKey: "k")?.body == Data("ok".utf8))
    }

    @Test func concurrentReadsAndWrites() async throws {
        let cache = try LocalStore.temporary().responses
        // Cada cuerpo repite un único byte: una lectura a medias mezclaría dos.
        for key in 0..<4 { try await cache.store(Data(repeating: 0, count: 60_000), forKey: "k\(key)") }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for writer in 0..<4 {
                group.addTask {
                    for round in 1...40 {
                        try await cache.store(Data(repeating: UInt8(round), count: 60_000 + round), forKey: "k\(writer)")
                    }
                }
            }
            for reader in 0..<8 {
                group.addTask {
                    for round in 0..<200 {
                        let key = "k\(round % 4)"
                        let loaded = reader.isMultiple(of: 2) ? try cache.response(forKey: key) : try await cache.loadResponse(forKey: key)
                        let body = try #require(loaded).body
                        let first = try #require(body.first)
                        #expect(body.count == 60_000 + Int(first))
                        #expect(body.allSatisfy { $0 == first })
                    }
                }
            }
            try await group.waitForAll()
        }
        for key in 0..<4 { #expect(try cache.response(forKey: "k\(key)")?.body.first == 40) }
    }
}
