import SwiftUI

/// Dónde están el álbum y el artista de una canción. `nil`, lo que no se sepa.
public struct SongLinks: Hashable, Sendable {
    public var album: Route?
    public var artist: Route?

    public init(album: Route? = nil, artist: Route? = nil) {
        self.album = album
        self.artist = artist
    }
}

/// Botón «…» de la cápsula: lo que se puede hacer con la canción que suena.
struct SongMenuButton: View {
    let player: PlayerBarModel
    let root: RootModel
    /// Identificador de lo que suena. Sin canción, o en directo, no hay nada que ofrecer.
    let song: String?

    @State private var finder = SongLinksFinder()
    @ScaledMetric(relativeTo: .callout) private var scale = 1.0

    var body: some View {
        Menu {
            if let now = player.nowPlaying, now.id == song { SongMenuItems(player: player, now: now, root: root, finder: finder) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14 * scale, weight: .medium))
                .frame(width: 30 * scale, height: 34 * scale)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(song == nil)
        .help(L10n.more.text)
        .accessibilityLabel(L10n.more.text)
        // Con el ratón encima se va buscando: al elegir «Ir al álbum» suele estar ya.
        .onHover { inside in
            if inside, song != nil, let now = player.nowPlaying { finder.prepare(now.trackIDs, in: root.source) }
        }
    }
}

struct SongMenuItems: View {
    let player: PlayerBarModel
    let now: NowPlaying
    let root: RootModel
    let finder: SongLinksFinder

    var body: some View {
        Button(L10n.songGoToAlbum.text, systemImage: "square.stack") { go(\.album, orSay: .songAlbumNotFound) }
        Button(L10n.songGoToArtist.text, systemImage: "music.microphone") { go(\.artist, orSay: .songArtistNotFound) }
        if root.source.canEditLibrary, let row = Self.row(now, isExplicit: player.queue.current?.isExplicit == true) {
            Divider()
            // La fila ya lleva su carátula y su álbum: da igual desde qué página se pida.
            LibraryMenuItems(target: .track(row, route: .home), root: root)
        }
    }

    private func go(_ link: KeyPath<SongLinks, Route?> & Sendable, orSay message: L10n) {
        Task { await finder.open(link, of: now.trackIDs, in: root, orSay: message) }
    }

    /// Lo que suena, como fila de una página, para las órdenes de la biblioteca.
    static func row(_ now: NowPlaying, isExplicit: Bool) -> TrackRow? {
        guard let id = now.trackIDs.first, !now.isLive else { return nil }
        return TrackRow(
            id: id, title: now.title, artist: now.artist, album: now.album, durationMs: now.duration.map { Int($0 * 1000) },
            artwork: now.artwork, isExplicit: isExplicit
        )
    }
}

/// Busca el álbum y el artista de la última canción pedida, una sola vez.
@MainActor
final class SongLinksFinder {
    private var ids: [String] = []
    private var search: Task<SongLinks, Never>?

    func prepare(_ ids: [String], in source: any PageSource) { _ = task(ids, source) }

    /// Abre esa página o, si no se encuentra, lo dice.
    func open(_ link: KeyPath<SongLinks, Route?> & Sendable, of ids: [String], in root: RootModel, orSay message: L10n) async {
        if let route = await links(of: ids, in: root.source)[keyPath: link] {
            root.open(route)
        } else {
            root.editing.show(LibraryNotice(message: message.text))
        }
    }

    func links(of ids: [String], in source: any PageSource) async -> SongLinks {
        let links = await task(ids, source).value
        // Lo que ha faltado puede ser por la red: la próxima vez se vuelve a buscar.
        if links.album == nil || links.artist == nil, self.ids == ids { search = nil }
        return links
    }

    private func task(_ ids: [String], _ source: any PageSource) -> Task<SongLinks, Never> {
        if let search, self.ids == ids { return search }
        let task = Task { await source.links(ofSong: ids) }
        (self.ids, search) = (ids, task)
        return task
    }
}
