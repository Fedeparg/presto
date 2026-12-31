import SwiftUI

/// Palabras una detrás de otra, partiendo de línea como un texto normal.
///
/// Un `Text` con enlaces dentro también fluye, pero sus enlaces no se subrayan con el ratón encima,
/// no avisan de que se van a abrir y no se llega a ellos con el tabulador.
struct WordFlow: Layout {
    /// Las líneas, centradas. Si no, todas empiezan a la izquierda.
    var isCentered = false

    /// La palabra va pegada a la anterior: no se puede partir entre las dos.
    struct IsGlued: LayoutValueKey {
        static let defaultValue = false
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let sizes = sizes(subviews, width: width)
        let origins = Self.origins(sizes: sizes, isGlued: subviews.map { $0[IsGlued.self] }, width: width)
        return CGSize(width: zip(origins, sizes).map { $0.x + $1.width }.max() ?? 0, height: zip(origins, sizes).map { $0.y + $1.height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // El ancho propuesto y no el que ocupa: con ese justo, el redondeo podría bajar una palabra.
        let width = proposal.width ?? .infinity
        let sizes = sizes(subviews, width: width)
        var origins = Self.origins(sizes: sizes, isGlued: subviews.map { $0[IsGlued.self] }, width: width)
        if isCentered { Self.center(&origins, sizes: sizes, width: bounds.width) }
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + origins[index].x, y: bounds.minY + origins[index].y), proposal: ProposedViewSize(sizes[index]))
        }
    }

    /// Una palabra más ancha que la línea se parte ella sola.
    private func sizes(_ subviews: Subviews, width: CGFloat) -> [CGSize] {
        subviews.map { subview in
            let size = subview.sizeThatFits(.unspecified)
            return size.width > width ? subview.sizeThatFits(ProposedViewSize(width: width, height: nil)) : size
        }
    }

    /// Dónde va cada palabra.
    static func origins(sizes: [CGSize], isGlued: [Bool], width: CGFloat) -> [CGPoint] {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        var index = 0
        while index < sizes.count {
            // Lo que no se puede separar baja de línea junto.
            var end = index + 1
            while end < sizes.count, isGlued[end] { end += 1 }
            let group = sizes[index..<end]
            if x > 0, x + group.reduce(0, { $0 + $1.width }) > width {
                y += lineHeight
                (x, lineHeight) = (0, 0)
            }
            for size in group {
                origins.append(CGPoint(x: x, y: y))
                x += size.width
                lineHeight = max(lineHeight, size.height)
            }
            index = end
        }
        return origins
    }

    /// Reparte a los dos lados lo que le sobra a cada línea.
    static func center(_ origins: inout [CGPoint], sizes: [CGSize], width: CGFloat) {
        var start = 0
        while start < origins.count {
            let end = origins[start...].firstIndex { $0.y != origins[start].y } ?? origins.count
            let spare = max(0, width - origins[end - 1].x - sizes[end - 1].width) / 2
            for index in start..<end { origins[index].x += spare }
            start = end
        }
    }
}

/// Una palabra del subtítulo, o el trozo de ella que es de un artista: en «Ana, Eva», «Ana» y «,».
struct SubtitleWord: Identifiable, Hashable {
    let id: Int
    /// Con el espacio que la sigue, si lo hay.
    var text: String
    /// El trozo del subtítulo del que sale.
    var part: Int
    var artist: ArtistLink?
    /// La primera de su trozo.
    var isFirst: Bool
    /// Sin espacio entre esta y la anterior.
    var isGlued: Bool

    static func split(_ parts: [DetailHeader.SubtitlePart]) -> [SubtitleWord] {
        var words: [SubtitleWord] = []
        var isAfterSpace = true
        for (index, part) in parts.enumerated() {
            var isFirst = true
            var rest = part.text[...]
            while !rest.isEmpty {
                let word = rest.prefix { !$0.isWhitespace }
                rest = rest[word.endIndex...]
                let space = rest.prefix(while: \.isWhitespace)
                rest = rest[space.endIndex...]
                if word.isEmpty {
                    // El espacio que separa del trozo anterior va con la última palabra de este.
                    if !words.isEmpty, !isAfterSpace { words[words.count - 1].text += "\u{A0}" }
                } else {
                    words.append(SubtitleWord(id: words.count, text: word + (space.isEmpty ? "" : "\u{A0}"), part: index, artist: part.artist, isFirst: isFirst, isGlued: !isAfterSpace))
                    isFirst = false
                }
                isAfterSpace = !space.isEmpty
            }
        }
        return words
    }
}
