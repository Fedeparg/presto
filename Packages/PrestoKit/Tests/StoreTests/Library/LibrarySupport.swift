import Foundation
@testable import Store

extension LibraryPlayParameters {
    static func song(_ id: String, catalog: String? = nil) -> Self { Self(id: id, kind: "song", isLibrary: true, catalogID: catalog) }
}

func song(_ id: String, _ title: String, artist: String = "Artista", album: String? = "Álbum", albumID: String? = nil, disc: Int? = 1, track: Int? = 1, duration: Int? = 180_000, added: Int? = nil, inLibrary: Bool = true, artistIDs: [String] = []) -> LibrarySongRecord {
    LibrarySongRecord(id: id, isInLibrary: inLibrary, title: title, artist: artist, album: album, albumID: albumID, artistIDs: artistIDs, discNumber: disc, trackNumber: track, durationInMillis: duration, addedOrder: added)
}

func album(_ id: String, _ title: String, artist: String = "Artista", added: Double? = nil, released: String? = nil) -> LibraryAlbumRecord {
    LibraryAlbumRecord(id: id, title: title, artist: artist, releaseDate: released, dateAdded: added.map(Date.init(timeIntervalSince1970:)))
}

/// Biblioteca inventada, del orden de una de verdad y con cifras redondas: 3.050 canciones, 800 álbumes, 450 artistas y 30
/// playlists con 6.700 pistas que usan otras 2.900 canciones que no están en la biblioteca.
struct SyntheticLibrary: Sendable {
    let albums: [LibraryAlbumRecord]
    let songs: [LibrarySongRecord]
    let artists: [LibraryArtistRecord]
    let playlists: [(record: LibraryPlaylistRecord, tracks: [LibrarySongRecord])]

    private static let words = [
        "Corazón", "Noche", "Love", "The", "Canción", "Fuego", "Night", "Mañana", "Blue", "Río", "El", "Dream", "Última", "Dance", "Luna",
        "Año", "Summer", "Olvido", "La", "Heart", "Ciudad", "Ocean", "Perdón", "Light", "Sueño", "Wild", "Camino", "Ghost", "Ángel", "Road",
        "Vértigo", "Zero", "Jardín", "Kids", "Quizá", "Young", "Invierno", "Under", "Tormenta", "Golden", "Azúcar", "Paper", "Isla", "Echo",
    ]

    private static let syllables = ["ba", "ci", "dó", "fe", "gu", "la", "mi", "no", "ñe", "pa", "qui", "ro", "sé", "tu", "ve", "xi", "ya", "zu", "tra", "blo", "cha", "lli"]

    /// Texto fijo para cada número, de `count` palabras. Una de cada dos es una palabra casi única,
    /// para que el vocabulario sea variado como el de una biblioteca de verdad.
    private static func text(_ seed: Int, words count: Int) -> String {
        var state = UInt64(truncatingIfNeeded: seed &* 7919 &+ 17)
        return (0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let value = Int(state >> 33)
            if value % 2 == 0 { return words[value / 2 % words.count] }
            return [22, 484, 10_648].map { syllables[value / $0 % syllables.count] }.joined()
        }.joined(separator: " ")
    }

    /// Con la longitud de las direcciones de Apple.
    private static func artwork(_ name: String, background: String? = nil) -> LibraryArtwork {
        let folder = String(repeating: "0", count: max(0, 32 - name.count)) + name
        return LibraryArtwork(urlTemplate: "https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/ab/cd/ef/\(folder)-inventada/00000000000000.rgb.jpg/{w}x{h}bb.jpg", width: 3000, height: 3000, backgroundHex: background)
    }

    init(songCount: Int = 3_050, albumCount: Int = 800, artistCount: Int = 450, playlistTracks: Int = 6_700, playlistOnlySongs: Int = 2_900) {
        let artistNames = (0..<artistCount).map { Self.text($0 + 100_000, words: 1 + $0 % 3) + ($0 % 7 == 0 ? "" : " \($0)") }
        artists = artistNames.enumerated().map { index, name in
            LibraryArtistRecord(id: "r.\(1_000_000 + index)", name: name, catalogID: "\(200_000_000 + index)", artwork: Self.artwork("artista\(index)", background: "102030"))
        }
        let albumTitles = (0..<albumCount).map { Self.text($0 + 50_000, words: 1 + $0 % 4) }
        albums = albumTitles.enumerated().map { index, title in
            LibraryAlbumRecord(
                id: "l.\(1_000_000 + index)", title: title, artist: artistNames[index % artistCount], artwork: Self.artwork("album\(index)", background: "a0b0c0"),
                isExplicit: index % 6 == 0, trackCount: 12, genre: "Alternativa", releaseDate: "20\(10 + index % 15)-05-17",
                dateAdded: Date(timeIntervalSince1970: 1_700_000_000 - Double(index) * 3600), catalogID: "\(1_400_000_000 + index)",
                playParameters: .init(id: "l.\(1_000_000 + index)", kind: "album", isLibrary: true)
            )
        }
        func makeSong(_ index: Int, inLibrary: Bool) -> LibrarySongRecord {
            let album = index % albumCount
            let id = "i.\(inLibrary ? "b" : "p")\(10_000_000_000_000 + index)"
            return LibrarySongRecord(
                id: id, isInLibrary: inLibrary, title: Self.text(index, words: 1 + index % 5), artist: artistNames[album % artistCount],
                album: albumTitles[album], albumID: inLibrary ? "l.\(1_000_000 + album)" : nil, artistIDs: inLibrary ? ["r.\(1_000_000 + album % artistCount)"] : [],
                artwork: Self.artwork(inLibrary ? "album\(album)" : "otro\(index % 1_500)"), isExplicit: index % 6 == 0, discNumber: 1, trackNumber: index / albumCount + 1,
                durationInMillis: 90_000 + (index * 7_919) % 300_000, genre: "Alternativa", releaseDate: "20\(10 + index % 15)-05-17",
                addedOrder: inLibrary ? songCount - 1 - index : nil, catalogID: "\(1_500_000_000 + index)", playParameters: .song(id, catalog: "\(1_500_000_000 + index)")
            )
        }
        songs = (0..<songCount).map { makeSong($0, inLibrary: true) }
        let others = (0..<playlistOnlySongs).map { makeSong($0, inLibrary: false) }
        // Una muy larga, como en la biblioteca real, una de 500 y el resto a partes iguales.
        let long = playlistTracks * 2_850 / 6_700, medium = min(500, playlistTracks / 10)
        let sizes = [long, medium] + (0..<28).map { (playlistTracks - long - medium) / 28 + ($0 < (playlistTracks - long - medium) % 28 ? 1 : 0) }
        var next = 0
        playlists = sizes.enumerated().map { [songs] index, size in
            let tracks = (0..<size).map { _ in
                defer { next += 1 }
                return next < others.count ? others[next] : songs[(next * 31) % songs.count]
            }
            let id = "p.\(1_000_000 + index)"
            return (LibraryPlaylistRecord(id: id, name: Self.text(index + 900, words: 2), artwork: Self.artwork("playlist\(index)"), canEdit: true, dateAdded: Date(timeIntervalSince1970: 1_600_000_000), lastModified: "2026-01-02T03:04:05Z", playParameters: .init(id: id, kind: "playlist", isLibrary: true)), tracks)
        }
    }
}

extension Array {
    func pages(of size: Int = 100) -> [[Element]] { stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) } }
}

extension SyntheticLibrary {
    /// Guarda todo como lo haría la lectura inicial: páginas de 100, una transacción por página.
    func save(in library: LibraryStore) async throws {
        for page in albums.pages() { try await library.write { try $0.save(page) } }
        for page in artists.pages() { try await library.write { try $0.save(page) } }
        for page in songs.pages() { try await library.write { try $0.save(page) } }
        let records = playlists.map(\.record)
        try await library.write {
            try $0.save(records)
            try $0.arrangePlaylists(records.map { .playlist(id: $0.id) })
        }
        for (record, tracks) in playlists { try await library.write { try $0.replaceTracks(ofPlaylist: record.id, with: tracks, revision: record.lastModified) } }
    }
}
