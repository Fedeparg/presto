import Foundation
import PrestoUI
import Store

/// Lo que se enseña de los fijados: la lista de Apple con lo que se acaba de cambiar aquí y sin lo que ya no está en
/// la biblioteca, que Apple puede seguir mandando un rato.
@MainActor
final class PinPresenter {
    private let library: LibraryStore
    /// Lo fijado que se ha visto en la biblioteca, y lo que estaba y ya no está.
    private var saved: Set<String> = []

    init(library: LibraryStore) { self.library = library }

    /// Lo que Apple tarda como mucho en enseñar un fijado nuevo. Se vio en menos de un segundo.
    nonisolated static let delay: TimeInterval = 5

    /// Apple ha mandado la lista: lo confirmado bastante antes de pedirla ya viene en ella.
    func received(requestedAt: Date) { library.forgetPinEdits(confirmedBefore: requestedAt.addingTimeInterval(-Self.delay)) }

    func pins(_ pins: [SidebarPin]) -> [SidebarPin] {
        withoutRemoved(library.withPinEdits(pins, id: \.id, new: LibraryMapper.pin)) { pin in
            MediaCard(id: pin.id, title: pin.title, route: pin.track == nil ? pin.route : nil, playable: pin.track.map(Playable.track))
        }
    }

    /// Lo mismo, para su página.
    func content(_ content: PageContent) -> PageContent {
        guard case .grid(let title, let cards) = content else { return content }
        return .grid(title: title, withoutRemoved(library.withPinEdits(cards, id: \.id, new: LibraryMapper.card)) { $0 })
    }

    /// Algo que no esté en la biblioteca puede ser reciente y no haberse leído todavía: solo cuenta lo que se ha
    /// visto en ella, como en `RouteLoader`.
    private func withoutRemoved<Pin>(_ pins: [Pin], card: (Pin) -> MediaCard) -> [Pin] {
        guard (try? library.isComplete(Set(LibraryKind.allCases))) == true else { return pins }
        return pins.filter { pin in
            let card = card(pin)
            guard let isSaved = try? library.contains(card) else { return true }
            if isSaved { saved.insert(card.id) }
            return isSaved || !saved.contains(card.id)
        }
    }
}
