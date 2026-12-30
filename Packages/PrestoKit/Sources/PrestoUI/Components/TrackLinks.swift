import SwiftUI

/// Quién firma una canción, en su fila. Con la fila señalada, cada nombre lleva a su página.
///
/// VoiceOver lo encuentra como acción de la fila, que sigue siendo un solo elemento.
struct TrackArtistName: View {
    let track: TrackRow
    let route: Route
    /// La fila está elegida o tiene el ratón encima.
    let isActive: Bool

    @Environment(RootModel.self) private var root

    var body: some View {
        let target = LibraryTarget.track(track, route: route)
        let links = isActive ? root.source.links(of: target) : MusicLinks()
        // El de la página en la que ya se está no lleva a ningún sitio.
        let artists = links.artists.filter { $0.route != route }
        if !artists.isEmpty {
            let parts = DetailHeader.SubtitlePart.split(track.artist, artists: artists)
            HStack(spacing: 0) {
                ForEach(parts.indices, id: \.self) { index in
                    Group {
                        if let artist = parts[index].artist {
                            TrackLink(title: parts[index].text, route: artist.route) { root.open(artist.route) }
                        } else {
                            Text(verbatim: parts[index].text).allowsHitTesting(false)
                        }
                    }
                    // Si no caben, se corta el último, como en el texto seguido.
                    .layoutPriority(-Double(index))
                }
            }
        } else if links.canFindMore, !track.artist.isEmpty {
            TrackLink(title: track.artist, route: nil) { root.perform(.goToArtist([]), on: target) }
        } else {
            Text(verbatim: track.artist).allowsHitTesting(false)
        }
    }
}

/// El álbum de una canción, en su columna.
struct TrackAlbumName: View {
    let track: TrackRow
    let route: Route
    let isActive: Bool

    @Environment(RootModel.self) private var root

    var body: some View {
        let title = track.album ?? "", target = LibraryTarget.track(track, route: route)
        let links = isActive && !title.isEmpty ? root.source.links(of: target) : MusicLinks()
        if links.album != nil || links.canFindMore {
            TrackLink(title: title, route: links.album) { root.perform(.goToAlbum(links.album), on: target) }
        } else {
            Text(verbatim: title).allowsHitTesting(false)
        }
    }
}

/// Parece texto y se subraya con el ratón encima, como el artista de la cabecera de un álbum.
private struct TrackLink: View {
    let title: String
    /// `nil` si aún no se sabe adónde lleva.
    let route: Route?
    let open: () -> Void

    @Environment(RootModel.self) private var root
    @State private var isHovering = false

    var body: some View {
        Button(action: open) { Text(verbatim: title).underline(isHovering).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .onHover { inside in
                isHovering = inside
                if let route { root.prefetcher.hover(route, isInside: inside) }
            }
    }
}
