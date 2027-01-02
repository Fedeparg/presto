import AppKit
import CoreTransferable
import SwiftUI

/// Lo que se arrastra dentro de Presto.
enum DragContent: Hashable {
    /// Canciones de una lista, en su orden. Sus puestos se miran al soltarlas: la lista puede cambiar mientras tanto.
    case tracks([TrackRow], route: Route)
    case card(MediaCard)
    case pin(SidebarPin)
    /// Una playlist o una carpeta de la barra lateral.
    case playlist(SidebarPlaylist)

    /// Sobre qué se daría una orden, si es una sola cosa. Una carpeta no tiene.
    var target: LibraryTarget? {
        switch self {
        case .tracks(let tracks, let route): tracks.count == 1 ? .track(tracks[0], route: route) : nil
        case .card(let card): .card(card)
        case .pin(let pin): pin.target
        case .playlist(let playlist): playlist.target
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
    /// Lo que ya se ha mirado en este arrastre: se pregunta con cada movimiento del ratón.
    private var answers: [DropSpot: DropAction?] = [:]
    /// What the queue must not change under.
    let hold = DragHold()

    /// `nil` si no hay ninguno en marcha.
    var current: DragContent? { isActive ? last?.content : nil }

    /// - Parameter source: la vista de la que sale. Es siempre el mismo para ella: SwiftUI pide el testigo varias veces
    ///   en un arrastre, y en otras reutiliza el del anterior.
    @discardableResult func begin(_ content: DragContent, from source: UUID = UUID()) -> DragToken {
        last = (source, content)
        isActive = true
        answers = [:]
        hold.begin()
        return DragToken(id: source)
    }

    /// Lo soltado llega después de acabar: se guarda hasta el siguiente.
    func end() {
        isActive = false
        answers = [:]
        hold.end()
    }

    /// `nil` si no es del último arrastre.
    func content(of tokens: [DragToken]) -> DragContent? {
        last.flatMap { last in tokens.contains { $0.id == last.id } ? last.content : nil }
    }

    func answer(for spot: DropSpot, _ decide: (DragContent) -> DropAction?) -> DropAction? {
        guard let current else { return nil }
        if let known = answers[spot] { return known }
        let answer = decide(current)
        answers[spot] = .some(answer)
        return answer
    }
}

/// Something is being dragged.
///
/// The system's table looks for the place under the mouse only when the mouse moves, and forgets it when its rows change:
/// with the mouse still, it then refused the drop. So the queue keeps its rows until the drag is over.
@MainActor
@Observable
final class DragHold {
    private(set) var isOn = false
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored var isButtonDown: @MainActor () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }

    fileprivate func begin() {
        if !isOn { isOn = true }
        watch?.cancel()
        // Rows of a system list, and rows that are gone, do not say that their drag has ended.
        watch = Task { [weak self] in
            var released = 0
            // The button is up a moment before the drop arrives.
            while released < 3 {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, !Task.isCancelled else { return }
                released = isButtonDown() ? 0 : released + 1
            }
            self?.end()
        }
    }

    fileprivate func end() {
        watch?.cancel()
        watch = nil
        if isOn { isOn = false }
    }
}

/// Dónde se puede soltar algo.
enum DropSpot: Hashable {
    /// La fila de una playlist o de una carpeta.
    case playlist(id: String)
    /// «Todas las playlists»: fuera de las carpetas.
    case playlists
    /// «Fijados».
    case pins
    case pin(id: String)
    /// Encima o debajo de una canción de la página que se ve: su puesto y cuál es, por si la lista acaba de cambiar.
    case track(Int, TrackPlace, isBelow: Bool, route: Route)
    /// La página.
    case page
}

/// Lo que pasa al soltarlo. Todo tiene su orden en un menú.
enum DropAction: Hashable {
    case addToPlaylist(id: String)
    case move(id: String, folder: String?)
    case pin
    case unpin
    case movePin(id: String, after: String?)
    /// Delante de la canción que está en ese puesto.
    case moveTracks(IndexSet, to: Int, route: Route)

    var operation: DropOperation {
        switch self {
        case .addToPlaylist, .pin: .copy
        case .move, .movePin, .moveTracks: .move
        case .unpin: .delete
        }
    }
}

extension RootModel {
    /// Lo que se arrastra desde una fila: todas las elegidas si es una de ellas, como en su menú.
    func dragged(_ track: TrackRow, at row: Int, in page: PageModel) -> DragContent {
        .tracks(selectedTracks(around: row, in: page) ?? [track], route: page.route)
    }

    /// Qué pasaría al soltarlo ahí. `nil`: nada.
    func dropAction(_ content: DragContent, on spot: DropSpot) -> DropAction? {
        guard source.canEditLibrary else { return nil }
        switch spot {
        case .playlist(let id):
            guard let place = sidebar.playlists.find(id)?.item else { return nil }
            if place.isFolder { return move(of: content).flatMap { move in move.folders.contains { $0.id == id } ? .move(id: move.id, folder: id) : nil } }
            return place.canEdit && canAdd(content, toPlaylist: id) ? .addToPlaylist(id: id) : nil
        case .playlists:
            guard let move = move(of: content), move.current != nil else { return nil }
            return .move(id: move.id, folder: nil)
        case .pins:
            return canPin(content) ? .pin : nil
        case .pin(let id):
            if case .pin(let moved) = content { return movePin(moved.id, to: id) }
            if case .playlist(let playlist, library: true) = sidebar.pins.first(where: { $0.id == id })?.route, canAdd(content, toPlaylist: playlist) { return .addToPlaylist(id: playlist) }
            return canPin(content) ? .pin : nil
        case .track(let row, let track, let isBelow, let route):
            if case .pin = content { return .unpin }
            guard case .tracks(let tracks, route) = content, showsOwnOrder(of: route), source.canReorderTracks(in: route), let places = places(of: tracks, in: route),
                  let shown = shownList?.tracks, shown.indices.contains(row), TrackPlace(shown[row]) == track,
                  let first = places.first, let last = places.last else { return nil }
            let destination = isBelow ? row + 1 : row
            // Donde ya están.
            if last - first + 1 == places.count, (first...last + 1).contains(destination) { return nil }
            return .moveTracks(places, to: destination, route: route)
        case .page:
            if case .pin = content { return .unpin }
            return nil
        }
    }

    /// Lo que se está arrastrando, sobre ese sitio.
    func dropAction(on spot: DropSpot) -> DropAction? { drags.answer(for: spot) { dropAction($0, on: spot) } }

    func drop(_ tokens: [DragToken], on spot: DropSpot) {
        guard let content = drags.content(of: tokens) else { return }
        // Las filas de una lista no avisan de que el arrastre ha acabado.
        drags.end()
        guard let action = dropAction(content, on: spot) else { return }
        switch action {
        case .addToPlaylist(let id): edit(.addToPlaylist(id: id), on: content)
        case .pin: edit(.pin, on: content)
        case .unpin: edit(.unpin, on: content)
        case .move(let id, let folder): source.organizeSidebar(.move(id: id, folder: folder))
        case .movePin(let id, let previous): source.organizeSidebar(.movePin(id: id, after: previous))
        case .moveTracks(let places, let destination, let route): _ = source.moveTracks(at: places, to: destination, of: shownList?.tracks ?? [], in: route)
        }
    }

    private func edit(_ command: LibraryCommand, on content: DragContent) {
        if let target = content.target {
            source.editLibrary(command, on: target)
        } else if case .tracks(let tracks, let route) = content {
            source.editLibrary(command, on: tracks, in: route)
        }
    }

    /// Lo mismo que ofrece el menú: con varias canciones, basta con que se pueda meter alguna. Una playlist entera, solo
    /// con el menú: soltarla sobre otra al ordenar la barra lateral le metería sin querer todas sus canciones.
    private func canAdd(_ content: DragContent, toPlaylist id: String) -> Bool {
        if content.target?.isPlaylist == true { return false }
        let targets: [LibraryTarget] = if case .tracks(let tracks, let route) = content {
            tracks.prefix(SelectionMenuState.inspected).map { .track($0, route: route) }
        } else {
            content.target.map { [$0] } ?? []
        }
        return targets.contains { source.libraryMenu(for: $0)?.playlists?.contains { $0.id == id } == true }
    }

    private func canPin(_ content: DragContent) -> Bool { content.target.flatMap(source.libraryMenu)?.pin == .canPin }

    private func move(of content: DragContent) -> FolderMove? {
        if case .playlist(let playlist) = content { return sidebar.playlists.folderMove(of: playlist.id) }
        return content.target.flatMap(folderMove)
    }

    /// Ocupa el puesto del otro: bajando, detrás de él; subiendo, delante.
    private func movePin(_ id: String, to other: String) -> DropAction? {
        let pins = sidebar.pins.map(\.id)
        guard let from = pins.firstIndex(of: id), let to = pins.firstIndex(of: other), from != to else { return nil }
        return .movePin(id: id, after: from < to ? other : to == 0 ? nil : pins[to - 1])
    }
}
