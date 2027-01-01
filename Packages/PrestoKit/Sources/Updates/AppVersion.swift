/// A published version, `0.2.0`. Compared number by number: 0.10 comes after 0.9.
public struct AppVersion: Hashable, Comparable, Sendable, CustomStringConvertible {
    private let parts: [Int]

    /// Only numbers and dots, two or three of them, as `CFBundleShortVersionString` allows. Anything else is not a version.
    public init?(_ text: String) {
        let fields = text.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = fields.compactMap { field in field.allSatisfy { ("0"..."9").contains($0) } ? Int(field) : nil }
        guard (2...3).contains(fields.count), numbers.count == fields.count else { return nil }
        parts = numbers + Array(repeating: 0, count: 3 - numbers.count)
    }

    /// From a release tag: `v0.1.0-beta` is 0.1.0.
    init?(tag: String) {
        let text = tag.hasPrefix("v") ? tag.dropFirst() : tag[...]
        self.init(String(text.prefix { $0 != "-" }))
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    public static func < (first: AppVersion, second: AppVersion) -> Bool { first.parts.lexicographicallyPrecedes(second.parts) }
}
