import CoreTransferable
import SwiftUI

// Es la parte de `trabajo/fase-9-barra-lateral` que hace falta para la cola, con los mismos nombres. Al juntar las dos
// ramas se queda la de allí, que lo tiene todo.

/// Lo que se arrastra dentro de Presto.
enum DragContent: Hashable {
    /// Canciones de una lista, en su orden.
    case tracks([TrackRow], route: Route)
    case card(MediaCard)

    /// Sobre qué se daría una orden, si es una sola cosa.
    var target: LibraryTarget? {
        switch self {
        case .tracks(let tracks, let route): tracks.count == 1 ? .track(tracks[0], route: route) : nil
        case .card(let card): .card(card)
        }
    }
}

/// Lo que va en el portapapeles del arrastre: solo de qué vista ha salido. Las canciones se quedan en la app, y otra app
/// no recibe nada.
struct DragToken: Codable, Transferable {
    let id: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json).visibility(.ownProcess)
    }
}

/// Lo que se está arrastrando.
@MainActor
final class DragBoard {
    private var last: (id: UUID, content: DragContent)?
    private var isActive = false

    /// `nil` si no hay ninguno en marcha.
    var current: DragContent? { isActive ? last?.content : nil }

    /// - Parameter source: la vista de la que sale. Es siempre el mismo para ella: SwiftUI pide el testigo varias veces
    ///   en un arrastre, y en otras reutiliza el del anterior.
    @discardableResult func begin(_ content: DragContent, from source: UUID = UUID()) -> DragToken {
        last = (source, content)
        isActive = true
        return DragToken(id: source)
    }

    /// Lo soltado llega después de acabar: se guarda hasta el siguiente.
    func end() { isActive = false }

    /// `nil` si no es del último arrastre.
    func content(of tokens: [DragToken]) -> DragContent? {
        last.flatMap { last in tokens.contains { $0.id == last.id } ? last.content : nil }
    }
}

extension RootModel {
    /// Lo que se arrastra desde una fila: todas las elegidas si es una de ellas, como en su menú.
    func dragged(_ track: TrackRow, at row: Int, in page: PageModel) -> DragContent {
        .tracks(selectedTracks(around: row, in: page) ?? [track], route: page.route)
    }
}
