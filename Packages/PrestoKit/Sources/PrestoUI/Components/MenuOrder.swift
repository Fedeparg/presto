import SwiftUI

/// Qué clase de orden es, sin lo que lleva dentro: de ella salen el sitio en el menú y si lleva icono.
enum MenuKind: Hashable, CaseIterable {
    case pin, unpin, movePin
    case addToLibrary, addToPlaylist, rename, newFolderInside, moveToFolder, moveTrack, moveInQueue
    case play, shuffle, playNext, addToQueue, createStation
    case favorite, suggestLess
    case goToAlbum, goToArtist, showInLibrary, showInCatalog, getInfo
    case share
    case removeFromPlaylist, removeFromQueue, removeFromLibrary, deleteFolder

    /// El orden de todos los menús de Presto, y el único sitio donde se dice: el de Música. Un menú solo sabe qué
    /// ofrece. Lo que es de Presto va en el grupo que le toca por lo que hace (ver `docs/fases/fase-10-menus.md`).
    static let order: [[MenuKind]] = [
        // Fijar.
        [.pin, .unpin, .movePin],
        // Guardarlo y ordenarlo.
        [.addToLibrary, .addToPlaylist, .rename, .newFolderInside, .moveToFolder, .moveTrack, .moveInQueue],
        // Que suene.
        [.play, .shuffle, .playNext, .addToQueue, .createStation],
        // Si gusta.
        [.favorite, .suggestLess],
        // Verlo en otro sitio.
        [.goToAlbum, .goToArtist, .showInLibrary, .showInCatalog, .getInfo],
        [.share],
        // Quitarlo: siempre lo último.
        [.removeFromPlaylist, .removeFromQueue, .removeFromLibrary, .deleteFolder],
    ]

    /// Pone en su orden y en sus grupos lo que se ofrece, venga como venga. Un grupo sin nada no sale. Lo que es de la
    /// misma clase, como subir y bajar, se queda como estaba.
    static func arranged<Item>(_ offered: [Item], by kind: (Item) -> MenuKind) -> [[Item]] {
        order.map { group in group.flatMap { wanted in offered.filter { kind($0) == wanted } } }.filter { !$0.isEmpty }
    }

    /// Música solo pone icono a lo que suena y a compartir. `nil` en lo demás.
    var symbol: String? {
        switch self {
        case .play: "play"
        case .shuffle: "shuffle"
        case .playNext: "text.line.first.and.arrowtriangle.forward"
        case .addToQueue: "text.line.last.and.arrowtriangle.forward"
        case .createStation: "dot.radiowaves.left.and.right"
        case .share: "square.and.arrow.up"
        case .pin, .unpin, .movePin, .addToLibrary, .addToPlaylist, .rename, .newFolderInside, .moveToFolder, .moveTrack, .moveInQueue, .favorite, .suggestLess,
             .goToAlbum, .goToArtist, .showInLibrary, .showInCatalog, .getInfo, .removeFromPlaylist, .removeFromQueue, .removeFromLibrary, .deleteFolder: nil
        }
    }
}

/// Los grupos de un menú, con un separador entre cada dos.
struct MenuSections<Item: Hashable, Row: View>: View {
    let groups: [[Item]]
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        ForEach(groups.indices, id: \.self) { index in
            if index > 0 { Divider() }
            ForEach(groups[index], id: \.self) { row($0) }
        }
    }
}

/// El nombre de una orden, con su icono si lo lleva.
struct MenuLabel: View {
    let title: String
    let kind: MenuKind

    var body: some View {
        if let symbol = kind.symbol { Label(title, systemImage: symbol) } else { Text(verbatim: title) }
    }
}
