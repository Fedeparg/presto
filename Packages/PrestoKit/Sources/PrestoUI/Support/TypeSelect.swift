import SwiftUI

/// Escribir para saltar a una canción, como en cualquier lista del sistema: las letras seguidas se suman, y tras
/// una pausa se empieza otra vez.
struct TypeSelect: Equatable {
    /// La de las tablas del sistema es parecida; con una más corta se parten las palabras.
    static let pause = Duration.seconds(1)

    private(set) var text = ""
    private var last: ContinuousClock.Instant?

    /// Lo escrito hasta ahora, con esa letra.
    mutating func type(_ characters: String, at now: ContinuousClock.Instant = .now) -> String {
        if let last, now - last > Self.pause { text = "" }
        last = now
        text += characters
        return text
    }

    /// La primera que empieza así, sin contar mayúsculas, acentos ni el artículo: en una lista ordenada, «The
    /// Beatles» está en la B. Se mira por lo que esté ordenada, que es lo que se ve seguido.
    static func row(startingWith text: String, in tracks: [TrackRow], sortedBy field: ListSort.Field?) -> Int? {
        let start = ListText.folded(text)
        guard !start.isEmpty else { return nil }
        return tracks.firstIndex { track in
            let name = ListText.folded(field == .artist ? track.artist : field == .album ? track.album ?? "" : track.title)
            return name.hasPrefix(start) || ListText.withoutArticle(name).hasPrefix(start)
        }
    }

    /// Las letras y los números sin más teclas que las de escribirlos: lo demás son atajos.
    static func isTyping(_ press: EventModifiers) -> Bool { press.isDisjoint(with: [.command, .control, .option]) }
}
