import SwiftUI

/// Escribir para saltar a una canción o a un artista, como en cualquier lista del sistema: las letras seguidas se suman, y tras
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

    /// La primera que empieza así. Se mira por lo que esté ordenada la lista, que es lo que se ve seguido.
    static func row(startingWith text: String, in tracks: [TrackRow], sortedBy field: ListSort.Field?) -> Int? {
        row(startingWith: text, in: tracks.lazy.map { field == .artist ? $0.artist : field == .album ? $0.album ?? "" : field == .genre ? $0.genre ?? "" : $0.title })
    }

    /// El primer nombre que empieza así, sin contar mayúsculas, acentos ni el artículo: en una lista ordenada, «The
    /// Beatles» está en la B. Tampoco los espacios, que no se pueden escribir: son la tecla de pausar.
    static func row(startingWith text: String, in names: some Collection<String>) -> Int? {
        let start = ListText.folded(text).filter { !$0.isWhitespace }
        guard !start.isEmpty else { return nil }
        for (row, name) in names.enumerated() {
            let name = ListText.folded(name)
            if [name[...], ListText.withoutArticle(name)].contains(where: { $0.lazy.filter { !$0.isWhitespace }.starts(with: start) }) { return row }
        }
        return nil
    }

    /// Las letras y los números sin más teclas que las de escribirlos: lo demás son atajos.
    static func isTyping(_ press: EventModifiers) -> Bool { press.isDisjoint(with: [.command, .control, .option]) }
}
