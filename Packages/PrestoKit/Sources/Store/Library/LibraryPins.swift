import Foundation

// Los fijados no están en la base: son una lista corta que da Apple y que se guarda con las demás respuestas.
// Los cambios que hace el usuario sí van al diario, como los demás, y se ponen encima de esa lista hasta que ella
// los traiga.

/// Algo recién fijado: lo justo para enseñar su fila mientras Apple no la manda.
public struct LibraryPinRecord: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable { case song, album, playlist, artist }

    /// El de biblioteca: es el que pide Apple.
    public var id: String
    public var kind: Kind
    public var title: String
    public var subtitle: String?
    public var artwork: LibraryArtwork?
    /// El álbum de una canción, que es la página que abre.
    public var albumID: String?

    public init(id: String, kind: Kind, title: String, subtitle: String? = nil, artwork: LibraryArtwork? = nil, albumID: String? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.artwork = artwork
        self.albumID = albumID
    }
}

extension LibraryLocalChange {
    /// Solo cambia los fijados.
    var isAboutPins: Bool {
        switch self {
        case .pin, .unpin, .movePin: true
        default: false
        }
    }
}

extension LibraryStore {
    /// La lista de fijados de Apple con lo que ha cambiado el usuario encima. Si ella ya lo trae, queda igual.
    ///
    /// - Parameter new: cómo se enseña algo recién fijado. `nil`: no se puede enseñar.
    public func withPinEdits<Pin>(_ pins: [Pin], id: KeyPath<Pin, String>, new: (LibraryPinRecord) -> Pin?) -> [Pin] {
        edits.journal.withLock { $0.entries.map(\.change) }.reduce(into: pins) { pins, change in
            switch change {
            case .pin(let record):
                if !pins.contains(where: { $0[keyPath: id] == record.id }), let pin = new(record) { pins.append(pin) }
            case .unpin(let gone):
                pins.removeAll { $0[keyPath: id] == gone }
            case .movePin(let moved, let previous):
                guard let index = pins.firstIndex(where: { $0[keyPath: id] == moved }) else { return }
                // El de delante se ha quitado: se queda donde estaba.
                if let previous, !pins.contains(where: { $0[keyPath: id] == previous }) { return }
                let pin = pins.remove(at: index)
                pins.insert(pin, at: previous.flatMap { previous in pins.firstIndex { $0[keyPath: id] == previous } }.map { $0 + 1 } ?? 0)
            default: break
            }
        }
    }

    /// Ha llegado una lista pedida cuando Apple ya sabía de estos cambios: a partir de ahora manda ella. Si no, lo
    /// que se cambie en otro dispositivo tardaría en verse lo que dura un cambio confirmado en el diario.
    public func forgetPinEdits(confirmedBefore date: Date) {
        edits.journal.withLock { journal in
            journal.entries.removeAll { entry in entry.change.isAboutPins && entry.confirmedAt.map { $0 < date } ?? false }
        }
    }
}
