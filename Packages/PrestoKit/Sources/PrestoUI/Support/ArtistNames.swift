import Foundation

extension String {
    /// Dónde aparece este nombre como palabras enteras: «Air» no está en «Fairground».
    public func range(ofName name: String) -> Range<String.Index>? {
        range(ofName: name, where: { _ in true })
    }

    /// La primera aparición que valga: «Ana» está en «Anabel y Ana», pero no al principio.
    func range(ofName name: String, where isAllowed: (Range<String.Index>) -> Bool) -> Range<String.Index>? {
        guard !name.isEmpty else { return nil }
        func isEdge(_ character: Character?) -> Bool { character.map { !$0.isLetter && !$0.isNumber } ?? true }
        var start = startIndex
        while let range = range(of: name, options: .caseInsensitive, range: start..<endIndex) {
            if isEdge(self[..<range.lowerBound].last), isEdge(self[range.upperBound...].first), isAllowed(range) { return range }
            start = index(after: range.lowerBound)
        }
        return nil
    }
}

extension DetailHeader {
    var subtitleParts: [SubtitlePart] { SubtitlePart.split(subtitle ?? "", artists: artists) }

    /// Un trozo de una firma: el nombre de un artista, que lleva a su página, o lo que hay entre medias.
    struct SubtitlePart: Hashable {
        var text: String
        var artist: ArtistLink?
    }
}

extension DetailHeader.SubtitlePart {
    /// La firma partida por artistas. Si solo se conoce uno, o no lleva sus nombres, toda ella lleva
    /// al primero.
    static func split(_ subtitle: String, artists: [ArtistLink]) -> [Self] {
        guard !subtitle.isEmpty else { return [] }
        guard let first = artists.first else { return [Self(text: subtitle)] }
        var found: [(range: Range<String.Index>, artist: ArtistLink)] = []
        if artists.count > 1 {
            // El más largo primero: en «Ana Faro y Ana», el de «Ana» no es el del principio.
            for artist in artists.sorted(by: { $0.name.count > $1.name.count }) {
                guard let range = subtitle.range(ofName: artist.name, where: { range in !found.contains { $0.range.overlaps(range) } }) else { continue }
                found.append((range, artist))
            }
        }
        guard !found.isEmpty else { return [Self(text: subtitle, artist: first)] }
        var parts: [Self] = [], end = subtitle.startIndex
        for (range, artist) in found.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            if end < range.lowerBound { parts.append(Self(text: String(subtitle[end..<range.lowerBound]))) }
            parts.append(Self(text: String(subtitle[range]), artist: artist))
            end = range.upperBound
        }
        if end < subtitle.endIndex { parts.append(Self(text: String(subtitle[end...]))) }
        return parts
    }
}
