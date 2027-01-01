import SwiftUI

/// The notes of a version: the titles, lists and paragraphs of its section in CHANGELOG.md.
struct UpdateNotes: View {
    struct Block: Hashable {
        enum Kind { case title, item, paragraph }
        var kind: Kind
        var text: String
    }

    let text: String

    /// SwiftUI only formats Markdown inside a line: the lines are separated here. One that continues the previous one is joined to it.
    nonisolated static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var isOpen = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.isEmpty {
                isOpen = false
            } else if line.hasPrefix("#") {
                blocks.append(Block(kind: .title, text: line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
                isOpen = false
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                blocks.append(Block(kind: .item, text: String(line.dropFirst(2))))
                isOpen = true
            } else if isOpen {
                blocks[blocks.count - 1].text += " " + line
            } else {
                blocks.append(Block(kind: .paragraph, text: line))
                isOpen = true
            }
        }
        return blocks
    }

    nonisolated private static func formatted(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, block in
                switch block.kind {
                case .title: Text(Self.formatted(block.text)).prestoFont(.headline).padding(.top, 4).accessibilityAddTraits(.isHeader)
                case .paragraph: Text(Self.formatted(block.text)).prestoFont(.body)
                case .item:
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: "•").prestoFont(.body).accessibilityHidden(true)
                        Text(Self.formatted(block.text)).prestoFont(.body)
                    }
                }
            }
        }
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
