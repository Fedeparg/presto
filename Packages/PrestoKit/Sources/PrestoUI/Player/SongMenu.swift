import SwiftUI

/// Botón «…» de la cápsula: lo que se puede hacer con la canción que suena.
struct SongMenuButton: View {
    let player: PlayerBarModel
    let root: RootModel
    /// Identificador de lo que suena. Sin canción, en directo o mientras se piden las canciones de una tarjeta,
    /// no hay nada que ofrecer.
    let song: String?

    var body: some View {
        Menu {
            if let now = player.nowPlaying, now.id == song { SongMenuItems(player: player, now: now, root: root) }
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

    var body: some View {
        if let row = Self.row(now, isExplicit: player.queue.current?.isExplicit == true) {
            // La fila ya lleva su carátula y su álbum: da igual desde qué página se pida.
            LibraryMenuItems(target: .track(row, route: .home), root: root)
        }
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
