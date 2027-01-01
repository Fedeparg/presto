import Foundation
import LibrarySync
import Metrics
import MusicAPI
import PrestoUI
import Store

// Lo que organiza la barra lateral: los fijados, las carpetas y el orden de las canciones de una playlist. Salen por
// la misma puerta que las demás órdenes y se deshacen igual. Lo que hace cada llamada está en
// `docs/API-SIN-DOCUMENTAR.md`.

extension LibraryEditor {
    func organize(_ command: SidebarCommand) async {
        switch command {
        case .createPlaylist(let name): await createPlaylist(name: name)
        case .createFolder(let name, let parent, let content): await createFolder(name: name, in: parent, containing: content)
        case .renameFolder(let id, let name): await renameFolder(id: id, to: name)
        case .removeFolder(let id): await removeFolder(id: id)
        case .move(let id, let folder): await move(id, toFolder: folder)
        case .movePin(let id, let previous): await movePin(id: id, after: previous)
        }
    }

    // MARK: Fijados

    func pin(_ pin: LibraryPinRecord) async {
        guard isEnabled, let pinned = pinned(), !pinned.contains(pin.id), !pin.id.hasPrefix(MusicID.local) else { return }
        guard pinned.count < PinLimitReached.maximum else { return notify(Strings.text("edit.pinLimit")) }
        await enqueue([.pin(pin)], subject: "pin:\(pin.id)", changes: [.pins], failure: "edit.pin", spoken: .pinChanged(isPinned: true)) { editor in
            try await editor.write(.pin(id: pin.id))
            return nil
        }
    }

    func unpin(id: String) async {
        guard isEnabled, pinned()?.contains(id) == true else { return }
        await enqueue([.unpin(id: id)], subject: "pin:\(id)", changes: [.pins], failure: "edit.unpin", spoken: .pinChanged(isPinned: false)) { editor in
            try await editor.delete(.unpin(id: id)) { try await !editor.pinPositions().contains { $0.id == id } }
            return nil
        }
    }

    /// - Parameter previous: el fijado detrás del cual va, o `nil` para ponerlo el primero.
    func movePin(id: String, after previous: String?) async {
        guard isEnabled, id != previous, let pinned = pinned(), let index = pinned.firstIndex(of: id) else { return }
        // Donde ya está.
        guard previous != (index == 0 ? nil : pinned[index - 1]), previous.map(pinned.contains) != false else { return }
        await enqueue([.movePin(id: id, after: previous)], subject: "pin:\(id)", changes: [.pins], failure: "edit.movePin", spoken: .moved) { editor in
            // Apple no distingue los fijados por su identificador, sino por un código que hay que preguntarle.
            let positions = try await editor.pinPositions()
            let target = previous.flatMap { previous in positions.first { $0.id == previous } }
            // Lo han quitado de los fijados en otro dispositivo.
            guard positions.contains(where: { $0.id == id }), previous == nil || target != nil else { throw Refused(message: Strings.text("edit.pinsChanged")) }
            try await editor.write(.movePin(id: id, after: target))
            return nil
        }
    }

    private func pinPositions() async throws -> [LibraryPinPosition] {
        let request = APIRequest.libraryPinPositions
        do {
            return try await request.decode(transport.data(for: request)).data
        } catch MusicAPIError.http(status: 404, _) {
            // Así contesta Apple con las listas vacías.
            return []
        }
    }

    // MARK: Carpetas

    /// Devuelve el identificador provisional, con el que ya se le pueden meter cosas.
    @discardableResult
    func createFolder(name: String, in parent: String? = nil, containing content: String? = nil) async -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let parent = parent.map(store.canonicalPlaylistID)
        guard isEnabled, !name.isEmpty else { return nil }
        let id = MusicID.local + UUID().uuidString
        await enqueue(
            [.addFolder(id: id, name: name, parent: parent)], subject: Self.subject(folder: id), needs: Set(parent.map { [Self.subject(folder: $0)] } ?? []), creates: true,
            changes: [.playlists], failure: "edit.createFolder", spoken: .folderCreated(name)
        ) { editor in
            let request = APIWriteRequest.createPlaylistFolder(name: name, inFolder: try parent.map(editor.existingPlaylist))
            let data = try await editor.write(request)
            guard let real = (try? request.decode(data))?.data.first?.id else { throw CreatedWithoutID() }
            try await editor.store.renameEditedPlaylist(from: id, to: real)
            editor.changed([.playlists])
            return nil
        }
        if let content { await move(content, toFolder: id) }
        return id
    }

    private static func subject(folder id: String) -> String { "folder:\(id)" }

    func renameFolder(id: String, to name: String) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEnabled, !name.isEmpty, let folder = try? store.sidebarPlace(id: id), folder.isFolder, folder.name != name else { return }
        await enqueue([.renameFolder(id: folder.id, name: name)], subject: Self.subject(folder: folder.id), changes: [.playlists], failure: "edit.renameFolder", spoken: .folderRenamed(name)) { editor in
            try await editor.write(.renameFolder(id: try editor.existingPlaylist(folder.id), name: name))
            return nil
        }
    }

    /// Mete una playlist o una carpeta en otra, o la saca de todas. Va al final.
    func move(_ id: String, toFolder folder: String?) async {
        let folder = folder.map(store.canonicalPlaylistID)
        guard isEnabled, let item = try? store.sidebarPlace(id: id), item.folder != folder else { return }
        if let folder, (try? store.sidebarPlace(id: folder))?.isFolder != true { return }
        // Dentro de sí misma no cabe.
        if let folder, item.isFolder, (try? store.isFolder(folder, inside: item.id)) != false { return }
        await enqueue(
            [item.isFolder ? .moveFolder(id: item.id, folder: folder) : .movePlaylist(id: item.id, folder: folder)],
            subject: item.isFolder ? Self.subject(folder: item.id) : "playlist:\(item.id)", needs: Set(folder.map { [Self.subject(folder: $0)] } ?? []),
            changes: [.playlists], failure: item.isFolder ? "edit.moveFolder" : "edit.movePlaylist", spoken: .moved
        ) { editor in
            let real = try editor.existingPlaylist(item.id), target = try folder.map(editor.existingPlaylist) ?? PlaylistFolder.rootID
            try await editor.write(item.isFolder ? .moveFolder(id: real, toFolder: target) : .movePlaylist(id: real, toFolder: target))
            return nil
        }
    }

    /// Borra una carpeta vacía. Con algo dentro Apple lo borraría también, así que no se le pide nunca: se mira
    /// aquí y, antes de enviarlo, en su cuenta.
    func removeFolder(id: String) async {
        guard isEnabled, let folder = try? store.sidebarPlace(id: id), folder.isFolder else { return }
        guard (try? store.isFolderEmpty(id: folder.id)) == true else { return notify(Strings.text("edit.folderNotEmpty")) }
        await enqueue([.removeFolder(id: folder.id)], subject: Self.subject(folder: folder.id), changes: [.playlists], failure: "edit.removeFolder", spoken: .folderDeleted) { editor in
            let real = try editor.existingPlaylist(folder.id)
            try await editor.checkEmpty(folder: real)
            try await editor.delete(.removeFolder(id: real)) { try await editor.isGone(.folderPresence(id: real)) }
            return nil
        }
    }

    /// Lo que se acaba de sacar sigue saliendo dentro unos segundos: se prueba más tarde, hasta que Apple también la
    /// dé por vacía. Si lo que hay no se ha movido desde aquí, lo ha puesto otro dispositivo, y no se borra.
    private func checkEmpty(folder: String) async throws {
        let content = try await children(ofFolder: folder)
        if content?.isEmpty == true { return }
        let message = Strings.text("edit.folderNotEmptyAtApple")
        guard let content, content.allSatisfy({ store.hasJustLeft(playlistOrFolder: $0) && (try? store.sidebarPlace(id: $0))?.folder != folder }) else {
            // Hay algo de otro sitio, o que no se ha entendido.
            library.syncSoon()
            throw Refused(message: message)
        }
        throw TryLater(message: message, isBehindAnother: content.contains { isPending(Self.subject(folder: $0)) })
    }

    /// Lo que Apple tiene dentro de una carpeta. `nil` si hay algo que no se entiende.
    private func children(ofFolder id: String) async throws -> [String]? {
        let request = APIRequest.libraryPlaylistFolderChildren(id: id, limit: 100)
        do {
            let page = try await request.decode(transport.data(for: request))
            return page.droppedCount > 0 || (page.data.isEmpty && (page.total ?? 0) > 0) ? nil : page.data.map(\.id)
        } catch MusicAPIError.http(status: 404, _) {
            // Así dice Apple que está vacía.
            return []
        }
    }

    // MARK: Orden de las canciones

    /// Reordenar es enviar la lista entera: solo con las playlists que caben en una petición, que es lo que se
    /// puede comprobar antes y después.
    static let maximumReorder = 100

    /// Una pista tal como la tiene Apple.
    struct AppleTrack: Hashable {
        var reference: TrackReference
        /// Qué canción es, como en la base local.
        var identity: String
        var title: String

        /// De las que se sabe que Apple guarda al recibir la lista entera: ni `a.<número>` ni un vídeo.
        var isLibrarySong: Bool { reference.type == .librarySongs && reference.id.hasPrefix(MusicID.song) }
    }

    /// Un orden que ha tenido una playlist por una orden de aquí.
    struct RecentOrder {
        var playlist: String
        var tracks: [String]
        var date: Date
    }

    /// Las canciones de una playlist, si se puede cambiar su orden. Tienen que estar todas en la biblioteca: no se ha
    /// probado que Apple guarde las demás, ni los vídeos, al recibir la lista entera, y las que no guardara se perderían.
    func reorderable(playlist id: String) -> [LibraryPlaylistTrack]? {
        guard isEnabled, let playlist = try? store.playlist(id: id), playlist.canEdit, let count = playlist.trackCount, (2...Self.maximumReorder).contains(count),
              let tracks = try? store.tracks(ofPlaylist: playlist.id), tracks.count == count,
              tracks.allSatisfy({ $0.song.id.hasPrefix(MusicID.song) && $0.song.playParameters?.kind != "musicVideo" }) else { return nil }
        return tracks
    }

    /// Lleva unas canciones a otro sitio de su playlist.
    /// - Parameters:
    ///   - places: sus puestos, empezando por 0.
    ///   - destination: el puesto, contando todas, delante del cual van. El total: al final.
    ///   - shown: las canciones de la lista de la que son esos puestos. La sincronización puede haber guardado otro orden
    ///     que aún no se ha pintado, y en ese puesto habría otra canción. Se comparan todas y no solo las que se mueven:
    ///     así valen las repetidas. Si detrás hay más, los puestos siguen siendo los mismos.
    func moveTracks(at places: IndexSet, to destination: Int, of shown: [String], inPlaylist id: String) async {
        guard let tracks = reorderable(playlist: id), let last = places.last, last < shown.count, (0...shown.count).contains(destination) else { return }
        let id = store.canonicalPlaylistID(id)
        guard tracks.map(\.song.id).starts(with: shown) else {
            notify(Strings.text("edit.playlistChanged"))
            // Las páginas abiertas la vuelven a leer ya.
            return changed([.playlist(id: id)])
        }
        let old = tracks.map(\.song.trackIdentity)
        let moved = places.map { old[$0] }
        var wanted = old.enumerated().filter { !places.contains($0.offset) }.map(\.element)
        wanted.insert(contentsOf: moved, at: destination - places.count { $0 < destination })
        guard wanted != old else { return }
        // Al pedirlo y no al enviarlo: si esta orden falla, la siguiente aún encuentra en Apple el de antes.
        remember([old, wanted], ofPlaylist: id)
        await enqueue([.orderTracks(playlist: id, wanted)], subject: "playlist:\(id)", changes: [.playlist(id: id)], failure: "edit.moveTracks", spoken: .moved) { [wanted] editor in
            try await editor.sendOrder(wanted, from: old, ofPlaylist: try editor.existingPlaylist(id))
            return nil
        }
    }

    /// Lo que se envía sustituye a toda la lista: una canción que faltara se perdería. Por eso son las mismas que
    /// acaba de dar Apple, todas y en otro orden, y después se mira que sigan ahí.
    ///
    /// - Parameter old: el orden que se veía al pedirlo. Si Apple tiene otro, lo han cambiado en otro dispositivo y
    ///   enviar el de aquí lo borraría.
    private func sendOrder(_ wanted: [String], from old: [String], ofPlaylist id: String) async throws {
        let current = try await appleTracks(ofPlaylist: id)
        var known = Dictionary(grouping: current ?? [], by: \.identity).mapValues { Array($0.reversed()) }
        let ordered = wanted.compactMap { known[$0]?.popLast() }
        guard let current, ordered.count == wanted.count, ordered.count == current.count, ordered.allSatisfy(\.isLibrarySong) else {
            // La han cambiado en otro dispositivo, o hay algo que no se entiende o que se podría perder: se trae como esté.
            refresh(playlist: id)
            throw Refused(message: Strings.text("edit.playlistChanged"))
        }
        let order = current.map(\.identity)
        guard order == old || order == wanted || isRecent(order, ofPlaylist: id) else {
            forgetOrder(ofPlaylist: id)
            throw Refused(message: Strings.text("edit.playlistChanged"))
        }
        // Se envía aunque Apple ya la enseñe así: al devolver una canción a su sitio puede no haberse enterado aún de
        // que se movió.
        do {
            try await write(.replaceTracks(ofPlaylist: id, ordered.map(\.reference)))
        } catch let failure as Unconfirmed {
            // Puede haberlo hecho, aunque diga que no. Si ya estaba así, verlo igual no dice nada.
            if failure.wasAnswered, ordered != current, (try? await appleTracks(ofPlaylist: id)) == ordered { return refresh(playlist: id) }
            await restore(ordered, inPlaylist: id)
            throw failure
        }
        await restore(ordered, inPlaylist: id)
        refresh(playlist: id)
    }

    /// Si en la lista de Apple falta alguna de estas, la vuelve a poner. Se mira dos veces: una lista a medio
    /// guardar parecería haberlas perdido, y saldrían repetidas.
    private func restore(_ tracks: [AppleTrack], inPlaylist id: String) async {
        func missing() async throws -> [AppleTrack] {
            // Si no se entiende, no se sabe si falta algo.
            guard var present = try await appleTracks(ofPlaylist: id)?.reduce(into: [String: Int](), { $0[$1.identity, default: 0] += 1 }) else { return [] }
            return tracks.filter { track in
                guard let count = present[track.identity], count > 0 else { return true }
                present[track.identity] = count - 1
                return false
            }
        }
        guard let lost = try? await missing(), !lost.isEmpty else { return }
        try? await sleep(patience.first ?? .zero)
        guard let stillLost = try? await missing(), !stillLost.isEmpty else { return }
        Metrics.event("library.edit", "restored \(stillLost.count)")
        let isRestored = (try? await write(.addTracks(toPlaylist: id, stillLost.map(\.reference)))) != nil
        refresh(playlist: id)
        notify(isRestored ? Strings.text("edit.tracksRestored") : "\(Strings.text("edit.tracksLost")) \(stillLost.map(\.title).formatted(.list(type: .and)))")
    }

    private func remember(_ orders: [[String]], ofPlaylist id: String) {
        recentOrders.removeAll { !isRecent($0) }
        recentOrders += orders.map { RecentOrder(playlist: id, tracks: $0, date: now()) }
    }

    /// Lo mismo que el diario sigue imponiendo un cambio ya aceptado.
    private func isRecent(_ order: RecentOrder) -> Bool { now().timeIntervalSince(order.date) < LibraryStore.confirmedEditLifetime }

    /// Apple tarda segundos en enseñar lo que acaba de guardar: mientras tanto da un orden de antes, que también es de
    /// aquí. No se distingue de que alguien haya vuelto a poner justo ese en otro dispositivo.
    private func isRecent(_ order: [String], ofPlaylist id: String) -> Bool {
        recentOrders.contains { $0.tracks == order && isRecent($0) && store.canonicalPlaylistID($0.playlist) == id }
    }

    /// Manda el orden de otro dispositivo. Sin quitar del diario los aceptados se seguiría viendo el de aquí, y mover
    /// volvería a fallar.
    private func forgetOrder(ofPlaylist id: String) {
        recentOrders.removeAll { store.canonicalPlaylistID($0.playlist) == id }
        Task {
            guard (try? await library.refreshPlaylist(id: id)) != nil, (try? await store.forgetConfirmedOrders(ofPlaylist: id)) == true else { return }
            changed([.playlist(id: id)])
        }
    }

    private func refresh(playlist id: String) {
        Task { [library] in try? await library.refreshPlaylist(id: id) }
    }

    /// Las pistas de una playlist en la cuenta. `nil` si no se conocen todas y cada una.
    func appleTracks(ofPlaylist id: String) async throws -> [AppleTrack]? {
        var resources: [Resource] = [], total: Int?
        while true {
            let request = APIRequest.libraryPlaylistTracks(id: id, limit: 100, offset: resources.isEmpty ? nil : resources.count)
            let page: Page<Resource>
            do {
                page = try await request.decode(transport.data(for: request))
            } catch MusicAPIError.http(status: 404, _) where resources.isEmpty {
                return []
            }
            guard page.droppedCount == 0 else { return nil }
            resources += page.data
            total = page.total ?? total
            if page.next == nil || page.data.isEmpty { break }
        }
        let tracks = resources.compactMap { resource -> AppleTrack? in
            guard let song = LibrarySongRecord(playlistTrack: resource), let type = TrackReference.Kind(rawValue: resource.type.rawValue) else { return nil }
            return AppleTrack(reference: TrackReference(id: resource.id, type: type), identity: LibraryItemKey.trackIdentity(id: song.id, catalogID: song.catalogID), title: song.title)
        }
        return tracks.count == resources.count && (total ?? tracks.count) == tracks.count ? tracks : nil
    }
}

extension LibrarySong {
    var trackIdentity: String { LibraryItemKey.trackIdentity(id: id, catalogID: catalogID) }
}
