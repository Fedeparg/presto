import Foundation
import MusicAPI
import Store

/// Lee las pistas de una playlist y sustituye las guardadas de una vez.
struct PlaylistReader: Sendable {
    /// Dos playlists a la vez en segundo plano por dos páginas de cada una: las cuatro peticiones
    /// simultáneas con las que está medida la API.
    static let concurrentPages = 2

    let library: LibraryStore
    let transport: any LibraryTransport
    let epoch: Int

    /// Devuelve si han cambiado la playlist o sus pistas.
    func refresh(_ id: String, always: Bool) async throws -> Bool {
        // La cabecera trae la carátula, la descripción y las primeras 100 pistas. Quién la firma solo
        // lo dice el catálogo; pedirlo a la vez añade 1 KB.
        guard let head = try await transport.fetch(.libraryPlaylist(id: id, include: ["tracks", "catalog"])).data.first else {
            throw MusicAPIError.http(status: 404, detail: nil)
        }
        let first = try await firstPage(of: id, in: head)
        let before = try library.playlistSyncState(id: id)
        var record = LibraryPlaylistRecord(head)
        // La fecha que cuenta es la de la lista de playlists, que es con la que se compara cada vez.
        // Si alguna vez no coincidiera con la de aquí, la playlist parecería siempre cambiada.
        if let before { record.lastModified = before.lastModified }
        // La dirección de la carátula es distinta en cada petición: se guarda la nueva, por si la otra
        // caduca, pero no cuenta como cambio.
        let old = try library.playlist(id: id)
        let isHeadChanged = old?.name != record.name || old?.description != record.description
            || (record.artwork == nil) != (old?.artwork == nil) || old?.artwork?.backgroundHex != record.artwork?.backgroundHex || old?.curator != record.curator

        if !always, let before, !before.needsTracks, before.serverTrackCount == first.total ?? first.receivedCount {
            let saved = try library.tracks(ofPlaylist: id, limit: first.data.count).map(\.song.id)
            if saved == Self.records(first.data).map(\.id) {
                try await library.write(ifEpoch: epoch) { [record] in try $0.save([record], isWhole: true) }
                return isHeadChanged
            }
        }

        var tracks = try await readTracks(of: id, first: first)
        // Si no salen las cuentas, alguien la está editando ahora mismo: se lee otra vez. Si siguen
        // sin salir, el total de Apple está mal y se guarda lo que hay.
        if tracks.received != tracks.total {
            tracks = try await readTracks(of: id, first: try await transport.fetch(.libraryPlaylistTracks(id: id, limit: LibrarySyncLimits.pageSize)))
        }
        return try await library.write(ifEpoch: epoch) { [record, tracks] in
            // Aquí viene todo: lo que falte es que se ha borrado en otro sitio.
            try $0.save([record], isWhole: true)
            return try $0.replaceTracks(ofPlaylist: id, with: tracks.records, serverTotal: tracks.total, revision: record.lastModified) || isHeadChanged
        }
    }

    /// Las pistas que vienen con la cabecera. Si no vinieran, se piden aparte: ahí un 404 quiere
    /// decir que la playlist está vacía.
    private func firstPage(of id: String, in head: Playlist) async throws -> Page<Resource> {
        if let tracks = head.tracks, !tracks.data.isEmpty || tracks.total == 0 { return tracks }
        do { return try await transport.fetch(.libraryPlaylistTracks(id: id, limit: LibrarySyncLimits.pageSize)) } catch MusicAPIError.http(status: 404, _) {
            return Page(data: [], total: 0)
        }
    }

    private func readTracks(of id: String, first: Page<Resource>) async throws -> (records: [LibrarySongRecord], received: Int, total: Int) {
        var pages = [0: first]
        if let total = first.total {
            let offsets = first.receivedCount == 0 ? [] : Array(stride(from: first.receivedCount, to: total, by: LibrarySyncLimits.pageSize))
            try await forEachConcurrently(offsets, width: Self.concurrentPages) { [transport] offset in
                try await transport.fetch(.libraryPlaylistTracks(id: id, limit: LibrarySyncLimits.pageSize, offset: offset))
            } deliver: { offset, page in pages[offset] = page }
        } else if let next = APIRequest.libraryPlaylistTracks(id: id, limit: LibrarySyncLimits.pageSize).next(after: first) {
            for (index, page) in try await transport.fetchAll(next).enumerated() { pages[index + 1] = page }
        }
        let ordered = pages.sorted { $0.key < $1.key }.map(\.value)
        let received = ordered.reduce(0) { $0 + $1.receivedCount }
        return (ordered.flatMap { Self.records($0.data) }, received, first.total ?? received)
    }

    private static func records(_ resources: [Resource]) -> [LibrarySongRecord] { resources.compactMap(LibrarySongRecord.init(playlistTrack:)) }
}
