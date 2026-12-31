import SwiftUI

// Las órdenes de varias canciones elegidas a la vez en una lista. Las de una sola, y las de un álbum
// o una playlist, están en `MenuCommand.swift`.

/// Qué se puede hacer con varias canciones elegidas a la vez.
struct SelectionMenuState: Equatable {
    /// Alguna se puede reproducir.
    var canPlay = false
    /// Alguna puede ir a la cola: los vídeos no.
    var canQueue = false
    /// Alguna se puede añadir a la biblioteca.
    var canAdd = false
    /// Alguna se puede quitar de la biblioteca.
    var canRemove = false
    /// Alguna se puede marcar como favorita.
    var canFavorite = false
    /// Alguna lo es y se puede desmarcar.
    var canUnfavorite = false
    /// A alguna se le puede poner «Sugerir menos».
    var canSuggestLess = false
    /// Alguna lo tiene y se le puede quitar.
    var canUndoSuggestLess = false
    /// Playlists a las que se pueden añadir. `nil` si no se puede añadir ninguna.
    var playlists: [LibraryPlaylistChoice]?
    /// La lista es una playlist que se puede editar: se pueden quitar de ella.
    var canRemoveFromPlaylist = false
    /// Hacia dónde se pueden mover juntas dentro de su playlist.
    var moves: LibraryMoves = []

    /// En cuántas canciones se busca alguna que se pueda meter en una playlist: casi siempre basta la primera.
    static let inspected = 10

    init() {}

    /// Lo que quizá admita alguna se ofrece: la orden se da a todas, y la biblioteca no hace nada con las
    /// que no la admiten.
    ///
    /// - Parameter source: con la edición apagada no se le pregunta nada y solo quedan las órdenes de reproducir.
    @MainActor
    init(tracks: [TrackRow], route: Route, source: any PageSource) {
        canPlay = tracks.contains(where: \.isPlayable)
        canQueue = tracks.contains { $0.isPlayable && !$0.isVideo }
        guard source.canEditLibrary else { return }
        for track in tracks.prefix(Self.inspected) {
            guard let state = source.libraryMenu(for: .track(track, route: route)) else { continue }
            if state.canRemoveFromPlaylist { canRemoveFromPlaylist = true }
            // Las playlists son las mismas para todas.
            playlists = state.playlists
            if playlists != nil { break }
        }
        // Leer las marcas avisa al menú si cambian. Solo las hay de lo que se ha visto: con las demás no basta.
        if let favorites = source.favorites {
            for track in tracks where !track.isVideo {
                if favorites.isFavorite(track: track.id) { canUnfavorite = true } else { canFavorite = true }
                if canFavorite, canUnfavorite { break }
            }
        }
        let known = source.librarySelection(of: tracks, in: route)
        (canSuggestLess, canUndoSuggestLess) = (known.canSuggestLess, known.hasSuggestedLess)
        // Lo dice cada canción y no la página: la de un álbum que se acaba de quitar sigue ahí, con las del catálogo.
        (canAdd, canRemove) = (known.canAdd, !known.removable.isEmpty)
        if canFavorite {
            canUnfavorite = canUnfavorite || known.hasFavorite
            canFavorite = known.canFavorite
        }
    }
}

extension MenuCommand {
    /// Las órdenes de varias canciones a la vez, por grupos y en el mismo orden que las de una. Las
    /// que solo tienen sentido para una (ir al álbum, ir al artista, compartir) no están.
    ///
    /// - Parameter showsInfo: en la barra de menús, «Obtener información» también está, apagada: es de una sola.
    static func groups(forSeveral state: SelectionMenuState, showsInfo: Bool = false) -> [[MenuCommand]] {
        var offered: [MenuCommand] = []
        if state.canPlay { offered += state.canQueue ? [.play, .playNext, .addToQueue] : [.play] }
        if state.canAdd { offered.append(.addToLibrary) }
        if let playlists = state.playlists { offered.append(.addToPlaylist(playlists)) }
        if state.canFavorite { offered.append(.favorite(true)) }
        if state.canUnfavorite { offered.append(.favorite(false)) }
        if state.canSuggestLess { offered.append(.suggestLess(true)) }
        if state.canUndoSuggestLess { offered.append(.suggestLess(false)) }
        offered += state.moves.each.map(MenuCommand.moveTrack)
        if state.canRemoveFromPlaylist { offered.append(.removeFromPlaylist) }
        if state.canRemove { offered.append(.removeFromLibrary(isOwnPlaylist: false)) }
        if showsInfo { offered.append(.getInfo) }
        return arranged(offered)
    }
}

extension RootModel {
    /// Da una orden del menú a varias canciones de una lista, en el orden de la lista.
    func perform(_ command: MenuCommand, on tracks: [TrackRow], in route: Route) {
        // La cola aún no mezcla canciones y vídeos.
        let songs = tracks.filter { $0.isPlayable && !$0.isVideo }
        switch command {
        case .play:
            if !songs.isEmpty {
                source.play(songs, in: route)
            } else if let video = tracks.first(where: \.isPlayable) {
                // Solo hay vídeos: se abre el primero, como al pulsarlo.
                play(video, in: route)
            }
        case .playNext: if !songs.isEmpty { source.enqueue(songs, in: route, next: true) }
        case .addToQueue: if !songs.isEmpty { source.enqueue(songs, in: route, next: false) }
        case .addToLibrary: source.editLibrary(.addToLibrary, on: tracks, in: route)
        case .favorite(let value): source.editLibrary(.setFavorite(value), on: tracks, in: route)
        case .suggestLess(let value): source.editLibrary(.suggestLess(value), on: tracks, in: route)
        case .removeFromPlaylist: source.editLibrary(.removeFromPlaylist, on: tracks, in: route)
        case .removeFromLibrary:
            // Solo las que están: la pregunta dice cuántas son.
            let removable = source.librarySelection(of: tracks, in: route).removable
            if !removable.isEmpty { editing.ask(.removeTracks(removable, route: route)) }
        // Se elige en su submenú.
        case .addToPlaylist: break
        case .moveTrack(let direction):
            guard let places = places(of: tracks, in: route), let first = places.first, let last = places.last, let shown = shownList?.tracks else { break }
            _ = source.moveTracks(at: places, to: direction == .up ? max(0, first - 1) : min(last + 2, shown.count), of: shown, in: route)
        // Son de una sola: el menú de varias no las ofrece.
        case .rename, .pin, .unpin, .movePin, .moveToFolder, .goToAlbum, .goToArtist, .showInLibrary, .showInCatalog, .getInfo, .share, .createStation, .shuffle: break
        }
    }

    /// Esa lista se ve en su orden y entera. Ordenada o filtrada, no se ofrece mover nada en ella: no se notaría, y
    /// los puestos que se ven no son los suyos.
    func showsOwnOrder(of route: Route) -> Bool { shownList.map { $0.page.route != route || $0.page.request.isPlain } ?? true }

    /// Hacia dónde se pueden mover juntas estas canciones de una playlist.
    func moves(of tracks: [TrackRow], in route: Route) -> LibraryMoves {
        guard case .playlist(_, library: true) = route, showsOwnOrder(of: route), source.canReorderTracks(in: route), let places = places(of: tracks, in: route) else { return [] }
        return LibraryMoves(of: places, in: shownList?.tracks.count ?? 0)
    }

    /// Los puestos de estas canciones en la lista que se ve. `nil` si no es la suya, o si falta alguna.
    func places(of tracks: [TrackRow], in route: Route) -> IndexSet? {
        guard let list = shownList, list.page.route == route else { return nil }
        let wanted = Set(tracks.map(TrackPlace.init))
        let places = IndexSet(list.tracks.indices.filter { wanted.contains(TrackPlace(list.tracks[$0])) })
        return places.count == tracks.count ? places : nil
    }
}

/// Una aparición de una canción en su lista, donde puede estar repetida.
struct TrackPlace: Hashable {
    let id: TrackRow.ID
    let occurrence: Int

    init(_ track: TrackRow) { (id, occurrence) = (track.id, track.occurrence) }
}

/// El menú de varias canciones elegidas a la vez: el mismo con el clic derecho, con «…» y en la
/// barra de menús.
struct SelectionMenuItems: View {
    /// En el orden de su lista.
    let tracks: [TrackRow]
    let route: Route
    let root: RootModel
    /// En la barra de menús, donde las órdenes llevan su atajo.
    var hasShortcuts = false

    var body: some View {
        let _ = BodyCount.add("SelectionMenuItems")
        // El de la barra de menús está siempre hecho: así se entera de lo que cambia la biblioteca.
        let _ = root.source.libraryRevision?.value
        MenuSections(groups: MenuCommand.groups(forSeveral: state, showsInfo: hasShortcuts)) { item($0) }.labelStyle(.titleAndIcon)
    }

    private var state: SelectionMenuState {
        var state = SelectionMenuState(tracks: tracks, route: route, source: root.source)
        state.moves = root.moves(of: tracks, in: route)
        return state
    }

    @ViewBuilder private func item(_ command: MenuCommand) -> some View {
        let label = MenuLabel(title: command.title.text, kind: command.kind)
        switch command {
        case .addToPlaylist(let playlists):
            Menu {
                Button(L10n.newPlaylist.text, systemImage: "plus") { root.editing.ask(.newPlaylistWith(tracks, route: route)) }
                if !playlists.isEmpty { Divider() }
                ForEach(playlists) { playlist in
                    Button(playlist.name, systemImage: "music.note.list") { root.source.editLibrary(.addToPlaylist(id: playlist.id), on: tracks, in: route) }
                }
            } label: { label }
        // De varias no hay: sale apagada, para que se sepa que está.
        case .getInfo: InfoMenuItem(target: root.infoTarget, root: root, hasShortcut: true)
        case .removeFromLibrary:
            Button(role: .destructive) { root.perform(command, on: tracks, in: route) } label: { label }
        default:
            Button { root.perform(command, on: tracks, in: route) } label: { label }
        }
    }
}
