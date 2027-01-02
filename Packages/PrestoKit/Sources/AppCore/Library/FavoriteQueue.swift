/// What is still to be asked to Apple, split into requests: which goes next, and how many at a time.
///
/// It can hold a whole library and lives on the main thread, so it only looks at what goes in the next request.
struct FavoriteQueue<Item: Hashable & Sendable, Kind: Hashable & Sendable> {
    /// What fits in the same request.
    struct Lane: Hashable, Sendable {
        var kind: Kind
        var isLibrary: Bool
    }

    /// Requests of one kind at a time.
    static var limit: Int { 4 }

    private let size: Int
    /// The next one is at the end.
    private var lanes: [Lane: [Item]] = [:]
    /// On screen: they go first. They are in `lanes` too, and are skipped there once they have been asked.
    private var urgent: [Lane: [Item]] = [:]
    private var asking: Set<Item> = []
    private var running: [Lane: Int] = [:]

    init(size: Int) { self.size = size }

    /// Behind what is already waiting. Each lane comes backwards: the first to be asked, at the end.
    mutating func add(_ new: [Lane: [Item]]) {
        for (lane, items) in new { lanes[lane, default: []].insert(contentsOf: items, at: 0) }
    }

    /// It is on screen: it goes in the next request.
    mutating func hurry(_ item: Item, in lane: Lane) { urgent[lane, default: []].append(item) }

    /// The next request, or `nil` if there is none or it has to wait for another to finish. Call `finish` once it is answered.
    /// - Parameter isNeeded: whether it still has to be asked. It may have been answered since it was added.
    mutating func next(where isNeeded: (Item) -> Bool) -> [Item]? {
        while let lane = Set(lanes.keys).union(urgent.keys).filter({ count(of: $0.kind) < Self.limit }).min(by: { running[$0, default: 0] < running[$1, default: 0] }) {
            var batch: [Item] = [], first = urgent.removeValue(forKey: lane) ?? [], rest = lanes.removeValue(forKey: lane) ?? []
            while batch.count < size, let item = first.popLast() ?? rest.popLast() {
                if isNeeded(item), asking.insert(item).inserted { batch.append(item) }
            }
            if !first.isEmpty { urgent[lane] = first }
            if !rest.isEmpty { lanes[lane] = rest }
            guard !batch.isEmpty else { continue }
            running[lane, default: 0] += 1
            return batch
        }
        return nil
    }

    mutating func finish(_ batch: [Item], in lane: Lane) {
        asking.subtract(batch)
        running[lane, default: 0] -= 1
    }

    mutating func removeAll() { self = Self(size: size) }

    private func count(of kind: Kind) -> Int { running.reduce(0) { $0 + ($1.key.kind == kind ? $1.value : 0) } }
}
