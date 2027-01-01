import Foundation
import Store
import Testing

@testable import AppCore
@testable import EngineTestSupport

/// Las reglas de la mezcla, con el azar fijado.
@Suite("Elegir una mezcla de la biblioteca")
struct LibraryMixTests {
    private static let genres = ["Rock", "Pop", "Jazz", "Clásica", "Electrónica"]

    /// Biblioteca inventada: `artists` artistas de un solo género cada uno, con años parecidos dentro de él.
    static func library(songs count: Int = 1_000, artists: Int = 100) -> [LibraryMixSong] {
        (0..<count).map { index in
            let artist = index % artists, genre = artist % genres.count
            return LibraryMixSong(
                id: "i.\(index)", title: "Tema \(index)", artist: "Artista \(artist)", genre: genres[genre], year: 1970 + genre * 10 + index % 7,
                addedOrder: (index * 37) % count, durationInMillis: 200_000, catalogID: "\(9_000 + index)"
            )
        }
    }

    private func start(_ songs: [LibraryMixSong], _ playlists: [LibraryMixPlaylist] = [], past: LibraryMix.Past = .init(), seed: UInt64) -> LibraryMix.Batch? {
        var random = SeededRNG(state: seed)
        return LibraryMix(LibraryMixSource(songs: songs, playlists: playlists)).start(after: past, using: &random)
    }

    private func artists(_ ids: [String], in songs: [LibraryMixSong]) -> [String] {
        let byID = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0.artist) })
        return ids.map { byID[$0]! }
    }

    @Test("Con el mismo azar sale la misma mezcla, de cuarenta canciones distintas que empieza por la elegida")
    func isRepeatable() throws {
        let songs = Self.library(), one = try #require(start(songs, seed: 7))
        #expect(one == start(songs, seed: 7) && one != start(songs, seed: 8))
        #expect(one.songs.count == LibraryMix.length && Set(one.songs).count == one.songs.count && one.songs.first == one.seed)
    }

    @Test("Las que siguen pegan con la primera: casi todas de su género", arguments: 0..<20 as Range<UInt64>)
    func matches(seed: UInt64) throws {
        let songs = Self.library(), genre = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0.genre) })
        let mix = try #require(start(songs, seed: seed))
        #expect(mix.songs.count { genre[$0] == genre[mix.seed] } >= 36)
    }

    @Test("Un artista no sale más de tres veces, y entre dos suyas van cuatro de otros", arguments: 0..<20 as Range<UInt64>)
    func spreadsArtists(seed: UInt64) throws {
        let songs = Self.library(), mix = try #require(start(songs, seed: seed)), names = artists(mix.songs, in: songs)
        #expect(Dictionary(grouping: names, by: \.self).values.allSatisfy { $0.count <= LibraryMix.maximumPerArtist })
        for index in names.indices { #expect(!names[(index + 1)...].prefix(LibraryMix.artistGap).contains(names[index]), "\(index)") }
    }

    @Test("Un artista que llena la biblioteca no sale seguido mientras haya con quién alternarlo", arguments: 0..<20 as Range<UInt64>)
    func alternatesADominantArtist(seed: UInt64) throws {
        // Diez suyas y diez de otros: solo cabe una de cada.
        let songs = (0..<20).map { LibraryMixSong(id: "i.\($0)", title: "Tema \($0)", artist: $0 < 10 ? "Ana" : "Otro \($0)", genre: "Pop") }
        let mix = try #require(start(songs, seed: seed)), names = artists(mix.songs, in: songs)
        #expect(names.count == 20)
        // La primera es la elegida: si no es de Ana, detrás quedan diez suyas entre nueve de otros, y también caben.
        #expect(!zip(names, names.dropFirst()).contains { $0 == "Ana" && $1 == "Ana" }, "\(names)")
    }

    @Test("Quien canta con otro también cuenta: ni en la firma ni como invitado sale dos veces seguidas", arguments: 0..<10 as Range<UInt64>)
    func collaborations(seed: UInt64) throws {
        #expect(LibraryMix.guests(in: "Faro (feat. Ana & Eva)") == ["ana", "eva"] && LibraryMix.guests(in: "Defeat") == [])
        let songs = (0..<60).map { index in
            switch index % 6 {
            case 0: LibraryMixSong(id: "i.\(index)", title: "Tema \(index)", artist: "Ana", genre: "Pop")
            case 1: LibraryMixSong(id: "i.\(index)", title: "Tema \(index)", artist: "Bea \(index) & Ana", genre: "Pop")
            case 2: LibraryMixSong(id: "i.\(index)", title: "Tema \(index) (feat. ANA)", artist: "Carla \(index)", genre: "Pop")
            default: LibraryMixSong(id: "i.\(index)", title: "Tema \(index)", artist: "Otro \(index)", genre: "Pop")
            }
        }
        let withAna = Set(songs.indices.filter { $0 % 6 < 3 }.map { "i.\($0)" })
        let mix = try #require(start(songs, seed: seed)).songs
        #expect(!zip(mix, mix.dropFirst()).contains { withAna.contains($0) && withAna.contains($1) })
    }

    @Test("La misma canción no sale dos veces, aunque esté en el disco, en un recopilatorio y remasterizada", arguments: 0..<10 as Range<UInt64>)
    func sameRecording(seed: UInt64) throws {
        let songs = (0..<30).flatMap { index in
            ["", " (feat. Eva)", " (Remastered 2011)", " [Deluxe]"].enumerated().map { LibraryMixSong(id: "i.\(index).\($0)", title: "Tema \(index)\($1)", artist: "Artista \(index)", genre: "Pop") }
        }
        let mix = try #require(start(songs, seed: seed)).songs
        #expect(mix.count == 30 && Set(mix.map { $0.split(separator: ".")[1] }).count == 30)
    }

    @Test("Diez mezclas seguidas empiezan por diez artistas distintos y apenas repiten canciones")
    func variety() throws {
        let songs = Self.library(songs: 3_000, artists: 300)
        var memory = LibraryMixer.Memory(), previous: [Set<String>] = [], openers: [String] = []
        for turn in 0..<10 {
            let mix = try #require(start(songs, past: .init(stale: Set(memory.songs), seeds: memory.seeds), seed: UInt64(turn)))
            #expect(previous.last?.contains(mix.seed) != true)
            #expect((previous.last?.intersection(mix.songs).count ?? 0) <= 4, "vuelta \(turn)")
            openers += artists([mix.seed], in: songs)
            previous.append(Set(mix.songs))
            memory.add(mix)
        }
        for index in openers.indices { #expect(!openers[(index + 1)...].prefix(5).contains(openers[index])) }
    }

    @Test("No la abre ninguno de los artistas de las cinco últimas", arguments: 0..<40 as Range<UInt64>)
    func recentOpeners(seed: UInt64) throws {
        // Diez artistas, y ninguna canción reciente: solo lo impide la regla de los artistas.
        let songs = Self.library(songs: 500, artists: 10), past = LibraryMix.Past(seeds: (0..<5).map { "i.\($0)" })
        let mix = try #require(start(songs, past: past, seed: seed))
        #expect(!(0..<5).map { "Artista \($0)" }.contains(artists([mix.seed], in: songs)[0]))
    }

    @Test("No la abre ninguno de los artistas de las cinco últimas, aunque en una biblioteca pequeña ya haya salido todo", arguments: [150, 200])
    func openersInASmallLibrary(count: Int) throws {
        let songs = Self.library(songs: count, artists: 12)
        var memory = LibraryMixer.Memory(), openers: [String] = []
        for turn in 0..<40 {
            let mix = try #require(start(songs, past: .init(stale: Set(memory.songs), seeds: memory.seeds), seed: UInt64(turn)))
            openers += artists([mix.seed], in: songs)
            memory.add(mix)
        }
        for index in openers.indices { #expect(!openers[(index + 1)...].prefix(5).contains(openers[index]), "\(index)") }
    }

    @Test("Con menos de cinco artistas, al menos no la abre el de la última", arguments: [6, 60])
    func openersWithFewArtists(count: Int) throws {
        let songs = Self.library(songs: count, artists: 3)
        var memory = LibraryMixer.Memory(), openers: [String] = []
        for turn in 0..<40 {
            let mix = try #require(start(songs, past: .init(stale: Set(memory.songs), seeds: memory.seeds), seed: UInt64(turn)))
            openers += artists([mix.seed], in: songs)
            memory.add(mix)
        }
        #expect(!zip(openers, openers.dropFirst()).contains { $0 == $1 }, "\(openers)")
    }

    @Test("Lo que se acaba de oír sale menos, también si se puso desde el catálogo", arguments: [false, true])
    func justHeard(fromCatalog: Bool) throws {
        // Todas pegan igual: sin restar nada, la mitad de cada mezcla sería de lo ya oído.
        let songs = (0..<200).map { LibraryMixSong(id: "i.\($0)", title: "Tema \($0)", artist: "Artista \($0)", genre: "Pop", year: 2000, catalogID: "\(9_000 + $0)") }
        let heard = songs.prefix(100), past = LibraryMix.Past(stale: Set(heard.map { fromCatalog ? $0.catalogID! : $0.id })), ids = Set(heard.map(\.id))
        for seed in 0..<10 as Range<UInt64> {
            let mix = try #require(start(songs, past: past, seed: seed))
            #expect(!ids.contains(mix.seed) && ids.intersection(mix.songs).count <= 6, "\(ids.intersection(mix.songs).count)")
        }
    }

    @Test("La primera es del gusto del usuario: las favoritas y los artistas de los que guarda mucho salen más")
    func taste() throws {
        // La mitad son sueltas; de Ana hay cien, y cinco favoritas.
        let songs = (0..<200).map { LibraryMixSong(id: "i.\($0)", title: "Tema \($0)", artist: $0 < 100 ? "Ana" : "Suelto \($0)", genre: "Pop", year: 2000, isFavorite: $0 >= 195) }
        let mix = LibraryMix(LibraryMixSource(songs: songs))
        var random = SeededRNG(state: 11)
        let openers = (0..<400).compactMap { _ in mix.start(using: &random)?.seed }.compactMap { Int($0.dropFirst(2)) }
        let ana = openers.count { $0 < 100 }, loose = openers.count { (100..<195).contains($0) }, favorites = openers.count { $0 >= 195 }
        #expect(ana > loose * 2, "\(ana) y \(loose)")
        #expect(Double(favorites) / 5 > Double(loose) / 95 * 4, "\(favorites) y \(loose)")
    }

    @Test("Estar juntas en una playlist acerca; en una enorme, no tanto")
    func playlists() throws {
        let songs = (0..<400).map { LibraryMixSong(id: "i.\($0)", title: "Tema \($0)", artist: "Artista \($0)", genre: "Pop") }
        func together(size: Int) -> Int {
            (0..<30).reduce(0) { total, seed in
                guard let mix = start(songs, [LibraryMixPlaylist(size: size, isOwn: true, songs: Array(0..<60))], seed: UInt64(seed)), let first = Int(mix.seed.dropFirst(2)), first < 60 else { return total }
                return total + mix.songs.count { Int($0.dropFirst(2))! < 60 }
            }
        }
        #expect(together(size: 60) > together(size: 1_000) * 2)
    }

    @Test("Entre canciones del mismo género salen más las de años parecidos")
    func years() throws {
        // Mitad y mitad: sin contar el año, sería la mitad de cada mezcla.
        let songs = (0..<400).map { LibraryMixSong(id: "i.\($0)", title: "Tema \($0)", artist: "Artista \($0)", genre: "Pop", year: $0 % 2 == 0 ? 1970 : 2020) }
        let near = try (0..<30 as Range<UInt64>).reduce(0) { total, seed in
            let numbers = try #require(start(songs, seed: seed)).songs.map { Int($0.dropFirst(2))! }
            return total + numbers.dropFirst().count { $0 % 2 == numbers[0] % 2 }
        }
        #expect(Double(near) / (30 * 39) > 0.7, "\(near)")
    }

    @Test("Y las que se añadieron por la misma época")
    func addedTogether() throws {
        // Añadidas de dos tirones, muy separados. Lo de añadida hace poco cuenta para el gusto, así que se mira desde los dos.
        let songs = (0..<400).map { LibraryMixSong(id: "i.\($0)", title: "Tema \($0)", artist: "Artista \($0)", genre: "Pop", year: 2000, addedOrder: $0 < 200 ? 9_000 + $0 / 20 : 10_000 + $0 / 20) }
        let mix = LibraryMix(LibraryMixSource(songs: songs))
        var random = SeededRNG(state: 4), near = [0, 0], all = [0, 0]
        for _ in 0..<200 {
            let numbers = try #require(mix.start(using: &random)).songs.map { Int($0.dropFirst(2))! / 200 }
            near[numbers[0]] += numbers.dropFirst().count { $0 == numbers[0] }
            all[numbers[0]] += numbers.count - 1
        }
        for half in 0...1 { #expect(Double(near[half]) / Double(all[half]) > 0.58, "\(near) de \(all)") }
    }

    @Test("Dos géneros que comparten artistas se parecen más que dos que no")
    func relatedGenres() throws {
        // Veinte del género de la primera, y para llenar hay cincuenta de un género hermano y cincuenta de otro ajeno.
        let songs = (0..<130).map { index -> LibraryMixSong in
            let (genre, artist) = index < 20 ? ("Rock", index) : index < 75 ? ("Alternativa", index % 55) : ("Ópera", 1_000 + index)
            return LibraryMixSong(id: "i.\(index)", title: "Tema \(index)", artist: "Artista \(artist)", genre: genre)
        }
        var random = SeededRNG(state: 3), related = 0, unrelated = 0
        let mix = LibraryMix(LibraryMixSource(songs: songs))
        for _ in 0..<100 {
            guard let batch = mix.start(using: &random), let first = Int(batch.seed.dropFirst(2)), first < 20 else { continue }
            let numbers = batch.songs.map { Int($0.dropFirst(2))! }
            related += numbers.count { (20..<75).contains($0) }
            unrelated += numbers.count { $0 >= 75 }
        }
        #expect(related > unrelated * 3, "\(related) y \(unrelated)")
    }

    @Test("Con una biblioteca pequeña suena entera, y con dos canciones se alternan")
    func smallLibraries() throws {
        #expect(start([], seed: 1) == nil)
        for count in [1, 2, 5, 12] {
            let songs = Self.library(songs: count, artists: 3)
            let mix = try #require(start(songs, seed: 1))
            #expect(mix.songs.count == count && Set(mix.songs).count == count)
        }
        // Una introducción de 20 segundos no sale si hay de sobra, pero sí si no hay otra cosa.
        let short = LibraryMixSong(id: "corta", title: "Intro", artist: "Ana", genre: "Pop", durationInMillis: 20_000)
        #expect(start([short], seed: 1)?.songs == ["corta"])
        #expect((0..<20).allSatisfy { start(Self.library(songs: 45) + [short], seed: $0)?.songs.contains("corta") == false })

        var memory = LibraryMixer.Memory(), openers: [String] = []
        for turn in 0..<6 {
            let mix = try #require(start(Self.library(songs: 2, artists: 2), past: .init(stale: Set(memory.songs), seeds: memory.seeds), seed: UInt64(turn)))
            openers.append(mix.seed)
            memory.add(mix)
        }
        #expect(!zip(openers, openers.dropFirst()).contains { $0 == $1 }, "dos veces seguidas no es la misma")
    }

    @Test("Sigue sin repetir ninguna hasta que se acaban, y sin juntar un artista con lo último de la cola")
    func goesOn() throws {
        let songs = Self.library(songs: 300, artists: 60), mix = LibraryMix(LibraryMixSource(songs: songs))
        var random = SeededRNG(state: 5), batch = try #require(mix.start(using: &random)), all = batch.songs, rounds = 0
        while let more = mix.more(like: batch.seed, after: .init(used: Set(all), seeds: [batch.seed], tail: Array(all.suffix(4))), using: &random) {
            let joint = artists(all.suffix(1) + more.songs.prefix(1), in: songs)
            #expect(joint[0] != joint[1])
            all += more.songs
            batch = more
            rounds += 1
            try #require(rounds < 50)
        }
        #expect(all.count == 300 && Set(all).count == 300)
    }

    /// Las cifras con una biblioteca de verdad, sin enseñar nada de ella: `PRESTO_MIX_DB=/copia.sqlite`. Nunca la de la app:
    /// al abrirla se podría migrar.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PRESTO_MIX_DB"] != nil))
    func figures() throws {
        let library = LocalStore.open(at: URL(filePath: ProcessInfo.processInfo.environment["PRESTO_MIX_DB"]!)).library
        let source = try library.mixSource(), byID = Dictionary(uniqueKeysWithValues: source.songs.map { ($0.id, $0) })
        let mix = LibraryMix(source)
        var random = SeededRNG(state: 2026), memory = LibraryMixer.Memory(), sameGenre: [Int] = [], artistCounts: [Int] = [], overlaps: [Int] = [], spans: [Int] = [], openers: Set<String> = [], genres: [String: Int] = [:]
        var last: Set<String> = [], adjacent = 0
        for _ in 0..<200 {
            let batch = try #require(mix.start(after: .init(stale: Set(memory.songs), seeds: memory.seeds), using: &random))
            let songs = batch.songs.map { byID[$0]! }, first = songs[0]
            sameGenre.append(songs.count { $0.genre == first.genre } * 100 / songs.count)
            artistCounts.append(Set(songs.map(\.artistKey)).count)
            overlaps.append(last.intersection(batch.songs).count)
            let years = songs.compactMap { song in first.year.flatMap { year in song.year.map { abs($0 - year) } } }.sorted()
            spans.append(years[years.count / 2])
            adjacent += zip(songs, songs.dropFirst()).count { $0.artistKey == $1.artistKey }
            openers.insert(first.artistKey)
            genres[first.genre ?? "", default: 0] += 1
            last = Set(batch.songs)
            memory.add(batch)
        }
        func summary(_ values: [Int]) -> String { let sorted = values.sorted(); return "mín. \(sorted[0]) · una de cada diez, hasta \(sorted[sorted.count / 10]) · mediana \(sorted[sorted.count / 2]) · máx. \(sorted.last!)" }
        print("canciones \(source.songs.count) · playlists \(source.playlists.count)")
        print("del género de la primera, %: \(summary(sameGenre))")
        print("artistas distintos: \(summary(artistCounts)) · seguidos: \(adjacent)")
        print("años de distancia (mediana de cada mezcla): \(summary(spans))")
        print("repetidas de la mezcla anterior: \(summary(overlaps))")
        print("artistas que abren 200 mezclas: \(openers.count) · géneros: \(genres.count) · el más frecuente, \(genres.values.max()! / 2) %")
    }
}
