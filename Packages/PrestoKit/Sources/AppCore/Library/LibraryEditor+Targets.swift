import Foundation
import MusicAPI
import PrestoUI
import Store

extension LibraryArtwork {
    convenience init(_ artwork: ArtworkSpec) {
        self.init(urlTemplate: artwork.urlTemplate, width: artwork.width, height: artwork.height, backgroundHex: artwork.backgroundHex)
    }
}

/// De una fila o una tarjeta a las órdenes de `LibraryEditor`.
extension LibraryEditor {
    /// Lo que se sabe de la canción de una fila.
    private func song(_ row: TrackRow, content: PageContent?) -> (key: LibraryItemKey, record: LibrarySongRecord, reference: TrackReference?, isVideo: Bool) {
        let catalogID = row.id.hasPrefix(MusicID.song) ? try? store.catalogID(ofSong: row.id) : MusicID.catalogNumber(row.id)
        let saved = try? store.song(id: row.id)
        // De lo que no está guardado solo lo sabe la fila.
        let isVideo = row.isVideo || saved?.playParameters?.kind == "musicVideo"
        // En la página de un álbum las filas no llevan carátula ni álbum: son los de la cabecera.
        var header: DetailHeader?
        if case .detail(let detail, _, _) = content { header = detail }
        let artwork = (row.artwork ?? header?.artwork).map(LibraryArtwork.init)
        // Lo que aún no está en la biblioteca se guarda como `a.<catálogo>`, igual que hace Apple
        // con las pistas de playlist.
        let id = row.id.hasPrefix(MusicID.song) || catalogID == nil ? row.id : MusicID.playlistTrack + catalogID!
        let record = LibrarySongRecord(
            id: id, title: row.title, artist: row.artist, album: row.album ?? header?.title, artwork: artwork, isExplicit: row.isExplicit,
            trackNumber: row.number, durationInMillis: row.durationMs, catalogID: catalogID,
            playParameters: row.isPlayable ? LibraryPlayParameters(id: catalogID ?? row.id, kind: isVideo ? "musicVideo" : "song", isLibrary: catalogID == nil, catalogID: catalogID) : nil
        )
        let reference: TrackReference? = if row.id.hasPrefix(MusicID.song) {
            TrackReference(id: row.id, type: isVideo ? .libraryMusicVideos : .librarySongs)
        } else {
            catalogID.map { TrackReference(id: $0, type: isVideo ? .musicVideos : .songs) }
        }
        return (LibraryItemKey(id: row.id, catalogID: catalogID), record, reference, isVideo)
    }

    /// Álbum, playlist o artista de una tarjeta, con sus dos identificadores.
    private enum Collection {
        case artist(LibraryItemKey)
        case album(LibraryItemKey)
        case playlist(LibraryItemKey)
    }

    private func collection(_ card: MediaCard) -> Collection? {
        switch card.route {
        case .album(let id, let isLibrary):
            let saved = isLibrary ? try? store.membership(ofAlbum: .init(id: id)) : nil
            return .album(LibraryItemKey(id: id, catalogID: isLibrary ? saved?.catalogID : id))
        case .playlist(let id, let isLibrary):
            let id = isLibrary ? store.canonicalPlaylistID(id) : id
            let saved = isLibrary ? try? store.membership(ofPlaylist: .init(id: id)) : nil
            return .playlist(LibraryItemKey(id: id, catalogID: isLibrary ? saved?.catalogID : id))
        case .artist(let id, let isLibrary):
            // Solo los del catálogo se pueden marcar.
            guard let catalogID = isLibrary ? try? store.artist(id: id)?.catalogID : id else { return nil }
            return .artist(LibraryItemKey(id: id, catalogID: catalogID))
        default:
            return nil
        }
    }

    private var choices: [LibraryPlaylistChoice] {
        ((try? store.editablePlaylists()) ?? []).map { LibraryPlaylistChoice(id: $0.id, name: $0.name) }
    }

    // MARK: Menú

    func menu(for target: LibraryTarget) -> LibraryMenuState? {
        guard isEnabled else { return nil }
        switch target {
        case .track(let row, let route):
            var menu = trackMenu(row)
            if case .playlist(let id, true) = route, (try? store.playlist(id: id))?.canEdit == true { menu.canRemoveFromPlaylist = true }
            return menu
        case .card(let card):
            if let row = Self.row(card) { return trackMenu(row, card) }
            switch collection(card) {
            case .album(let key):
                let isMember = (try? store.membership(ofAlbum: key)) != nil
                let canIdentify = key.catalogID != nil || key.id.hasPrefix(MusicID.album)
                return LibraryMenuState(
                    membership: isMember ? .canRemove : key.catalogID != nil ? .canAdd : nil,
                    isFavorite: canIdentify ? (try? store.isFavorite(.album, key)) ?? false : nil,
                    // Solo de los álbumes cuyas canciones se conocen.
                    playlists: (try? store.tracks(ofAlbum: key.id))?.isEmpty == false ? choices : nil
                )
            case .playlist(let key):
                let saved = try? store.playlist(id: key.id)
                let isMember = (try? store.membership(ofPlaylist: key)) != nil
                let isOwn = saved?.canEdit == true
                return LibraryMenuState(
                    membership: isMember ? .canRemove : key.catalogID != nil ? .canAdd : nil,
                    isFavorite: key.catalogID != nil || key.id.hasPrefix(MusicID.playlist) ? (try? store.isFavorite(.playlist, key)) ?? false : nil,
                    canRename: isOwn, isOwnPlaylist: isOwn
                )
            // Un artista no se añade a la biblioteca: está si lo está algo suyo.
            case .artist(let key): return LibraryMenuState(isFavorite: (try? store.isFavorite(.artist, key)) ?? false)
            case nil: return nil
            }
        }
    }

    /// La canción o el videoclip de una tarjeta que no lleva a ninguna página.
    private static func row(_ card: MediaCard) -> TrackRow? {
        guard card.route == nil else { return nil }
        switch card.playable {
        case .track(let row): return row
        case .video(let item):
            return TrackRow(id: item.catalogID ?? item.id, title: item.title, artist: item.artist, artwork: card.artwork, isExplicit: card.isExplicit, isVideo: true)
        default: return nil
        }
    }

    /// Los videoclips no se marcan: ni como favoritos ni con «Sugerir menos».
    private func trackMenu(_ row: TrackRow, _ card: MediaCard? = nil) -> LibraryMenuState {
        let song = song(row, content: nil)
        if song.isVideo {
            let (key, isMember) = video(row, card)
            return LibraryMenuState(membership: isMember == true ? .canRemove : isMember == false && key.catalogID != nil ? .canAdd : nil, playlists: song.reference != nil ? choices : nil)
        }
        let isMember = (try? store.membership(ofSong: song.key)) != nil
        return LibraryMenuState(
            membership: isMember ? .canRemove : song.key.catalogID != nil ? .canAdd : nil,
            isFavorite: song.reference != nil ? (try? store.isFavorite(.song, song.key)) ?? false : nil,
            isSuggestedLess: song.key.catalogID != nil ? (try? store.isSuggestedLess(song.key)) ?? false : nil,
            playlists: song.reference != nil ? choices : nil
        )
    }

    /// Lo mismo que `trackMenu` de varias, con una lectura para todas y no varias por canción.
    ///
    /// La barra de menús lo pide con cada cambio de lo elegido. Con 3.000 canciones son 9 ms, y en una lista que
    /// ya es de la biblioteca, donde solo falta saber cuáles son favoritas, menos de uno.
    func selection(of rows: [TrackRow], in route: Route) -> LibrarySelection {
        var selection = LibrarySelection(), seen: Set<String> = []
        guard isEnabled else { return selection }
        lazy var page = LibraryVideos.Listed(videos.page())
        if route.listsLibrarySongs {
            guard let favorites = try? store.favoriteSongIDs(), let less = try? store.suggestedLessSongIDs() else { return selection }
            let songs = rows.filter { !$0.isVideo }
            selection.removable = songs.count == rows.count ? rows : rows.filter { !$0.isVideo || videos.status(of: VideoKey($0), isKnown: true, page: page).isMember == true }
            selection.hasFavorite = songs.contains { favorites.contains($0.id) }
            selection.canFavorite = songs.contains { !favorites.contains($0.id) }
            selection.hasSuggestedLess = songs.contains { less.contains($0.id) }
            selection.canSuggestLess = songs.contains { !less.contains($0.id) }
            return selection
        }
        let items = rows.map { LibraryItemKey(id: $0.id, catalogID: MusicID.catalogNumber($0.id)) }
        guard let songs = try? store.savedSongs(items), let favorites = try? store.favorites(.song), let less = try? store.suggestedLess() else { return selection }
        for (row, song) in zip(rows, songs) {
            if row.isVideo || song.isVideo {
                var key = VideoKey(row)
                key.catalogID = song.catalogID
                let isMember: Bool?
                (key, isMember) = videos.status(of: key, isKnown: song.memberID != nil, page: page)
                if isMember == true {
                    if seen.insert(key.libraryID ?? row.id).inserted { selection.removable.append(row) }
                } else if isMember == false, key.catalogID != nil {
                    selection.canAdd = true
                }
                continue
            }
            if let member = song.memberID {
                if seen.insert(member).inserted { selection.removable.append(row) }
            } else if song.catalogID != nil {
                selection.canAdd = true
            }
            if favorites.contains(song.catalogID ?? row.id) { selection.hasFavorite = true } else if song.catalogID != nil || row.id.hasPrefix(MusicID.song) { selection.canFavorite = true }
            if let catalogID = song.catalogID {
                if less.contains(catalogID) { selection.hasSuggestedLess = true } else { selection.canSuggestLess = true }
            }
        }
        return selection
    }

    // MARK: Órdenes

    /// - Parameter content: la página de la que sale la fila, o la de la tarjeta, si está montada.
    func perform(_ command: LibraryCommand, on target: LibraryTarget, content: PageContent?) {
        guard isEnabled else { return }
        switch target {
        case .track(let row, let route):
            perform(command, onTrack: row, route: route, content: content)
        case .card(let card):
            if let row = Self.row(card) {
                perform(command, onTrack: row, card, route: .search, content: nil)
            } else {
                perform(command, onCard: card, content: content)
            }
        }
    }

    /// Cuántas canciones van juntas a una playlist, en una sola petición.
    static let playlistBatchSize = 100

    /// La misma orden para varias canciones de una página, en su orden. Meterlas en una playlist es una
    /// petición por tanda, como con las canciones de un álbum; lo demás, la orden de siempre para cada una.
    func perform(_ command: LibraryCommand, on rows: [TrackRow], route: Route, content: PageContent?) {
        func tracks(_ rows: ArraySlice<TrackRow>, _ editor: LibraryEditor) -> [Track] {
            rows.compactMap { row in
                let song = editor.song(row, content: content)
                return song.reference.map { Track(song: song.record, reference: $0) }
            }
        }
        switch command {
        case .addToPlaylist(let id):
            inBatches(of: Self.playlistBatchSize, rows) { $0.addTracks(tracks($1, $0), toPlaylist: id) }
        case .createPlaylist(let name):
            // Las que no caben en la primera petición se le meten a la que se acaba de crear. Si no se llega
            // a crear, caen con ella.
            var created: String?
            inBatches(of: Self.playlistBatchSize, rows) { editor, rows in
                if let created { editor.addTracks(tracks(rows, editor), toPlaylist: created) } else { created = editor.createPlaylist(name: name, tracks: tracks(rows, editor)) }
            }
        default:
            inBatches(rows) { editor, rows in for row in rows { editor.perform(command, onTrack: row, route: route, content: content) } }
        }
    }

    private func perform(_ command: LibraryCommand, onTrack row: TrackRow, _ card: MediaCard? = nil, route: Route, content: PageContent?) {
        let song = song(row, content: content)
        let track = song.reference.map { Track(song: song.record, reference: $0) }
        switch command {
        case .addToLibrary where song.isVideo: addVideo(row, card)
        case .removeFromLibrary where song.isVideo: removeVideo(row, card)
        case .setFavorite where song.isVideo, .suggestLess where song.isVideo: break
        case .addToLibrary: add(song.record)
        case .removeFromLibrary: removeSong(song.key)
        case .setFavorite(let value): setFavorite(.song, song.key, value)
        case .suggestLess(let value): suggestLess(song.key, value)
        case .addToPlaylist(let id): track.map { addTracks([$0], toPlaylist: id) }
        case .createPlaylist(let name): createPlaylist(name: name, tracks: track.map { [$0] } ?? [])
        case .removeFromPlaylist:
            if case .playlist(let id, true) = route, let track { removeTrack(track, fromPlaylist: id) }
        case .renamePlaylist: break
        }
    }

    private func perform(_ command: LibraryCommand, onCard card: MediaCard, content: PageContent?) {
        guard let collection = collection(card) else { return }
        let artwork = card.artwork.map(LibraryArtwork.init)
        switch (collection, command) {
        case (.album(let key), .addToLibrary):
            guard let catalogID = key.catalogID else { return }
            var rows: [TrackRow] = []
            if case .detail(_, let tracks, _) = content { rows = tracks }
            let id = MusicID.local + catalogID
            let record = LibraryAlbumRecord(
                id: id, title: card.title, artist: card.subtitle ?? "", artwork: artwork, isExplicit: card.isExplicit, dateAdded: Date(),
                catalogID: catalogID, playParameters: LibraryPlayParameters(id: catalogID, kind: "album", isLibrary: false, catalogID: catalogID)
            )
            add(record, songs: rows.map { song($0, content: content).record })
        case (.album(let key), .removeFromLibrary): removeAlbum(key)
        case (.album(let key), .setFavorite(let value)): setFavorite(.album, key, value)
        case (.album(let key), .addToPlaylist(let id)): addTracks(albumTracks(key), toPlaylist: id)
        case (.album(let key), .createPlaylist(let name)): createPlaylist(name: name, tracks: albumTracks(key))
        case (.playlist(let key), .addToLibrary):
            guard let catalogID = key.catalogID else { return }
            let id = MusicID.local + catalogID
            add(LibraryPlaylistRecord(
                id: id, name: card.title, curator: card.subtitle, artwork: artwork, dateAdded: Date(), catalogID: catalogID,
                playParameters: LibraryPlayParameters(id: catalogID, kind: "playlist", isLibrary: false, catalogID: catalogID)
            ))
        case (.playlist(let key), .removeFromLibrary): removePlaylist(key)
        case (.playlist(let key), .setFavorite(let value)): setFavorite(.playlist, key, value)
        case (.artist(let key), .setFavorite(let value)): setFavorite(.artist, key, value)
        case (.playlist(let key), .renamePlaylist(let name)): renamePlaylist(id: key.id, to: name)
        default: break
        }
    }

    /// Las canciones guardadas de un álbum, para meterlas en una playlist.
    private func albumTracks(_ key: LibraryItemKey) -> [Track] {
        ((try? store.tracks(ofAlbum: key.id)) ?? []).compactMap { saved in
            let song = song(LibraryMapper.track(saved, showsArtwork: true, showsNumber: true), content: nil)
            return song.reference.map { Track(song: song.record, reference: $0) }
        }
    }
}
