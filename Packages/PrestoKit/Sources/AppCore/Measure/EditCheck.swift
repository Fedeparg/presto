// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import AppKit
import Foundation
import Metrics
import MusicAPI
import PrestoUI
import Store

/// Prueba de la edición de la biblioteca contra la cuenta de verdad, dentro de la app real.
/// La lanza `Scripts/edit-check.sh` con `PRESTO_EDIT_CHECK=/ruta.json` y la edición activada.
///
/// Solo crea cosas de prueba y las quita después:
/// - guarda antes los identificadores de todas las canciones, álbumes y playlists de la cuenta;
/// - nunca quita nada que estuviera en esa lista;
/// - al acabar vuelve a pedirlos y los compara; lo que sobre y sea de la prueba, lo borra.
///
/// Lo que no se puede dejar exactamente como estaba solo se prueba con `PRESTO_EDIT_CHECK_LASTING=1`: marcar
/// una favorita cambia para siempre la fecha de la playlist de favoritas, y añadir una canción suelta de
/// fuera de la biblioteca puede dejar su álbum vacío al quitarla.
///
/// Las órdenes salen por el mismo camino que los menús (`LivePageSource.editLibrary`). El informe
/// no guarda nombres ni identificadores de la cuenta. Junto a él deja un `.state.json` con lo que
/// ha tocado; con `PRESTO_EDIT_CHECK_RESUME=/ruta.state.json` solo limpia y compara.
@MainActor
enum EditCheck {
    struct Report: Codable {
        struct Step: Codable {
            var name: String
            var ok = false
            var detail = ""
            /// Lo que tarda el cambio en la base local, que es lo que espera la pantalla.
            var localMs: Double?
            /// De dar la orden a que Apple contesta.
            var sendMs: Double?
            /// Lo que tarda después una lectura en enseñar el cambio.
            var settleMs: Double?
            /// Escrituras enviadas, sin identificadores.
            var requests: [String] = []
            /// Avisos que habría visto el usuario.
            var notices: [String] = []
        }

        struct Counts: Codable, Equatable {
            var songs = 0
            var albums = 0
            var playlists = 0
        }

        var steps: [Step] = []
        /// Lo que se ha aprendido de cómo se porta Apple.
        var findings: [String] = []
        var before: Counts?
        var after: Counts?
        var localBefore: Counts?
        var localAfter: Counts?
        /// La cuenta ha quedado como estaba.
        var restored: Bool?
        var leftovers: [String] = []
        var cleanup: [String] = []
        var screenLocked = false
        var notes: [String] = []
    }

    /// Identificadores de lo que hay en la cuenta.
    struct Snapshot: Codable {
        /// Canción de la biblioteca → su número de catálogo (vacío si no tiene).
        var songs: [String: String] = [:]
        var albums: [String: String] = [:]
        /// Playlist → fecha de su último cambio.
        var playlists: [String: String] = [:]

        var counts: Report.Counts { .init(songs: songs.count, albums: albums.count, playlists: playlists.count) }
    }

    /// Lo que ha tocado la prueba. Se guarda en disco tras cada paso, para poder limpiar aunque
    /// la app se cierre a medias.
    struct State: Codable {
        var before = Snapshot()
        /// Trozo único que llevan los nombres de las playlists de prueba.
        var token = ""
        /// Números de catálogo de lo que la prueba ha podido añadir.
        var songs: Set<String> = []
        var albums: Set<String> = []
        var playlists: Set<String> = []
        var favorites: Set<String> = []
    }

    private struct Loose: Decodable, Sendable {}

    private struct Failure: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    private struct RemoteTrack {
        var id: String
        var type: String
        var catalogID: String?
    }

    private static var report = Report()
    private static var state = State()
    private static var output = URL(fileURLWithPath: "/dev/null")
    private static var client: MusicAPIClient!
    private static var notices: [String] = []
    private static var playlistID: String?
    private static var lastModified: String?
    private static var addedID: String?
    private static var isResuming = false
    /// Probar también lo que puede dejar huella en la cuenta.
    private static let isLasting = ProcessInfo.processInfo.environment["PRESTO_EDIT_CHECK_LASTING"] == "1"
    /// Playlists cuya fecha de cambio se sabe que la prueba mueve sin remedio.
    private static var expectedDates: Set<String> = []

    private static var environment: AppEnvironment { .shared }
    private static var pages: LivePageSource { environment.pages }
    private static var store: LibraryStore { environment.library.store }

    // MARK: Guion

    static func run(output: URL) async -> Never {
        self.output = output
        report.screenLocked = PrestoAppDelegate.isScreenLocked
        // Por si algo se queda colgado. La limpieza se puede repetir aparte con el `.state.json`.
        Task.detached {
            try? await Task.sleep(for: .seconds(900))
            exit(3)
        }
        guard let editor = pages.editor, editor.isEnabled else {
            report.notes.append("La edición está apagada: hace falta \(LibraryEditor.environmentKey)=1.")
            finish(code: 1)
        }
        do {
            client = try await environment.access.ready().client
        } catch {
            report.notes.append("Sin acceso a la API: \(describe(error))")
            finish(code: 1)
        }
        let stream = pages.libraryNotices()
        Task { for await notice in stream where !notice.isSpokenOnly { notices.append(notice.message) } }

        if let resume = ProcessInfo.processInfo.environment["PRESTO_EDIT_CHECK_RESUME"], !resume.isEmpty {
            guard let saved = try? JSONDecoder().decode(State.self, from: Data(contentsOf: URL(fileURLWithPath: resume))) else {
                report.notes.append("No se puede leer el estado guardado.")
                finish(code: 1)
            }
            state = saved
            isResuming = true
            report.before = state.before.counts
            report.notes.append("Solo limpieza, a partir de un estado guardado.")
            if ProcessInfo.processInfo.environment["PRESTO_EDIT_CHECK_REPAIR"] == "1" { await repairEmptyAlbums() }
            await restore()
            finish(code: report.restored == true ? 0 : 1)
        }

        // Antes de escribir nada: la biblioteca local al día y la lista de lo que hay en la cuenta.
        guard await waitForSync(timeout: .seconds(240)) else {
            report.notes.append("La sincronización inicial no ha terminado: no se ha escrito nada.")
            finish(code: 1)
        }
        do {
            state.before = try await snapshot().0
        } catch {
            report.notes.append("No se ha podido leer la cuenta antes de empezar: \(describe(error)). No se ha escrito nada.")
            finish(code: 1)
        }
        state.token = String(UUID().uuidString.prefix(6))
        report.before = state.before.counts
        report.localBefore = localCounts()
        save()

        // Ensayo: solo lecturas. Sirve para ver que la lista de la cuenta sale igual dos veces y
        // que hay con qué probar, antes de escribir nada.
        if ProcessInfo.processInfo.environment["PRESTO_EDIT_CHECK_DRY"] == "1" {
            let songs = await outsiderSongs(2)
            let album = await outsiderAlbum()
            let playlist = await outsiderPlaylist()
            report.notes.append("Ensayo sin escrituras. Canciones de fuera: \(songs.count); álbum de fuera: \(album.map { "sí, \($0.tracks?.data.count ?? 0) canciones" } ?? "no"); playlist de fuera: \(playlist != nil).")
            do {
                let again = try await snapshot().0
                report.after = again.counts
                report.leftovers = difference(from: state.before, to: again)
                report.restored = report.leftovers.isEmpty
            } catch {
                report.notes.append("La segunda lectura de la cuenta ha fallado: \(describe(error))")
            }
            finish(code: 0)
        }

        if !isLasting { report.notes.append("Sin probar lo que puede dejar huella: la favorita y las canciones sueltas de fuera de la biblioteca.") }
        await playlistSteps()
        await severalSongsSteps()
        await librarySteps()
        await restore()
        report.localAfter = localCounts()
        finish(code: report.restored == true && report.steps.allSatisfy(\.ok) ? 0 : 1)
    }

    // MARK: Playlists

    private static func playlistSteps() async {
        guard let editor = pages.editor else { return }
        let own = ((try? store.songs(by: .title, limit: 600)) ?? []).filter { $0.isInLibrary && $0.catalogID != nil && $0.playParameters?.kind == "song" }
        guard let first = own.first, let second = own.first(where: { $0.catalogID != first.catalogID && $0.albumID != first.albumID }),
              let firstID = first.catalogID, let secondID = second.catalogID else {
            report.notes.append("La biblioteca local no tiene dos canciones con las que probar las playlists.")
            return
        }
        let firstRow = LibraryMapper.track(first, showsArtwork: true, showsNumber: false)
        let secondRow = LibraryMapper.track(second, showsArtwork: true, showsNumber: false)
        // La misma canción, vista como fila del catálogo.
        var secondCatalogRow = secondRow
        secondCatalogRow.id = secondID
        let outsider = isLasting ? await outsiderSongs(1).first : nil

        let name = "Prueba Presto \(state.token)"
        guard await step("Crear una playlist vacía", act: { editor.createPlaylist(name: name) }, verify: {
            guard let local = try store.editablePlaylists().first(where: { $0.name == name }) else { return (false, "no está en la base local") }
            guard local.id.hasPrefix(MusicID.playlist) else { return (false, "la base local no tiene aún el identificador de Apple") }
            playlistID = local.id
            guard let remote = try await playlist(local.id) else { return (false, "Apple aún no la devuelve") }
            lastModified = remote["lastModifiedDate"] as? String
            return (remote["name"] as? String == name && remote["isPublic"] as? Bool != true,
                    "pública: \(text(remote["isPublic"])), canEdit: \(text(remote["canEdit"])), hasCatalog: \(text(remote["hasCatalog"])), trae lastModifiedDate: \(lastModified != nil)")
        }), let id = playlistID else {
            report.notes.append("Sin la playlist de prueba no se prueba lo demás de playlists.")
            return
        }

        let renamed = name + " bis"
        await step("Renombrarla", act: {
            pages.editLibrary(.renamePlaylist(name: renamed), on: .card(try card(id)))
        }, verify: {
            let remote = try await playlist(id)
            return (remote?["name"] as? String == renamed, modified(remote))
        })

        await step("Añadirle una canción de la biblioteca", act: {
            pages.editLibrary(.addToPlaylist(id: id), on: .track(firstRow, route: .search))
        }, verify: {
            let remote = try await tracks(id)
            return (remote.map(\.catalogID) == [firstID], describe(remote) + "; " + modified(try await playlist(id)))
        })

        await step("Añadirle otra por su número de catálogo", act: {
            pages.editLibrary(.addToPlaylist(id: id), on: .track(secondCatalogRow, route: .search))
        }, verify: {
            let remote = try await tracks(id)
            return (remote.map(\.catalogID) == [firstID, secondID], describe(remote))
        })

        var expected = [firstID, secondID]
        if let outsider, let row = DisplayMapper.track(.song(outsider), showsArtwork: true, showsNumber: false) {
            state.songs.insert(outsider.id)
            save()
            expected.append(outsider.id)
            let wanted = expected
            await step("Añadirle una canción que no está en la biblioteca", act: {
                pages.editLibrary(.addToPlaylist(id: id), on: .track(row, route: .search))
            }, verify: {
                let remote = try await tracks(id)
                return (remote.map(\.catalogID) == wanted, describe(remote))
            })
            try? await Task.sleep(for: .seconds(3))
            do {
                if let counterpart = try await counterpart(.songs, outsider.id) {
                    report.findings.append("Añadir a una playlist una canción que no está en la biblioteca hace que `/library` la dé por presente (identificador \(state.before.songs[counterpart] == nil ? "nuevo" : "que ya existía")).")
                } else {
                    report.findings.append("Añadir a una playlist una canción que no está en la biblioteca no hace que `/library` la dé por presente.")
                }
            } catch {
                report.notes.append("No se ha podido preguntar si la canción de fuera ha entrado en la biblioteca.")
            }
        } else if isLasting {
            report.notes.append("Sin canción de fuera de la biblioteca: ese caso no se prueba.")
        }

        let afterAdding = expected
        await step("La base local, tras refrescar la playlist", act: {
            try await environment.library.refreshPlaylist(id: id)
        }, verify: {
            let local = try store.tracks(ofPlaylist: id)
            let ids = local.map { $0.song.catalogID ?? String($0.song.id.drop { !$0.isNumber }) }
            return (ids == afterAdding, "identificadores locales: " + local.map { String($0.song.id.prefix(2)) }.joined(separator: " "))
        })

        // Reordenar aún no tiene interfaz: se prueba la petición que haría falta.
        let reversed = Array(expected.reversed())
        await step("Reordenar (petición suelta: enviar la lista entera en otro orden)", act: {
            let references = try await tracks(id).reversed().compactMap { track in
                TrackReference.Kind(rawValue: track.type).map { TrackReference(id: track.id, type: $0) }
            }
            guard references.count == afterAdding.count else { throw Failure("no se conocen todas las pistas") }
            try await client.send(.replaceTracks(ofPlaylist: id, references))
        }, verify: {
            let remote = try await tracks(id)
            return (remote.map(\.catalogID) == reversed, describe(remote))
        })

        await step("Quitar la primera canción, como desde el menú de la fila", act: {
            pages.editLibrary(.removeFromPlaylist, on: .track(try await localRow(firstID, in: id), route: .playlist(id: id, library: true)))
        }, verify: {
            let remote = try await tracks(id)
            return (remote.map(\.catalogID) == reversed.filter { $0 != firstID }, describe(remote))
        })

        if let outsider {
            await step("Quitar la que no está en la biblioteca", act: {
                pages.editLibrary(.removeFromPlaylist, on: .track(try await localRow(outsider.id, in: id), route: .playlist(id: id, library: true)))
            }, verify: {
                let remote = try await tracks(id)
                return (remote.map(\.catalogID) == [secondID], describe(remote))
            })
        }

        await step("Añadir otra vez la que queda (canción repetida)", act: {
            pages.editLibrary(.addToPlaylist(id: id), on: .track(secondRow, route: .search))
        }, verify: {
            let remote = try await tracks(id)
            return (remote.map(\.catalogID) == [secondID, secondID], describe(remote) + (Set(remote.map(\.id)).count == 1 ? "; las dos copias comparten identificador" : "; cada copia tiene su identificador"))
        })

        await step("Intentar quitar una repetida: debe avisar y no enviar nada", act: {
            pages.editLibrary(.removeFromPlaylist, on: .track(try await localRow(secondID, in: id), route: .playlist(id: id, library: true)))
        }, verify: {
            let remote = try await tracks(id)
            return (remote.count == 2, describe(remote))
        })

        var remaining = -1
        await step("Quitar una repetida con la petición suelta: ¿se lleva las dos?", act: {
            guard let track = try await tracks(id).first, let kind = TrackReference.Kind(rawValue: track.type) else { throw Failure("no hay pistas") }
            try await client.send(.removeTrack(fromPlaylist: id, TrackReference(id: track.id, type: kind)))
        }, verify: {
            remaining = try await tracks(id).count
            return (remaining < 2, "quedan \(remaining)")
        })
        if remaining >= 0 {
            report.findings.append("Quitar con `mode=all` una canción que está dos veces en una playlist deja \(remaining) cop\(remaining == 1 ? "ia" : "ias").")
        }

        await step("Borrar la playlist", act: {
            pages.editLibrary(.removeFromLibrary, on: .card(try card(id)))
        }, verify: { try await isGone(id) })
        playlistID = nil

        // Lo que hace de verdad el menú «Nueva playlist…»: crearla con la canción dentro.
        let secondName = name + " dos"
        if await step("Crear una playlist con una canción dentro", act: {
            pages.editLibrary(.createPlaylist(name: secondName), on: .track(firstRow, route: .search))
        }, verify: {
            guard let local = try store.editablePlaylists().first(where: { $0.name == secondName }), local.id.hasPrefix(MusicID.playlist) else { return (false, "la base local no tiene aún el identificador de Apple") }
            playlistID = local.id
            let remote = try await tracks(local.id)
            return (remote.map(\.catalogID) == [firstID], describe(remote))
        }), let second = playlistID {
            await step("Borrar esa playlist", act: {
                pages.editLibrary(.removeFromLibrary, on: .card(try card(second)))
            }, verify: { try await isGone(second) })
        }
        playlistID = nil
    }

    /// Varias canciones a la vez, como desde una selección: más de cien, que son dos peticiones. Todas son ya de
    /// la biblioteca y la playlist es de la prueba.
    private static func severalSongsSteps() async {
        var seen: Set<String> = []
        let own = ((try? store.songs(by: .title, limit: 1000)) ?? [])
            .filter { $0.isInLibrary && $0.isPlayable && $0.playParameters?.kind == "song" && $0.catalogID.map { seen.insert($0).inserted } == true }.prefix(130)
        guard own.count == 130 else {
            report.notes.append("La biblioteca local no tiene 130 canciones distintas: no se prueban varias a la vez.")
            return
        }
        let rows = own.map { LibraryMapper.track($0, showsArtwork: true, showsNumber: false) }
        let ids = own.compactMap(\.catalogID)
        let name = "Prueba Presto \(state.token) varias"

        guard await step("Varias: crear una playlist con 120 canciones", act: {
            pages.editLibrary(.createPlaylist(name: name), on: Array(rows[..<120]), in: .librarySongs)
        }, verify: {
            guard let local = try store.editablePlaylists().first(where: { $0.name == name }), local.id.hasPrefix(MusicID.playlist) else { return (false, "la base local no tiene aún el identificador de Apple") }
            playlistID = local.id
            let remote = try await tracks(local.id)
            return (remote.map(\.catalogID) == Array(ids[..<120]), "\(remote.count) pistas, en su orden: \(remote.map(\.catalogID) == Array(ids[..<120]))")
        }), let id = playlistID else {
            playlistID = nil
            return
        }

        await step("Varias: añadirle 10 a la vez", act: {
            pages.editLibrary(.addToPlaylist(id: id), on: Array(rows[120...]), in: .librarySongs)
        }, verify: {
            let remote = try await tracks(id)
            return (remote.map(\.catalogID) == ids, "\(remote.count) pistas, en su orden: \(remote.map(\.catalogID) == ids)")
        })

        // Una petición por canción, seguidas.
        let removed = Set(ids[10..<40]), kept = ids.filter { !removed.contains($0) }
        await step("Varias: quitar 30 de la playlist a la vez", act: {
            try await environment.library.refreshPlaylist(id: id)
            let saved = try store.tracks(ofPlaylist: id).filter { $0.song.catalogID.map(removed.contains) == true }
            guard saved.count == removed.count else { throw Failure("en la base local hay \(saved.count) de las \(removed.count) que se quitan") }
            pages.editLibrary(.removeFromPlaylist, on: saved.map { LibraryMapper.track($0.song, showsArtwork: true, showsNumber: false) }, in: .playlist(id: id, library: true))
        }, verify: {
            let remote = try await tracks(id)
            return (remote.map(\.catalogID) == kept, "\(remote.count) pistas, las que tocan y en su orden: \(remote.map(\.catalogID) == kept)")
        })

        await step("Varias: la base local, tras refrescar la playlist", act: {
            try await environment.library.refreshPlaylist(id: id)
        }, verify: {
            let local = try store.tracks(ofPlaylist: id).map(\.song.catalogID)
            return (local == kept, "\(local.count) pistas")
        })

        await step("Varias: borrar la playlist", act: {
            pages.editLibrary(.removeFromLibrary, on: .card(try card(id)))
        }, verify: { try await isGone(id) })
        playlistID = nil
    }

    // MARK: Biblioteca

    private static func librarySteps() async {
        guard let editor = pages.editor else { return }

        if !isLasting {
            // Ya queda dicho en las notas.
        } else if let song = await outsiderSongs(2).last, let row = DisplayMapper.track(.song(song), showsArtwork: true, showsNumber: false) {
            state.songs.insert(song.id)
            save()
            addedID = nil
            let target = LibraryTarget.track(row, route: .search)
            let added = await step("Añadir a la biblioteca una canción que no estaba", act: {
                pages.editLibrary(.addToLibrary, on: target)
            }, verify: {
                guard let id = try await counterpart(.songs, song.id) else { return (false, "Apple aún no la da por añadida") }
                addedID = id
                let isNew = state.before.songs[id] == nil
                return (isNew, "identificador nuevo: \(isNew); el menú ofrece quitarla: \(pages.libraryMenu(for: target)?.membership == .canRemove)")
            })
            if added {
                await favoriteSteps(song: song, target: target)
                await step("Quitarla de la biblioteca", act: {
                    pages.editLibrary(.removeFromLibrary, on: target)
                }, verify: {
                    let gone = try await counterpart(.songs, song.id) == nil
                    return (gone, "el menú ofrece añadirla: \(pages.libraryMenu(for: target)?.membership == .canAdd)")
                })
            } else if let addedID, state.before.songs[addedID] != nil {
                report.notes.append("La canción elegida ya estaba en la biblioteca con otro número: no se quita.")
            }
        } else {
            report.notes.append("Sin canción de fuera de la biblioteca: no se prueba añadir y quitar una canción.")
        }

        if let album = await outsiderAlbum(), let card = DisplayMapper.card(.album(album)) {
            let tracks = album.tracks?.data ?? []
            state.albums.insert(album.id)
            state.songs.formUnion(tracks.map(\.id))
            save()
            addedID = nil
            let added = await step("Añadir a la biblioteca un álbum que no estaba (\(tracks.count) canciones)", act: {
                editor.perform(.addToLibrary, on: .card(card), content: DisplayMapper.album(album, tracks: tracks))
            }, verify: {
                guard let id = try await counterpart(.albums, album.id) else { return (false, "Apple aún no lo da por añadido") }
                addedID = id
                let isNew = state.before.albums[id] == nil
                return (isNew, "identificador nuevo: \(isNew); en la base local: \((try store.membership(ofAlbum: .init(id: id, catalogID: album.id))) != nil)")
            })
            if added {
                await step("Quitarlo de la biblioteca", act: {
                    pages.editLibrary(.removeFromLibrary, on: .card(card))
                }, verify: {
                    guard try await counterpart(.albums, album.id) == nil else { return (false, "Apple aún lo da por presente") }
                    guard let first = tracks.first else { return (true, "") }
                    let songGone = try await counterpart(.songs, first.id) == nil
                    return (songGone, "sus canciones salen con él: \(songGone)")
                })
            }
        } else {
            report.notes.append("Sin álbum de fuera de la biblioteca: no se prueba añadir y quitar un álbum.")
        }

        if let playlist = await outsiderPlaylist(), let card = DisplayMapper.card(.playlist(playlist)) {
            state.playlists.insert(playlist.id)
            save()
            addedID = nil
            let added = await step("Añadir a la biblioteca una playlist del catálogo", act: {
                pages.editLibrary(.addToLibrary, on: .card(card))
            }, verify: {
                guard let id = try await counterpart(.playlists, playlist.id) else { return (false, "Apple aún no la da por añadida") }
                addedID = id
                let isNew = state.before.playlists[id] == nil
                return (isNew, "identificador nuevo: \(isNew)")
            })
            if added {
                await step("Quitarla de la biblioteca", act: {
                    pages.editLibrary(.removeFromLibrary, on: .card(card))
                }, verify: {
                    let gone = try await counterpart(.playlists, playlist.id) == nil
                    return (gone, gone ? "" : "Apple aún la da por presente")
                })
            }
        } else {
            report.notes.append("Sin playlist del catálogo que no estuviera: no se prueba añadirla y quitarla.")
        }
    }

    /// Marcar favorita puede crear la playlist «Canciones favoritas» si la cuenta no tenía ninguna:
    /// solo se prueba si ya hay alguna canción favorita.
    private static func favoriteSteps(song: Song, target: LibraryTarget) async {
        let own = ((try? store.songs(by: .title, limit: 300)) ?? []).compactMap(\.catalogID)
        var hasFavorites = false
        for start in stride(from: 0, to: own.count, by: 100) where !hasFavorites {
            hasFavorites = ((try? await ratings(Array(own[start..<min(start + 100, own.count)]))) ?? [:]).values.contains(1)
        }
        guard hasFavorites else {
            report.notes.append("Favoritas sin probar: entre las 300 primeras canciones de la biblioteca no hay ninguna favorita, y marcar la primera podría crear la playlist «Canciones favoritas».")
            return
        }
        state.favorites.insert(song.id)
        save()
        await step("Marcarla como favorita", act: {
            pages.editLibrary(.setFavorite(true), on: target)
        }, verify: {
            let value = try await ratings([song.id])[song.id]
            return (value == 1, "valoración que da Apple: \(text(value))")
        })
        await step("Desmarcarla", act: {
            pages.editLibrary(.setFavorite(false), on: target)
        }, verify: {
            let value = try await ratings([song.id])[song.id]
            return (value == nil, "valoración que da Apple: \(text(value))")
        })
    }

    // MARK: Restaurar

    /// Compara la cuenta con la de antes y borra lo que sobre y sea de la prueba. Nunca toca nada
    /// que ya estuviera.
    private static func restore() async {
        await pages.editor?.idle()
        // Tras la prueba se insiste, porque las listas de Apple tardan en ponerse al día.
        for attempt in 0..<(isResuming ? 2 : 8) {
            if attempt > 0 { try? await Task.sleep(for: .seconds(8)) }
            do {
                let (now, names) = try await snapshot()
                for id in now.playlists.keys where state.before.playlists[id] == nil && (names[id] ?? "").contains(state.token) && !state.token.isEmpty {
                    try await client.send(.removeFromLibrary(.playlists, id: id))
                    report.cleanup.append("Borrada en la limpieza una playlist de prueba que seguía ahí.")
                }
                for (id, catalogID) in now.songs where state.before.songs[id] == nil && state.songs.contains(catalogID) {
                    try await client.send(.removeFromLibrary(.songs, id: id))
                    report.cleanup.append("Quitada en la limpieza una canción de la prueba que seguía en la biblioteca.")
                }
                for catalogID in state.albums {
                    guard let id = try await counterpart(.albums, catalogID), state.before.albums[id] == nil, now.albums[id] != nil else { continue }
                    try await client.send(.removeFromLibrary(.albums, id: id))
                    report.cleanup.append("Quitado en la limpieza el álbum de la prueba, que seguía en la biblioteca.")
                }
                // Un álbum que antes no estaba y que está vacío o solo tiene canciones de la prueba:
                // el que deja una canción añadida a través de una playlist.
                for id in now.albums.keys where state.before.albums[id] == nil {
                    let inside = items(try await json("/v1/me/library/albums/\(id)/tracks", ["limit": "100"]))
                    let foreign = inside.filter { item in
                        guard let catalogID = (attributes(item)["playParams"] as? [String: Any])?["catalogId"] as? String else { return true }
                        return !state.songs.contains(catalogID)
                    }
                    // Es un álbum del catálogo recién llegado, no algo del usuario: se puede nombrar.
                    let album = items(try await json("/v1/me/library/albums/\(id)")).first.map(attributes) ?? [:]
                    report.notes.append("Álbum de más: «\(text(album["name"]))» de \(text(album["artistName"])), añadido \(text(album["dateAdded"])), trackCount \(text(album["trackCount"])); \(inside.count) canciones, \(foreign.count) que no son de la prueba.")
                    guard foreign.isEmpty else { continue }
                    try await client.send(.removeFromLibrary(.albums, id: id))
                    report.cleanup.append("Quitado en la limpieza un álbum que dejó la prueba (\(inside.count) canciones dentro).")
                }
                for (id, date) in now.playlists where state.before.playlists[id] != nil && state.before.playlists[id] != date {
                    let details = try await playlist(id) ?? [:]
                    let looksLikeFavorites = (names[id] ?? "").contains(/(?i)favou?rit/)
                    var inside: [[String: Any]] = []
                    while let page = try await json("/v1/me/library/playlists/\(id)/tracks", ["limit": "100", "offset": String(inside.count)]) {
                        inside += items(page)
                        if items(page).isEmpty || page["next"] == nil { break }
                    }
                    let touched = inside.filter { state.songs.contains((attributes($0)["playParams"] as? [String: Any])?["catalogId"] as? String ?? "") }.count
                    // Marcar y desmarcar una favorita cambia la fecha de la playlist de favoritas, y eso
                    // no tiene vuelta atrás: se apunta, pero no cuenta como algo sin restaurar.
                    if looksLikeFavorites, !state.favorites.isEmpty, touched == 0, details["canEdit"] as? Bool != true {
                        expectedDates.insert(id)
                        if !report.notes.contains(where: { $0.hasPrefix("La playlist de favoritas") }) {
                            report.notes.append("La playlist de favoritas tiene otra fecha de cambio (\(state.before.playlists[id] ?? "") → \(date)) por haber marcado y desmarcado una canción; dentro no queda nada de la prueba (\(inside.count) pistas).")
                        }
                    } else {
                        report.notes.append("Playlist con otra fecha: \(state.before.playlists[id] ?? "") → \(date); canEdit: \(text(details["canEdit"])); parece la de favoritas: \(looksLikeFavorites); \(inside.count) pistas, \(touched) de la prueba.")
                    }
                }
                for catalogID in state.playlists {
                    guard let id = try await counterpart(.playlists, catalogID), state.before.playlists[id] == nil, now.playlists[id] != nil else { continue }
                    try await client.send(.removeFromLibrary(.playlists, id: id))
                    report.cleanup.append("Quitada en la limpieza la playlist del catálogo de la prueba.")
                }
                for catalogID in state.favorites where try await ratings([catalogID])[catalogID] == 1 {
                    try await client.send(.removeFavorite(.songs, id: catalogID, isLibraryID: false))
                    report.cleanup.append("Desmarcada en la limpieza la favorita de la prueba.")
                }
                report.after = now.counts
                report.leftovers = difference(from: state.before, to: now)
                report.restored = report.leftovers.isEmpty
                save()
                if report.leftovers.isEmpty { return }
            } catch {
                report.leftovers = ["No se ha podido comprobar la cuenta: \(describe(error))"]
                report.restored = false
                save()
            }
        }
    }

    /// Quitar la última canción de un álbum puede dejar el álbum vacío en la lista, y borrarlo así
    /// no hace nada. Se prueba a devolverle la canción y quitar el álbum entero, que sí sale limpio.
    private static func repairEmptyAlbums() async {
        do {
            let now = try await snapshot().0
            for id in now.albums.keys where state.before.albums[id] == nil {
                let ghost = items(try await json("/v1/me/library/albums/\(id)")).first.map(attributes) ?? [:]
                guard ghost["trackCount"] as? Int ?? 0 == 0, let name = ghost["name"] as? String else { continue }
                let touched = try await client.fetch(.catalogSongs(ids: Array(state.songs))).data
                guard let song = touched.first(where: { $0.albumName == name }), await isOutside(.songs, song.id) else {
                    report.notes.append("Reparación: ninguna canción de la prueba es de ese álbum, o ya está en la biblioteca. No se toca.")
                    continue
                }
                try await client.send(.addToLibrary(.songs, catalogIDs: [song.id]))
                var songID: String?
                for _ in 0..<25 where songID == nil {
                    try? await Task.sleep(for: .milliseconds(700))
                    songID = try await counterpart(.songs, song.id)
                }
                guard let songID, state.before.songs[songID] == nil else {
                    report.notes.append("Reparación: la canción no ha vuelto a la biblioteca con un identificador nuevo. No se toca más.")
                    continue
                }
                let albumID = items(try await json("/v1/me/library/songs/\(songID)/albums")).first?["id"] as? String
                report.notes.append("Reparación: la canción vuelve con el álbum \(albumID == id ? "vacío de antes" : albumID == nil ? "sin identificar" : "en otro identificador").")
                if let albumID, state.before.albums[albumID] == nil {
                    try await client.send(.removeFromLibrary(.albums, id: albumID))
                    report.cleanup.append("Reparación: quitado el álbum entero, con su canción.")
                } else {
                    try await client.send(.removeFromLibrary(.songs, id: songID))
                    report.cleanup.append("Reparación: no se ha podido identificar el álbum; quitada solo la canción.")
                }
                try? await Task.sleep(for: .seconds(4))
            }
        } catch {
            report.notes.append("Reparación sin terminar: \(describe(error))")
        }
    }

    private static func difference(from before: Snapshot, to now: Snapshot) -> [String] {
        var lines: [String] = []
        func compare(_ kind: String, _ old: Set<String>, _ new: Set<String>) {
            let added = new.subtracting(old).count, missing = old.subtracting(new).count
            if added > 0 { lines.append("\(kind): \(added) de más") }
            if missing > 0 { lines.append("\(kind): faltan \(missing)") }
        }
        compare("canciones", Set(before.songs.keys), Set(now.songs.keys))
        compare("álbumes", Set(before.albums.keys), Set(now.albums.keys))
        compare("playlists", Set(before.playlists.keys), Set(now.playlists.keys))
        let changed = before.playlists.filter { now.playlists[$0.key] != nil && now.playlists[$0.key] != $0.value && !expectedDates.contains($0.key) }.count
        if changed > 0 { lines.append("playlists con otra fecha de cambio: \(changed)") }
        return lines
    }

    // MARK: Un paso

    /// Da la orden, espera a que Apple conteste y lee hasta que el cambio se ve (15 s como mucho).
    @discardableResult
    private static func step(_ name: String, act: () async throws -> Void, verify: () async throws -> (Bool, String)) async -> Bool {
        let mark = Metrics.recent.last?.id ?? 0
        let noticeMark = notices.count
        let clock = ContinuousClock()
        var step = Report.Step(name: name)
        let start = clock.now
        do {
            try await act()
            await pages.editor?.idle()
            step.sendMs = ms(clock.now - start)
            let settling = clock.now
            while true {
                (step.ok, step.detail) = try await verify()
                if step.ok || clock.now - settling > .seconds(15) { break }
                try? await Task.sleep(for: .milliseconds(700))
            }
            step.settleMs = ms(clock.now - settling)
        } catch {
            step.detail = "error: \(describe(error))"
        }
        // Los avisos llegan por un flujo: se les da un momento.
        try? await Task.sleep(for: .milliseconds(100))
        let recent = Metrics.recent.filter { $0.id > mark }
        step.localMs = recent.first { $0.name == "library.edit" }?.milliseconds
        step.requests = recent.filter { sample in sample.name == "api.request" && ["POST ", "PUT ", "PATCH ", "DELETE "].contains { sample.detail.hasPrefix($0) } }
            .map { anonymous($0.detail) + String(format: " · %.0f ms", $0.milliseconds) }
        step.notices = Array(notices[noticeMark...])
        report.steps.append(step)
        save()
        return step.ok
    }

    // MARK: Lecturas

    /// `nil` si Apple responde 404.
    private static func json(_ path: String, _ parameters: [String: String] = [:]) async throws -> [String: Any]? {
        do {
            let data = try await client.data(for: APIRequest<Loose>(path: path, parameters: parameters))
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        } catch MusicAPIError.http(status: 404, _) {
            return nil
        }
    }

    private static func items(_ json: [String: Any]?) -> [[String: Any]] { json?["data"] as? [[String: Any]] ?? [] }

    private static func attributes(_ item: [String: Any]) -> [String: Any] { item["attributes"] as? [String: Any] ?? [:] }

    /// Lista entera de la biblioteca. Sin `fields`: con `fields[library-songs]=playParams` Apple
    /// se calla las canciones que no se pueden reproducir (algo más del 1 % en la cuenta medida).
    private static func list(_ kind: String) async throws -> [[String: Any]] {
        var all: [[String: Any]] = []
        var offset = 0
        while true {
            let page = try await json("/v1/me/library/\(kind)", ["limit": "100", "offset": String(offset)])
            let data = items(page)
            all += data
            offset += 100
            if data.isEmpty || page?["next"] == nil { break }
        }
        return all
    }

    /// Todo lo que hay en la cuenta, y los nombres de las playlists (que no se guardan).
    private static func snapshot() async throws -> (Snapshot, names: [String: String]) {
        var snapshot = Snapshot()
        var names: [String: String] = [:]
        for item in try await list("songs") {
            guard let id = item["id"] as? String else { continue }
            snapshot.songs[id] = (attributes(item)["playParams"] as? [String: Any])?["catalogId"] as? String ?? ""
        }
        for item in try await list("albums") {
            guard let id = item["id"] as? String else { continue }
            snapshot.albums[id] = ""
        }
        for item in try await list("playlists") {
            guard let id = item["id"] as? String else { continue }
            snapshot.playlists[id] = attributes(item)["lastModifiedDate"] as? String ?? ""
            names[id] = attributes(item)["name"] as? String
        }
        return (snapshot, names)
    }

    /// Atributos de una playlist de la biblioteca. `nil` si no existe.
    private static func playlist(_ id: String) async throws -> [String: Any]? {
        guard let item = items(try await json("/v1/me/library/playlists/\(id)")).first else { return nil }
        return attributes(item)
    }

    /// Borrada: fuera de la base local y de la lista de Apple, que sigue respondiendo por su identificador un rato.
    private static func isGone(_ id: String) async throws -> (Bool, String) {
        let gone = try await !list("playlists").contains { $0["id"] as? String == id }
        let localGone = try store.playlist(id: id) == nil
        return (gone && localGone, "fuera de la lista de Apple: \(gone); fuera de la base local: \(localGone)")
    }

    /// Pistas de una playlist, en su orden. Vacía, Apple responde 404.
    private static func tracks(_ playlist: String) async throws -> [RemoteTrack] {
        var all: [[String: Any]] = []
        while let page = try await json("/v1/me/library/playlists/\(playlist)/tracks", ["limit": "100", "offset": String(all.count)]) {
            all += items(page)
            if items(page).isEmpty || page["next"] == nil { break }
        }
        return all.compactMap { item in
            guard let id = item["id"] as? String, let type = item["type"] as? String else { return nil }
            return RemoteTrack(id: id, type: type, catalogID: (attributes(item)["playParams"] as? [String: Any])?["catalogId"] as? String)
        }
    }

    /// Identificador en la biblioteca de algo del catálogo. `nil` si no está.
    private static func counterpart(_ type: LibraryItemType, _ catalogID: String) async throws -> String? {
        items(try await json("/v1/catalog/{storefront}/\(type.rawValue)/\(catalogID)/library")).first?["id"] as? String
    }

    /// Apple dice que no está en la biblioteca. Si no se puede preguntar, no se da por bueno.
    private static func isOutside(_ type: LibraryItemType, _ catalogID: String) async -> Bool {
        do { return try await counterpart(type, catalogID) == nil } catch { return false }
    }

    /// Valoración del usuario de cada canción que tenga una: 1 es favorita.
    private static func ratings(_ catalogIDs: [String]) async throws -> [String: Int] {
        guard !catalogIDs.isEmpty else { return [:] }
        var values: [String: Int] = [:]
        for item in items(try await json("/v1/me/ratings/songs", ["ids": catalogIDs.joined(separator: ",")])) {
            if let id = item["id"] as? String, let value = attributes(item)["value"] as? Int { values[id] = value }
        }
        return values
    }

    // MARK: Con qué probar

    private static var chart: Charts?

    private static func charts() async -> Charts? {
        if chart == nil { chart = try? await client.fetch(.catalogCharts(types: [.songs, .albums, .playlists], limit: 30)) }
        return chart
    }

    /// Canciones de la lista de éxitos que no están en la biblioteca, ni ellas ni su álbum.
    private static func outsiderSongs(_ count: Int) async -> [Song] {
        let known = Set(state.before.songs.values)
        var found: [Song] = []
        var albums: Set<String> = []
        for case .song(let song) in await charts()?[.songs].flatMap(\.page.data) ?? [] where found.count < count {
            guard song.playParams != nil, !known.contains(song.id), await isOutside(.songs, song.id) else { continue }
            guard let album = song.url.flatMap({ URLComponents(string: $0) })?.path.split(separator: "/").last.map(String.init), album.allSatisfy(\.isNumber),
                  !albums.contains(album), await isOutside(.albums, album) else { continue }
            albums.insert(album)
            found.append(song)
        }
        return found
    }

    /// Álbum de la lista de éxitos que no está en la biblioteca y del que tampoco hay canciones.
    private static func outsiderAlbum() async -> Album? {
        let known = Set(state.before.songs.values)
        var fallback: Album?
        var tried = 0
        for case .album(let listed) in await charts()?[.albums].flatMap(\.page.data) ?? [] where tried < 10 {
            guard await isOutside(.albums, listed.id) else { continue }
            tried += 1
            guard let album = try? await client.fetch(.catalogAlbum(id: listed.id, include: ["tracks"])).data.first,
                  let tracks = album.tracks?.data, !tracks.isEmpty, tracks.allSatisfy({ !known.contains($0.id) && !state.songs.contains($0.id) }) else { continue }
            // La misma canción puede estar guardada con otro número: al quitar el álbum se iría con él.
            var isClean = true
            for track in tracks where isClean { isClean = await isOutside(.songs, track.id) }
            guard isClean else { continue }
            if tracks.count <= 8 { return album }
            fallback = fallback ?? album
        }
        return fallback
    }

    private static func outsiderPlaylist() async -> Playlist? {
        for case .playlist(let playlist) in await charts()?[.playlists].flatMap(\.page.data) ?? [] {
            if await isOutside(.playlists, playlist.id) { return playlist }
        }
        return nil
    }

    // MARK: Ayudas

    private static func card(_ playlist: String) throws -> MediaCard {
        guard let saved = try store.playlist(id: playlist) else { throw Failure("la playlist no está en la base local") }
        return LibraryMapper.card(saved)
    }

    /// La fila de una canción tal como la pinta la página de la playlist.
    private static func localRow(_ catalogID: String, in playlist: String) async throws -> TrackRow {
        try await environment.library.refreshPlaylist(id: playlist)
        guard let track = try store.tracks(ofPlaylist: playlist).first(where: { $0.song.catalogID == catalogID || $0.song.id == "a.\(catalogID)" }) else {
            throw Failure("la canción no está en la playlist de la base local")
        }
        return LibraryMapper.track(track.song, showsArtwork: true, showsNumber: false)
    }

    private static func modified(_ remote: [String: Any]?) -> String {
        let value = remote?["lastModifiedDate"] as? String
        defer { lastModified = value }
        return "lastModifiedDate cambia: \(value != lastModified)"
    }

    private static func describe(_ tracks: [RemoteTrack]) -> String {
        "\(tracks.count) pista\(tracks.count == 1 ? "" : "s")" + (tracks.isEmpty ? "" : " (" + tracks.map { "\($0.type) \($0.id.prefix(2))" }.joined(separator: ", ") + ")")
    }

    private static func describe(_ error: any Error) -> String {
        String(anonymous(String(describing: error)).prefix(240))
    }

    private static func text(_ value: Any?) -> String { value.map { "\($0)" } ?? "sin dato" }

    /// Sin identificadores de la cuenta ni del catálogo.
    private static func anonymous(_ text: String) -> String {
        text.replacing(/\b[pila]\.[A-Za-z0-9\-]+/, with: "{id}").replacing(/pl\.[A-Za-z0-9\-]+/, with: "{id}").replacing(/\d{5,}/, with: "{id}")
    }

    private static func localCounts() -> Report.Counts {
        .init(
            songs: (try? store.count(of: .songs(.title))) ?? -1, albums: (try? store.count(of: .albums(.title))) ?? -1,
            playlists: (try? store.editablePlaylists().count) ?? -1
        )
    }

    private static func waitForSync(timeout: Duration) async -> Bool {
        let start = ContinuousClock.now
        while start.duration(to: .now) < timeout {
            if let last = environment.library.lastSync { return last.outcome == .finished }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private static func ms(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }

    private static func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(report).write(to: output, options: .atomic)
        try? encoder.encode(state).write(to: output.deletingPathExtension().appendingPathExtension("state.json"), options: .atomic)
    }

    private static func finish(code: Int32) -> Never {
        save()
        try? environment.store.flushBlocking()
        exit(code)
    }
}
#endif
