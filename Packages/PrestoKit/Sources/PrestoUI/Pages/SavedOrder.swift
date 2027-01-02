import CryptoKit
import Foundation
import Metrics

/// The order a long list was last left in, worked out once and kept on the Mac: opening it again only has to read it.
///
/// It says where each row goes, not what it says: the rows are in the library. It also says which rows it was worked out from, so an old one is never
/// taken for good: the list is then sorted again, and kept.
public struct SavedOrder: Codable, Equatable, Sendable {
    /// To be raised when the rules for sorting change (`ListIndex`, `ListText`): the ones kept before do not count.
    private static let currentVersion = 1
    /// Enough for the first frame.
    static let headCount = 100

    private let version: Int
    private let code: String
    private let source: Data
    private let rows: Data
    /// The first rows, which are read from the library on their own.
    public let head: [String]

    init(_ order: [Int], of tracks: [TrackRow], by sort: ListSort, source: Data) {
        (version, code, self.source) = (Self.currentVersion, sort.code, source)
        rows = order.map { UInt32($0).littleEndian }.withUnsafeBytes { Data($0) }
        head = order.prefix(Self.headCount).map { tracks[$0].id }
    }

    /// Its first rows are those of a list sorted like this, as far as it is known without reading the whole list.
    public func isSorted(by sort: ListSort) -> Bool { version == Self.currentVersion && code == sort.code }

    func applied(to tracks: [TrackRow], by sort: ListSort, source: Data) -> [TrackRow]? {
        guard isSorted(by: sort), source == self.source, rows.count == tracks.count * MemoryLayout<UInt32>.size else { return nil }
        let order = rows.withUnsafeBytes { bytes in (0..<tracks.count).map { Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * MemoryLayout<UInt32>.size, as: UInt32.self))) } }
        guard order.allSatisfy(tracks.indices.contains) else { return nil }
        return order.map { tracks[$0] }
    }

    /// Everything the order depends on, in short.
    static func source(of tracks: [TrackRow], by sort: ListSort, facts: SongFacts) -> Data {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(tracks.count * 120)
        for track in tracks {
            for text in [track.id, track.title, track.artist, track.album ?? "", track.genre ?? ""] {
                bytes.append(contentsOf: text.utf8)
                bytes.append(0)
            }
            let fact = switch sort.field {
            case .favorite: facts.favorites.contains(track.id) ? 1 : 0
            case .plays: facts.plays[track.id] ?? 0
            default: 0
            }
            for number in [track.durationMs ?? -1, track.place?.disc ?? -1, track.place?.track ?? -1, fact] {
                withUnsafeBytes(of: Int64(number).littleEndian) { bytes.append(contentsOf: $0) }
            }
        }
        return Data(SHA256.hash(data: bytes))
    }
}

/// Where the order of a list is kept.
public struct SavedOrderStore: Sendable {
    let load: @Sendable () async -> SavedOrder?
    let save: @Sendable (SavedOrder) async -> Void

    public init(load: @escaping @Sendable () async -> SavedOrder?, save: @escaping @Sendable (SavedOrder) async -> Void) { (self.load, self.save) = (load, save) }

    /// Has the order the songs were left in ready for the next time they are opened, without opening them.
    /// - Parameter facts: what the songs do not say themselves, as it is known on this Mac. Only asked for if the order needs it.
    @MainActor
    public func refreshSongs(in defaults: UserDefaults, read: @escaping @Sendable () -> PageContent?, facts: @MainActor (SongFacts.Kind) async -> SongFacts) async {
        let abilities = ListAbilities(.librarySongs)
        guard let sort = ListSortMemory(defaults: defaults).sort(for: abilities) else { return }
        let facts = if let kind = sort.field.facts { await facts(kind) } else { SongFacts() }
        await refresh(sort, natural: abilities.natural, facts, read: read)
    }

    @concurrent
    private func refresh(_ sort: ListSort, natural: ListSort?, _ facts: SongFacts, read: @Sendable () -> PageContent?) async {
        guard let content = read() else { return }
        var index = ListIndex(content, natural: natural, facts: facts)
        _ = await index.list(by: sort, savedIn: self)
    }
}

extension ListIndex {
    /// The whole list in that order: the one kept, if it is still good. If not, sorted now and kept for the next time.
    mutating func list(by sort: ListSort, savedIn store: SavedOrderStore) async -> PageContent {
        guard case .tracks(let title, let tracks) = content, tracks.count > Self.inlineLimit else { return list(ListRequest(sort: sort)) }
        let interval = Metrics.begin("page.savedOrder", sort.code)
        let source = SavedOrder.source(of: tracks, by: sort, facts: facts)
        if let rows = await store.load()?.applied(to: tracks, by: sort, source: source) {
            interval.end("read")
            return .tracks(title: title, rows)
        }
        let order = order(of: tracks, by: sort)
        interval.end("sorted")
        // Showing it does not wait for this.
        Task(priority: .utility) { await store.save(SavedOrder(order, of: tracks, by: sort, source: source)) }
        return .tracks(title: title, order.map { tracks[$0] })
    }
}
