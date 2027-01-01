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
            var menu = trackMenu(row, route: route)
            if case .playlist(let id, true) = route, (try? store.playlist(id: id))?.canEdit == true {
                menu.canRemoveFromPlaylist = true
                if let tracks = reorderable(playlist: id), let place = place(of: row, in: tracks) { menu.moves = LibraryMoves(at: place, of: tracks.count) }
            }
            return menu
        case .card(let card):
            if let row = Self.row(card) { return trackMenu(row, card) }
            switch collection(card) {
            case .album(let key):
                let member = try? store.membership(ofAlbum: key), isMember = member != nil
                let canIdentify = key.catalogID != nil || key.id.hasPrefix(MusicID.album)
                return LibraryMenuState(
                    membership: isMember ? .canRemove : key.catalogID != nil ? .canAdd : nil,
                    isFavorite: canIdentify ? (try? store.isFavorite(.album, key)) ?? false : nil,
                    isSuggestedLess: isSuggestedLess(.album, key),
                    // Si no se conocen sus canciones, se piden al elegir a cuál (`needsPage`).
                    playlists: key.catalogID != nil || (try? store.tracks(ofAlbum: key.id))?.isEmpty == false ? choices : nil,
                    pin: pinState(member?.id ?? key.id, prefix: MusicID.album, canPin: isMember)
                )
            case .playlist(let key):
                let saved = try? store.playlist(id: key.id)
                let member = try? store.membership(ofPlaylist: key), isMember = member != nil
                let isOwn = saved?.canEdit == true
                // También si la tarjeta la nombra por su identificador del catálogo.
                let isMine = isOwn || member.flatMap { try? store.playlist(id: $0.id) }?.canEdit == true
                return LibraryMenuState(
                    membership: isMember ? .canRemove : key.catalogID != nil ? .canAdd : nil,
                    isFavorite: key.catalogID != nil || key.id.hasPrefix(MusicID.playlist) ? (try? store.isFavorite(.playlist, key)) ?? false : nil,
                    isSuggestedLess: isMine ? nil : isSuggestedLess(.playlist, key),
                    // A sí misma, no: tampoco si la tarjeta la nombra por su identificador del catálogo.
                    playlists: choices.filter { $0.id != member?.id ?? key.id }, canRename: isOwn, isOwnPlaylist: isOwn, pin: pinState(member?.id ?? key.id, prefix: MusicID.playlist, canPin: isMember)
                )
            // Un artista no se añade a la biblioteca: está si lo está algo suyo.
            case .artist(let key):
                return LibraryMenuState(
                    isFavorite: (try? store.isFavorite(.artist, key)) ?? false,
                    pin: pinState(key.id, prefix: MusicID.artist, canPin: (try? store.albums(ofArtist: key.id))?.isEmpty == false)
                )
            case nil: return nil
            }
        }
    }

    /// `nil` si no está en el catálogo: solo eso se valora.
    private func isSuggestedLess(_ kind: LibraryFavoriteKind, _ key: LibraryItemKey) -> Bool? {
        key.catalogID == nil ? nil : (try? store.isSuggestedLess(kind, key)) ?? false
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
    private func trackMenu(_ row: TrackRow, _ card: MediaCard? = nil, route: Route? = nil) -> LibraryMenuState {
        let song = song(row, content: nil)
        if song.isVideo {
            let (key, isMember) = video(row, card, route: route)
            return LibraryMenuState(
                membership: isMember == true ? .canRemove : isMember == false && key.catalogID != nil ? .canAdd : nil,
                playlists: song.reference != nil ? choices : nil,
                // Uno fijado con otra app se puede desfijar y mover. Fijarlos desde aquí no se ha probado.
                pin: [card?.id ?? row.id, key.libraryID].compactMap(\.self).lazy.compactMap { self.pinState($0, prefix: MusicID.song, canPin: false) }.first
            )
        }
        let member = try? store.membership(ofSong: song.key), isMember = member != nil
        return LibraryMenuState(
            membership: isMember ? .canRemove : song.key.catalogID != nil ? .canAdd : nil,
            isFavorite: song.reference != nil ? (try? store.isFavorite(.song, song.key)) ?? false : nil,
            isSuggestedLess: song.key.catalogID != nil ? (try? store.isSuggestedLess(.song, song.key)) ?? false : nil,
            playlists: song.reference != nil ? choices : nil,
            // Una canción fijada abre su álbum: sin él no se puede enseñar.
            pin: pinState(member?.id ?? row.id, prefix: MusicID.song, canPin: member.flatMap { try? store.song(id: $0.id)?.albumID } != nil)
        )
    }

    /// - Parameters:
    ///   - id: el de biblioteca.
    ///   - prefix: por dónde empieza, si Apple ya se lo ha dado. Sin él no se puede fijar.
    private func pinState(_ id: String, prefix: String, canPin: Bool) -> LibraryPinState? {
        guard id.hasPrefix(prefix), let pinned = pinned() else { return nil }
        if let index = pinned.firstIndex(of: id) { return .pinned(moves: LibraryMoves(at: index, of: pinned.count)) }
        return canPin && pinned.count < PinLimitReached.maximum ? .canPin : nil
    }

    /// Lo que hay que saber para fijar esto. `nil` si no está en la biblioteca.
    private func pinRecord(for target: LibraryTarget) -> LibraryPinRecord? {
        func song(_ row: TrackRow) -> LibraryPinRecord? {
            let key = self.song(row, content: nil).key
            guard let id = (try? store.membership(ofSong: key))?.id, let song = try? store.song(id: id) else { return nil }
            return LibraryPinRecord(id: id, kind: .song, title: song.title, subtitle: song.artist, artwork: song.artwork, albumID: song.albumID)
        }
        switch target {
        case .track(let row, _): return song(row)
        case .card(let card):
            if case .track(let row) = card.playable, card.route == nil { return song(row) }
            switch collection(card) {
            case .album(let key):
                guard let id = (try? store.membership(ofAlbum: key))?.id, let album = try? store.album(id: id) else { return nil }
                return LibraryPinRecord(id: id, kind: .album, title: album.title, subtitle: album.artist, artwork: album.artwork)
            case .playlist(let key):
                guard let id = (try? store.membership(ofPlaylist: key))?.id, let playlist = try? store.playlist(id: id) else { return nil }
                return LibraryPinRecord(id: id, kind: .playlist, title: playlist.name, artwork: playlist.artwork)
            case .artist(let key):
                guard let artist = try? store.artist(id: key.id) else { return nil }
                return LibraryPinRecord(id: artist.id, kind: .artist, title: artist.name, artwork: artist.artwork ?? card.artwork.map(LibraryArtwork.init))
            case nil: return nil
            }
        }
    }

    /// Las órdenes de los fijados son las mismas para todo. Devuelve si era una de ellas.
    private func performPin(_ command: LibraryCommand, on target: LibraryTarget) async -> Bool {
        switch command {
        case .pin:
            if let record = pinRecord(for: target) { await pin(record) }
        case .unpin:
            if let id = pinnedID(target) { await unpin(id: id) }
        case .movePin(let direction):
            guard let id = pinnedID(target), let pinned = pinned(), let index = pinned.firstIndex(of: id) else { break }
            // Detrás del que tiene dos por delante, o del siguiente.
            if direction == .up, index > 0 { await movePin(id: id, after: index > 1 ? pinned[index - 2] : nil) }
            if direction == .down, index < pinned.count - 1 { await movePin(id: id, after: pinned[index + 1]) }
        default: return false
        }
        return true
    }

    /// Con qué identificador está fijado esto.
    private func pinnedID(_ target: LibraryTarget) -> String? {
        guard let pinned = pinned() else { return nil }
        let id: String? = switch target {
        case .track(let row, _): row.id
        case .card(let card): if case .track(let row) = card.playable, card.route == nil { row.id } else { card.id }
        }
        // Lo que se ve en el catálogo puede ser lo mismo con otro identificador.
        return [id, pinRecord(for: target)?.id, videoID(target)].compactMap(\.self).first(where: pinned.contains)
    }

    /// Cómo se llama en la biblioteca, si es un videoclip.
    private func videoID(_ target: LibraryTarget) -> String? {
        switch target {
        case .track(let row, let route): song(row, content: nil).isVideo ? video(row, nil, route: route).key.libraryID : nil
        case .card(let card): Self.row(card).flatMap { $0.isVideo ? video($0, card).key.libraryID : nil }
        }
    }

    /// El puesto de una fila en su playlist. Repetida, el de esa aparición.
    private func place(of row: TrackRow, in tracks: [LibraryPlaylistTrack]) -> Int? {
        tracks.indices.filter { tracks[$0].song.id == row.id }.dropFirst(row.occurrence).first
    }

    /// Lo mismo que `trackMenu` de varias, con una lectura para todas y no varias por canción.
    ///
    /// La barra de menús lo pide con cada cambio de lo elegido. Con 3.000 canciones son 9 ms. En Canciones, que es donde
    /// se eligen tantas, se mira de una vez si están todas en la biblioteca, y entonces solo falta saber cuáles son favoritas.
    func selection(of rows: [TrackRow], in route: Route) -> LibrarySelection {
        var selection = LibrarySelection(), seen: Set<String> = []
        guard isEnabled else { return selection }
        lazy var page = LibraryVideos.Listed(videos.page())
        if route == .librarySongs, let members = try? store.librarySongIDs(), rows.allSatisfy({ members.contains($0.id) }) {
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
        guard let songs = try? store.savedSongs(items), let favorites = try? store.favorites(.song), let less = try? store.suggestedLess(.song) else { return selection }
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
    func perform(_ command: LibraryCommand, on target: LibraryTarget, content: PageContent?) async {
        guard isEnabled, await !performPin(command, on: target) else { return }
        switch target {
        case .track(let row, let route):
            await perform(command, onTrack: row, route: route, content: content)
        case .card(let card):
            if let row = Self.row(card) {
                await perform(command, onTrack: row, card, route: .search, content: nil)
            } else {
                await perform(command, onCard: card, content: content)
            }
        }
    }

    /// Cuántas canciones van juntas a una playlist, en una sola petición.
    static let playlistBatchSize = 100

    /// La misma orden para varias canciones de una página, en su orden. Meterlas en una playlist es una
    /// petición por tanda, como con las canciones de un álbum; lo demás, la orden de siempre para cada una.
    func perform(_ command: LibraryCommand, on rows: [TrackRow], route: Route, content: PageContent?) async {
        func tracks(_ rows: ArraySlice<TrackRow>, _ editor: LibraryEditor) -> [Track] {
            rows.compactMap { row in
                let song = editor.song(row, content: content)
                return song.reference.map { Track(song: song.record, reference: $0) }
            }
        }
        // Las que no se pueden nombrar a Apple no cuentan: ni en el total ni para saber cuál es la última tanda.
        let songs = rows.filter { $0.id.hasPrefix(MusicID.song) || MusicID.catalogNumber($0.id) != nil }
        // Van en orden y se paran en la primera que falle.
        let series = Series(total: songs.count)
        switch command {
        case .createPlaylist(let name) where songs.isEmpty: await createPlaylist(name: name)
        case .addToPlaylist(let id):
            await inBatches(of: Self.playlistBatchSize, songs) { editor, part in
                if !series.isStopped { await editor.addTracks(tracks(part, editor), toPlaylist: id, of: series, isLast: part.endIndex == songs.count) }
            }
        case .createPlaylist(let name):
            // Las que no caben en la primera petición se le meten a la que se acaba de crear. Si no se llega
            // a crear, caen con ella.
            var created: String?
            await inBatches(of: Self.playlistBatchSize, songs) { editor, part in
                guard !series.isStopped else { return }
                if let created {
                    await editor.addTracks(tracks(part, editor), toPlaylist: created, of: series, isLast: part.endIndex == songs.count)
                } else {
                    created = await editor.createPlaylist(name: name, tracks: tracks(part, editor), of: series)
                }
            }
        default:
            await inBatches(rows) { editor, rows in for row in rows { await editor.perform(command, onTrack: row, route: route, content: content) } }
        }
    }

    private func perform(_ command: LibraryCommand, onTrack row: TrackRow, _ card: MediaCard? = nil, route: Route, content: PageContent?) async {
        let song = song(row, content: content)
        let track = song.reference.map { Track(song: song.record, reference: $0) }
        switch command {
        case .addToLibrary where song.isVideo: await addVideo(row, card, route: route)
        case .removeFromLibrary where song.isVideo: await removeVideo(row, card, route: route)
        case .setFavorite where song.isVideo, .suggestLess where song.isVideo: break
        case .addToLibrary: await add(song.record)
        case .removeFromLibrary: await removeSong(song.key)
        case .setFavorite(let value): await setFavorite(.song, song.key, value)
        case .suggestLess(let value): await suggestLess(.song, song.key, value)
        case .addToPlaylist(let id): if let track { await addTracks([track], toPlaylist: id) }
        case .createPlaylist(let name): await createPlaylist(name: name, tracks: track.map { [$0] } ?? [])
        case .removeFromPlaylist:
            if case .playlist(let id, true) = route, let track { await removeTrack(track, fromPlaylist: id) }
        case .moveInPlaylist(let direction):
            guard case .playlist(let id, true) = route, let tracks = reorderable(playlist: id), let place = place(of: row, in: tracks) else { break }
            await moveTracks(at: [place], to: direction == .up ? max(0, place - 1) : min(tracks.count, place + 2), of: tracks.map(\.song.id), inPlaylist: id)
        case .renamePlaylist, .pin, .unpin, .movePin: break
        }
    }

    private func perform(_ command: LibraryCommand, onCard card: MediaCard, content: PageContent?) async {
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
            await add(record, songs: rows.map { song($0, content: content).record })
        case (.album(let key), .removeFromLibrary): await removeAlbum(key)
        case (.album(let key), .setFavorite(let value)): await setFavorite(.album, key, value)
        case (.album(let key), .suggestLess(let value)): await suggestLess(.album, key, value)
        case (.album(let key), .addToPlaylist(let id)): await addTracks(albumTracks(key), toPlaylist: id)
        case (.album(let key), .createPlaylist(let name)): await createPlaylist(name: name, tracks: albumTracks(key))
        case (.playlist(let key), .addToLibrary):
            guard let catalogID = key.catalogID else { return }
            let id = MusicID.local + catalogID
            await add(LibraryPlaylistRecord(
                id: id, name: card.title, curator: card.subtitle, artwork: artwork, dateAdded: Date(), catalogID: catalogID,
                playParameters: LibraryPlayParameters(id: catalogID, kind: "playlist", isLibrary: false, catalogID: catalogID)
            ))
        case (.playlist(let key), .removeFromLibrary): await removePlaylist(key)
        case (.playlist(let key), .setFavorite(let value)): await setFavorite(.playlist, key, value)
        case (.playlist(let key), .suggestLess(let value)): await suggestLess(.playlist, key, value)
        case (.artist(let key), .setFavorite(let value)): await setFavorite(.artist, key, value)
        case (.playlist(let key), .renamePlaylist(let name)): await renamePlaylist(id: key.id, to: name)
        default: break
        }
    }

    /// Para meter esto en una playlist hay que tener antes su página: una playlist, siempre, porque las canciones
    /// guardadas pueden no estar al día; un álbum, si no hay ninguna guardada con ese identificador.
    func needsPage(of card: MediaCard, for command: LibraryCommand) -> Bool {
        switch command {
        case .addToPlaylist, .createPlaylist: break
        default: return false
        }
        switch collection(card) {
        case .playlist: return true
        case .album(let key): return (try? store.tracks(ofAlbum: key.id))?.isEmpty != false
        case .artist, nil: return false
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
