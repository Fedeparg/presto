import SwiftUI

/// Botón «…» de la cápsula: lo que se puede hacer con la canción que suena.
struct SongMenuButton: View {
    let player: PlayerBarModel
    let root: RootModel
    /// Identificador de lo que suena. Sin canción, en directo o mientras se piden las canciones de una tarjeta,
    /// no hay nada que ofrecer.
    let song: String?
    /// Sin las órdenes que abren una página: en esta ventana no hay dónde.
    var isInPlace = false

    var body: some View {
        Menu {
            if let now = player.nowPlaying, now.id == song { SongMenuItems(player: player, now: now, root: root, isInPlace: isInPlace) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 34)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(song == nil)
        .help(L10n.more.text)
        .accessibilityLabel(L10n.more.text)
    }
}

struct SongMenuItems: View {
    let player: PlayerBarModel
    let now: NowPlaying
    let root: RootModel
    var isInPlace = false

    var body: some View {
        if let row = Self.row(now, isExplicit: player.queue.current?.isExplicit == true) {
            LibraryMenuItems(target: isInPlace ? .track(row, route: .home) : Self.target(row, in: root), root: root, isInPlace: isInPlace)
        }
    }

    /// La canción, con la página que se ve solo si es la de su álbum o la de quien la firma: así no se ofrece ir
    /// adonde ya se está. Las demás no son de donde ha salido: en una playlist propia se ofrecería quitarla de
    /// ella, y en otro álbum no se ofrecería ir al suyo. La fila ya lleva su carátula y su álbum.
    static func target(_ row: TrackRow, in root: RootModel) -> LibraryTarget {
        let page = root.shownRoute, links = root.source.links(of: .track(row, route: .home))
        let isItsPage = links.album == page || links.artists.contains { $0.route == page }
        return .track(row, route: isItsPage ? page : .home)
    }

    /// Lo que suena, como fila de una página, para las órdenes de la biblioteca.
    nonisolated static func row(_ now: NowPlaying, isExplicit: Bool) -> TrackRow? {
        guard let id = now.trackIDs.first, now.hasSong else { return nil }
        return TrackRow(
            id: id, title: now.title, artist: now.artist, album: now.album, durationMs: now.duration.map { Int($0 * 1000) },
            artwork: now.artwork, isExplicit: isExplicit
        )
    }
}
