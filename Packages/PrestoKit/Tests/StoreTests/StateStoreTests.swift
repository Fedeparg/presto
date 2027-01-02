import Foundation
import GRDB
import Testing
@testable import Store

@Suite struct StateStoreTests {
    private struct Section: Codable, Equatable, Sendable {
        var name: String
        var identifier: String?
    }

    private static let width = StateKey("sidebar.width", default: 220.0)
    private static let section = StateKey("last.section", default: Section(name: "home"))

    @Test func defaultsAndRoundTrip() throws {
        let state = try LocalStore.temporary().state
        #expect(state.value(for: Self.width) == 220)
        #expect(state.value(for: Self.section) == Section(name: "home"))
        try state.set(310.5, for: Self.width)
        try state.set(Section(name: "playlist", identifier: "p.1"), for: Self.section)
        // Se ve al momento, antes de llegar al disco.
        #expect(state.value(for: Self.width) == 310.5)
        #expect(state.value(for: Self.section) == Section(name: "playlist", identifier: "p.1"))
        state.remove(Self.width)
        #expect(state.value(for: Self.width) == 220)
    }

    @Test func valueOfAnotherTypeGivesDefault() throws {
        let state = try LocalStore.temporary().state
        try state.set("texto", for: StateKey("sidebar.width", default: ""))
        #expect(state.value(for: Self.width) == 220)
    }

    @Test func unencodableValueThrows() throws {
        let state = try LocalStore.temporary().state
        #expect(throws: EncodingError.self) { try state.set(.infinity, for: Self.width) }
        #expect(state.value(for: Self.width) == 220)
    }

    @Test func reachesDiskWithoutFlush() async throws {
        let store = try LocalStore.temporary()
        for value in 200...400 { try store.state.set(Double(value), for: Self.width) }
        var saved: Data?
        for _ in 0..<300 where saved == nil {
            try await Task.sleep(for: .milliseconds(10))
            saved = try storedValue(in: store)
        }
        #expect(saved == Data("400".utf8))
    }

    @Test func failedWriteStaysPending() async throws {
        let store = try LocalStore.temporary()
        try store.connection.write { try $0.execute(sql: "ALTER TABLE appState RENAME TO parked") }
        try store.state.set(300, for: Self.width)
        await #expect(throws: (any Error).self) { try await store.state.flush() }
        try store.connection.write { try $0.execute(sql: "ALTER TABLE parked RENAME TO appState") }
        try await store.state.flush()
        #expect(try storedValue(in: store) == Data("300".utf8))
    }

    @Test func removalReachesDisk() async throws {
        let store = try LocalStore.temporary()
        try store.state.set(300, for: Self.width)
        try store.flushBlocking()
        #expect(try storedValue(in: store) != nil)
        store.state.remove(Self.width)
        try await store.flush()
        #expect(try storedValue(in: store) == nil)
    }

    /// Neither in the pages that are no longer used nor in the WAL, also if the app is closed before it is written.
    @Test(arguments: [true, false]) func whatIsErasedLeavesNoTraceInTheFile(isClosing: Bool) async throws {
        let folder = TestFolder(), store = LocalStore.open(at: folder.database), key = StateKey("searches", default: [String]())
        func remaining() throws -> [String] {
            let text = try ["", "-wal"].map { folder.database.path + $0 }.filter(FileManager.default.fileExists)
                .map { String(decoding: try Data(contentsOf: URL(fileURLWithPath: $0)), as: UTF8.self) }.joined()
            return ["Zarzamora", "Quimera", "310.5"].filter(text.contains)
        }
        // Long enough to need pages of its own, and written more than once, like the real list.
        for word in ["Zarzamora", "Quimera"] {
            try store.state.set((0..<1000).map { "\(word) \($0)" }, for: key)
            try await store.flush()
        }
        #expect(try remaining() == ["Zarzamora", "Quimera"])
        store.state.erase(key)
        try store.state.set(310.5, for: Self.width)
        if isClosing { try store.flushBlocking() } else { try await store.flush() }
        #expect(try remaining() == ["310.5"], "the rest stays")
        #expect(store.state.value(for: key) == [] && store.state.value(for: Self.width) == 310.5)
        // And it can be used again.
        try store.state.set(["otra"], for: key)
        try await store.flush()
        #expect(LocalStore.open(at: folder.database).state.value(for: key) == ["otra"])
    }

    @Test func anErasureThatFailsStaysPending() async throws {
        let store = try LocalStore.temporary()
        try store.state.set(300, for: Self.width)
        try await store.state.flush()
        try await store.connection.writeAsync { try $0.execute(sql: "ALTER TABLE appState RENAME TO parked") }
        store.state.erase(Self.width)
        await #expect(throws: (any Error).self) { try await store.state.flush() }
        try await store.connection.writeAsync { try $0.execute(sql: "ALTER TABLE parked RENAME TO appState") }
        try await store.state.flush()
        #expect(try storedValue(in: store) == nil)
    }

    @Test func concurrentUse() async throws {
        let store = try LocalStore.temporary()
        await withThrowingTaskGroup(of: Void.self) { group in
            for task in 0..<8 {
                group.addTask {
                    let key = StateKey("k\(task)", default: 0)
                    for value in 1...100 {
                        try store.state.set(value, for: key)
                        #expect(store.state.value(for: key) == value)
                        if value.isMultiple(of: 10) { try await store.flush() }
                    }
                }
            }
        }
        try await store.flush()
        let saved = try store.connection.read { try Data.fetchAll($0, sql: "SELECT value FROM appState") }
        #expect(saved == Array(repeating: Data("100".utf8), count: 8))
    }

    private func storedValue(in store: LocalStore) throws -> Data? {
        try store.connection.read { try Data.fetchOne($0, sql: "SELECT value FROM appState WHERE key = 'sidebar.width'") }
    }
}
