import Foundation
import Store

/// Elige una mezcla de canciones de la biblioteca que pegan entre sí. Es lógica pura: ni disco, ni red, ni reloj, y el
/// azar se lo da quien la usa.
///
/// Las reglas, en claro y con sus porqués, en `docs/fases/fase-10-mezcla.md`.
struct LibraryMix {
    /// Canciones de la mezcla al ponerla, y las que se añaden cada vez que se está acabando.
    static let length = 40, refill = 25

    /// Cuánto cuenta cada cosa que dos canciones tienen en común. Todas suman 1,35.
    enum Weight {
        static let genre = 0.45, playlists = 0.35, collaboration = 0.2, year = 0.15, added = 0.1, taste = 0.1
    }
    /// Desde aquí, una canción acompaña bien a la primera: el mismo género y algo más.
    static let goodCompany = 0.5
    /// El azar: con más, la mezcla varía más y pega menos.
    static let temperature = 0.08
    /// Canciones de un mismo artista en cada tanda, y cuántas de otros van entre dos suyas.
    static let maximumPerArtist = 3, artistGap = 4
    /// Lo que se deja de contar con una canción que ha salido en las últimas mezclas o que se acaba de oír.
    static let staleness = 0.35
    /// Primeras canciones que se prueban hasta dar con una bien acompañada.
    static let seedAttempts = 12
    /// Menos es una introducción o un corte; más, una sesión entera.
    static let durations = 60_000...900_000

    /// Lo que se sabe de antes.
    struct Past {
        /// Las que ya están en esta mezcla: no vuelven a salir.
        var used: Set<String> = []
        /// Las de las últimas mezclas y las que se acaban de oír: salen menos. Valen el identificador de la biblioteca y el
        /// del catálogo, que es el que lleva lo que se ha puesto desde un álbum de Apple Music o una playlist.
        var stale: Set<String> = []
        /// Las que han abierto las últimas mezclas, la más reciente al final.
        var seeds: [String] = []
        /// Las últimas de la cola: no se sigue con uno de sus artistas.
        var tail: [String] = []
    }

    struct Batch: Equatable {
        /// La canción a la que se parecen las demás.
        var seed: String
        var songs: [String]
    }

    private let songs: [LibraryMixSong]
    private let artists: [[Int]]
    /// Qué grabación es cada una: la del disco y la del recopilatorio son la misma.
    private let recordings: [String]
    private let genres: [Int?]
    private let genreAffinity: [[Double]]
    /// Con quién ha firmado alguna canción cada artista.
    private let partners: [Set<Int>]
    private let lists: [[(list: Int, weight: Double)]]
    private let taste: [Double]
    private let newest: Double
    private let places: [String: Int]

    init(_ source: LibraryMixSource) {
        // Con pocas canciones, mejor una introducción que nada.
        let proper = source.songs.indices.filter { source.songs[$0].durationInMillis.map(Self.durations.contains) ?? true }
        let kept = proper.count >= Self.length ? proper : Array(source.songs.indices)
        songs = kept.map { source.songs[$0] }
        places = Dictionary(zip(songs.map(\.id), songs.indices)) { first, _ in first }
        newest = Double(max(1, songs.compactMap(\.addedOrder).max() ?? 1))

        // Los artistas de cada firma. Casi todas se repiten: se separan una sola vez.
        var numbers: [String: Int] = [:], signatures: [String: [Int]] = [:]
        func number(_ name: String) -> Int {
            if let known = numbers[name] { return known }
            numbers[name] = numbers.count
            return numbers.count - 1
        }
        var artists: [[Int]] = [], recordings: [String] = []
        for song in songs {
            let signature = signatures[song.artistKey] ?? LibraryMapper.names(in: song.artist).map(Self.key).filter { !$0.isEmpty }.map(number)
            signatures[song.artistKey] = signature
            // Mirar primero la clave, que ya va sin mayúsculas ni signos, ahorra leer miles de títulos.
            let guests = song.titleKey.contains(" feat ") || song.titleKey.contains(" ft ") ? Self.guests(in: song.title) : []
            artists.append(Array(Set(signature + guests.map(number))))
            recordings.append("\(Self.recording(song)) \(signature.first ?? -1)")
        }
        (self.artists, self.recordings) = (artists, recordings)

        var genreNumbers: [String: Int] = [:]
        genres = songs.map { song in
            song.genre.map { name in
                if let known = genreNumbers[name] { return known }
                genreNumbers[name] = genreNumbers.count
                return genreNumbers.count - 1
            }
        }
        var partners = Array(repeating: Set<Int>(), count: numbers.count), genresOfArtist = Array(repeating: Set<Int>(), count: numbers.count), counts = Array(repeating: 0, count: numbers.count)
        for (index, names) in artists.enumerated() {
            for name in names {
                counts[name] += 1
                if let genre = genres[index] { genresOfArtist[name].insert(genre) }
                if names.count > 1 { partners[name].formUnion(names.filter { $0 != name }) }
            }
        }
        self.partners = partners
        genreAffinity = Self.affinity(genresOfArtist, count: genreNumbers.count)

        var lists = Array(repeating: [(list: Int, weight: Double)](), count: songs.count), isInOwn = Array(repeating: false, count: songs.count)
        let position = Dictionary(uniqueKeysWithValues: zip(kept, kept.indices))
        for (number, list) in source.playlists.enumerated() {
            // Coincidir en una de 20 canciones dice mucho más que en una de 500.
            let weight = (list.isOwn ? 1 : 0.7) / (1 + Double(list.size) / 50)
            for song in list.songs.compactMap({ position[$0] }) {
                lists[song].append((number, weight))
                if list.isOwn { isInOwn[song] = true }
            }
        }
        self.lists = lists
        taste = songs.indices.map { [songs, newest] index in
            let song = songs[index]
            // De quien se guardan muchas canciones, gusta. Con 60 ya no cuenta más.
            let saved = min(1, log2(Double(artists[index].map { counts[$0] }.max() ?? 1)) / 6)
            let recent = Double(song.addedOrder ?? 0) / newest
            let marked: Double = (song.isFavorite ? 0.4 : 0) + (isInOwn[index] ? 0.2 : 0)
            return marked + 0.25 * saved + 0.15 * recent
        }
    }

    var isEmpty: Bool { songs.isEmpty }

    // MARK: Elegir

    /// Una mezcla nueva. `nil` si no hay ninguna canción.
    func start(after past: Past = Past(), length: Int = Self.length, using random: inout some RandomNumberGenerator) -> Batch? {
        batch(seed: nil, past, length: length, using: &random)
    }

    /// Más canciones para una mezcla que se acaba: del mismo aire mientras las haya y, si no, con otra canción de la que
    /// tirar. `nil` si ya han salido todas: no se repite ninguna.
    func more(like seed: String, after past: Past, length: Int = Self.refill, using random: inout some RandomNumberGenerator) -> Batch? {
        batch(seed: places[seed], past, length: length, using: &random)
    }

    private func batch(seed: Int?, _ past: Past, length: Int, using random: inout some RandomNumberGenerator) -> Batch? {
        let usedRecordings = Set(past.used.compactMap { places[$0] }.map { recordings[$0] })
        let free = songs.indices.filter { !past.used.contains(songs[$0].id) && !usedRecordings.contains(recordings[$0]) }
        guard !free.isEmpty, length > 0 else { return nil }
        let tail = past.tail.compactMap { places[$0] }

        if let seed {
            let scores = scores(of: free, like: seed)
            if scores.count(where: { $0 >= Self.goodCompany }) >= min(length, free.count) {
                let chosen = choose(length, from: free, scores: scores, stale: past.stale, using: &random)
                return Batch(seed: songs[seed].id, songs: arranged(chosen, after: tail).map { songs[$0].id })
            }
        }
        let first = newSeed(among: free, past, length: length, using: &random)
        let rest = free.filter { $0 != first && recordings[$0] != recordings[first] }
        let chosen = choose(length - 1, from: rest, scores: scores(of: rest, like: first), stale: past.stale, with: first, using: &random)
        return Batch(seed: songs[first].id, songs: ([first] + arranged(chosen, after: tail + [first])).map { songs[$0].id })
    }

    /// Una canción del gusto del usuario, al azar entre todas, que no se parezca a las que abrieron las últimas mezclas y
    /// que tenga con quién ir. Si ninguna de las que se prueban está bien acompañada, la que más.
    private func newSeed(among free: [Int], _ past: Past, length: Int, using random: inout some RandomNumberGenerator) -> Int {
        let last = past.seeds.suffix(20).compactMap { places[$0] }, recentSeeds = Set(last), recentArtists = Set(last.suffix(5).flatMap { artists[$0] })
        let tailArtists = Set(past.tail.compactMap { places[$0] }.flatMap { artists[$0] }), lastArtists = Set(last.last.map { artists[$0] } ?? [])
        func isApart(_ song: Int, from others: Set<Int>) -> Bool { !artists[song].contains { others.contains($0) || tailArtists.contains($0) } }
        // Lo que se pide se va soltando si la biblioteca no da para tanto: primero, que no haya salido hace poco, que en una
        // pequeña les pasa a todas; lo último, no repetir la de la vez anterior.
        let rules: [(Int) -> Bool] = [
            { song in !recentSeeds.contains(song) && isApart(song, from: recentArtists) && !isStale(song, past.stale) },
            { song in !recentSeeds.contains(song) && isApart(song, from: recentArtists) },
            { song in !recentSeeds.contains(song) && isApart(song, from: lastArtists) },
            { song in isApart(song, from: lastArtists) },
            { song in !recentSeeds.contains(song) && isApart(song, from: []) },
            { song in !recentSeeds.contains(song) },
            { song in song != last.last },
        ]
        let candidates = rules.lazy.map { free.filter($0) }.first { !$0.isEmpty } ?? free
        let keys = candidates.map { log(0.02 + taste[$0] * taste[$0]) + Self.noise(&random) }
        let drawn = candidates.indices.sorted { keys[$0] > keys[$1] }.prefix(Self.seedAttempts).map { candidates[$0] }
        let wanted = min(length, free.count) - 1
        var best = (song: drawn[0], company: -1)
        for song in drawn {
            let company = scores(of: free, like: song).count { $0 >= Self.goodCompany } - 1
            if company >= wanted { return song }
            if company > best.company { best = (song, company) }
        }
        return best.song
    }

    private func isStale(_ song: Int, _ stale: Set<String>) -> Bool {
        stale.contains(songs[song].id) || songs[song].catalogID.map(stale.contains) ?? false
    }

    /// Al azar, pero cuanto más pega una canción más fácil es que salga.
    private func choose(_ length: Int, from candidates: [Int], scores: [Double], stale: Set<String>, with first: Int? = nil, using random: inout some RandomNumberGenerator) -> [Int] {
        guard length > 0 else { return [] }
        let keys = candidates.indices.map { index in
            (scores[index] - (isStale(candidates[index], stale) ? Self.staleness : 0)) / Self.temperature + Self.noise(&random)
        }
        var chosen: [Int] = [], spare: [Int] = [], taken: Set<String> = [], counts: [Int: Int] = [:]
        for artist in first.map({ artists[$0] }) ?? [] { counts[artist] = 1 }
        for index in candidates.indices.sorted(by: { keys[$0] > keys[$1] }) {
            let song = candidates[index]
            guard taken.insert(recordings[song]).inserted else { continue }
            if artists[song].contains(where: { counts[$0, default: 0] >= Self.maximumPerArtist }) {
                spare.append(song)
                continue
            }
            for artist in artists[song] { counts[artist, default: 0] += 1 }
            chosen.append(song)
            if chosen.count == length { return chosen }
        }
        // No hay bastantes artistas: antes repetirlos que quedarse corta.
        return chosen + spare.prefix(length - chosen.count)
    }

    /// Las mismas canciones, con las de cada artista repartidas.
    private func arranged(_ chosen: [Int], after previous: [Int]) -> [Int] {
        var rest = chosen, result: [Int] = [], last = previous.suffix(Self.artistGap).map { Set(artists[$0]) }, left: [Int: Int] = [:]
        for artist in chosen.flatMap({ artists[$0] }) { left[artist, default: 0] += 1 }
        while !rest.isEmpty {
            func isFree(_ song: Int, _ gap: Int) -> Bool { !artists[song].contains { artist in last.suffix(gap).contains { $0.contains(artist) } } }
            // Si uno ocupa más de la mitad de lo que queda, o va ya, o al final saldría seguido.
            let crowded = Set(left.filter { $0.value * 2 > rest.count }.keys)
            let index = (crowded.isEmpty ? nil : rest.indices.first { isFree(rest[$0], 1) && artists[rest[$0]].contains(where: crowded.contains) })
                ?? (1...Self.artistGap).reversed().lazy.compactMap { gap in rest.indices.first { isFree(rest[$0], gap) } }.first ?? 0
            let song = rest.remove(at: index)
            for artist in artists[song] { left[artist, default: 1] -= 1 }
            result.append(song)
            last = Array((last + [Set(artists[song])]).suffix(Self.artistGap))
        }
        return repaired(result, after: Array(previous.suffix(Self.artistGap)))
    }

    /// Al ir de una en una, las últimas pueden quedar más juntas de la cuenta: se cambian por otras de más arriba si así
    /// hay menos cerca de otra de su artista.
    private func repaired(_ songs: [Int], after previous: [Int]) -> [Int] {
        var order = previous + songs
        /// Lo que molestan las de su artista que tiene a los lados: seguidas, mucho más que a tres canciones.
        func clash(at place: Int) -> Int {
            (max(0, place - Self.artistGap)...min(order.count - 1, place + Self.artistGap)).reduce(0) { total, other in
                guard other != place, artists[order[other]].contains(where: artists[order[place]].contains) else { return total }
                let distance = abs(other - place)
                return total + (distance == 1 ? 100 : Self.artistGap + 1 - distance)
            }
        }
        for place in order.indices.dropFirst(previous.count) where clash(at: place) > 0 {
            var best = (place: place, gain: 0)
            for other in order.indices.dropFirst(previous.count) where other != place {
                let before = clash(at: place) + clash(at: other)
                order.swapAt(place, other)
                let gain = before - clash(at: place) - clash(at: other)
                order.swapAt(place, other)
                if gain > best.gain { best = (other, gain) }
            }
            order.swapAt(place, best.place)
        }
        return Array(order.dropFirst(previous.count))
    }

    // MARK: Cuánto pegan

    private func scores(of candidates: [Int], like seed: Int) -> [Double] {
        let year = songs[seed].year.map(Double.init), added = songs[seed].addedOrder.map(Double.init), names = Set(artists[seed])
        let friends = artists[seed].reduce(into: names) { $0.formUnion(partners[$1]) }
        let shared = Dictionary(uniqueKeysWithValues: lists[seed].map { ($0.list, $0.weight) })
        return candidates.map { song in
            var score = Weight.taste * taste[song]
            if let own = genres[seed], let other = genres[song] { score += Weight.genre * genreAffinity[own][other] }
            if let year, let other = songs[song].year { score += Weight.year * exp(-abs(year - Double(other)) / 6) }
            if let added, let other = songs[song].addedOrder { score += Weight.added * exp(-abs(added - Double(other)) / (newest * 0.05)) }
            if artists[song].contains(where: friends.contains) { score += Weight.collaboration }
            if !shared.isEmpty { score += Weight.playlists * min(1, lists[song].reduce(0) { $0 + (shared[$1.list] ?? 0) }) }
            return score
        }
    }

    /// Dos géneros se parecen si en la biblioteca los comparten los mismos artistas. Así no hace falta una tabla, que
    /// además tendría que estar en el idioma de la cuenta.
    private static func affinity(_ genresOfArtist: [Set<Int>], count: Int) -> [[Double]] {
        var together = Array(repeating: Array(repeating: 0.0, count: count), count: count)
        for genres in genresOfArtist { for one in genres { for other in genres { together[one][other] += 1 } } }
        return (0..<count).map { one in
            (0..<count).map { other in one == other ? 1 : min(0.8, 2 * together[one][other] / max(1, (together[one][one] * together[other][other]).squareRoot())) }
        }
    }

    /// Para elegir al azar con pesos basta con sumar este ruido a cada uno y quedarse con los mayores (Gumbel).
    private static func noise(_ random: inout some RandomNumberGenerator) -> Double { -log(-log(Double.random(in: 1e-12..<1, using: &random))) }

    // MARK: Nombres

    private static func key(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Los invitados que van en el título: «Faro (feat. Ana & Eva)».
    static func guests(in title: String) -> [String] {
        guard let start = title.range(of: "feat. ", options: .caseInsensitive) ?? title.range(of: "(ft. ", options: .caseInsensitive) else { return [] }
        let names = title[start.upperBound...].prefix { $0 != ")" && $0 != "]" }
        return LibraryMapper.names(in: String(names)).map(key).filter { !$0.isEmpty }
    }

    /// El título sin los invitados.
    private static func recording(_ song: LibraryMixSong) -> Substring {
        guard let start = song.titleKey.range(of: " feat ") else { return song.titleKey[...] }
        return song.titleKey[..<start.lowerBound]
    }
}
