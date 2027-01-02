import Foundation

/// Por qué se ordena una lista.
public struct ListSort: Hashable, Sendable {
    public enum Field: String, CaseIterable, Sendable {
        case title, artist, album, genre, time, favorite, plays

        /// De estas interesa antes lo que más tiene: las favoritas y lo más escuchado.
        var startsReversed: Bool { self == .favorite || self == .plays }
        /// Lo que no llega con las canciones y hay que preguntar aparte. `nil`: nada.
        var facts: SongFacts.Kind? {
            switch self {
            case .favorite: .favorites
            case .plays: .plays
            case .title, .artist, .album, .genre, .time: nil
            }
        }
    }

    public var field: Field
    public var isReversed = false

    public init(_ field: Field, reversed: Bool = false) {
        self.field = field
        isReversed = reversed
    }

    /// Como se guarda: «artist», «-artist».
    var code: String { (isReversed ? "-" : "") + field.rawValue }

    init?(code: String) {
        let isReversed = code.hasPrefix("-")
        guard let field = Field(rawValue: String(code.dropFirst(isReversed ? 1 : 0))) else { return nil }
        self.init(field, reversed: isReversed)
    }
}

/// Lo que el usuario ha pedido para la lista de una página: su orden y lo que se busca en ella.
struct ListRequest: Equatable, Sendable {
    /// `nil`: el de la página.
    var sort: ListSort?
    var filter = ""

    var isFiltering: Bool { filter.contains { !$0.isWhitespace } }
    /// La lista, tal como viene.
    var isPlain: Bool { sort == nil && !isFiltering }
}

/// El orden y lo buscado con los que se ve una lista, para poner igual lo que falte por llegar de ella.
public struct ListArrangement: Sendable {
    var request = ListRequest()
    var natural: ListSort?
    /// Lo que se ve es la lista entera.
    public internal(set) var isWhole = true
    var facts = SongFacts()

    /// Solo se ha buscado en ella: lo que llegue va detrás de lo que hay.
    public var keepsOrder: Bool { request.sort == nil }

    @concurrent
    public func applied(to content: PageContent) async -> PageContent {
        var index = ListIndex(content, natural: natural, facts: facts)
        return index.list(request)
    }
}

/// Qué se le puede pedir a la lista de cada página.
struct ListAbilities: Equatable, Sendable {
    /// Por qué se puede ordenar. Vacío: por nada.
    let fields: [ListSort.Field]
    /// El orden en el que ya viene, si es uno de ellos. Una playlist trae el suyo, que no es ninguno.
    let natural: ListSort?
    /// Se puede buscar en ella.
    let canFilter: Bool
    /// Clave con la que se recuerda el orden. `nil`: dura lo que la página en el historial.
    let memory: String?

    init(_ route: Route) {
        switch route {
        case .librarySongs: self.init(ListSort.Field.allCases, natural: ListSort(.title), memory: "songs")
        case .libraryAlbums: self.init([.title, .artist], natural: ListSort(.title), memory: "albums")
        case .libraryArtists: self.init([.title], natural: ListSort(.title), memory: "artists")
        case .playlist: self.init([.title, .artist, .album, .time])
        // Un álbum se lee en su orden.
        case .album, .recentlyAdded, .libraryPlaylists, .libraryMusicVideos, .madeForYou, .pins: self.init([])
        default: self.init([], canFilter: false)
        }
    }

    private init(_ fields: [ListSort.Field], natural: ListSort? = nil, canFilter: Bool = true, memory: String? = nil) {
        (self.fields, self.natural, self.canFilter, self.memory) = (fields, natural, canFilter, memory)
    }

    /// Lo que se pide al pulsar la cabecera de una columna: esa, de la A a la Z (o de más a menos, según lo que sea); otra
    /// vez, al revés; y otra más, el orden de la página si es suyo. Por lo que no se puede, nada cambia.
    func sort(afterPressing field: ListSort.Field, from current: ListSort?) -> ListSort? {
        guard fields.contains(field) else { return current }
        let first = ListSort(field, reversed: field.startsReversed)
        guard let shown = current ?? natural, shown.field == field else { return normalized(first) }
        if shown == first { return normalized(ListSort(field, reversed: !first.isReversed)) }
        return natural == nil ? nil : normalized(first)
    }

    /// El orden que ya trae la página no es pedir nada.
    func normalized(_ sort: ListSort?) -> ListSort? { sort == natural ? nil : sort }
}

/// El orden de las secciones de la biblioteca, de una vez para otra.
struct ListSortMemory {
    /// `nil`: no se recuerda.
    let defaults: UserDefaults?

    static func key(_ memory: String) -> String { "listSort." + memory }

    func sort(for abilities: ListAbilities) -> ListSort? {
        guard let memory = abilities.memory, let code = defaults?.string(forKey: Self.key(memory)), let sort = ListSort(code: code), abilities.fields.contains(sort.field) else { return nil }
        return abilities.normalized(sort)
    }

    static func forgetAll(in defaults: UserDefaults) {
        for route in [Route.librarySongs, .libraryAlbums, .libraryArtists] { ListAbilities(route).memory.map { defaults.removeObject(forKey: key($0)) } }
    }

    func remember(_ sort: ListSort?, for abilities: ListAbilities) {
        guard let memory = abilities.memory else { return }
        defaults?.set(sort?.code, forKey: Self.key(memory))
    }
}

/// Lo ya ordenado de las secciones que recuerdan su orden, para no rehacerlo en cada visita: cada una es una
/// página nueva, y con miles de canciones se vería el esqueleto mientras se ordenan otra vez.
@MainActor
final class ListShelf {
    private struct Kept {
        var index: ListIndex
        var sort: ListSort
        var list: PageContent
    }

    private var kept: [Route: Kept] = [:]

    /// Lo calculado para ese contenido, si no ha cambiado.
    func index(of content: PageContent, for route: Route) -> ListIndex? { kept[route].flatMap { $0.index.content == content ? $0.index : nil } }

    /// Ese contenido en ese orden, si es el último que se le dio.
    func list(of content: PageContent, by sort: ListSort?, for route: Route) -> PageContent? {
        kept[route].flatMap { $0.sort == sort && $0.index.content == content ? $0.list : nil }
    }

    func keep(_ list: PageContent, by sort: ListSort, index: ListIndex, for route: Route) { kept[route] = Kept(index: index, sort: sort, list: list) }

    func clear() { kept = [:] }
}

/// Una página lista para ordenarse y filtrarse.
///
/// Lo caro es poner los textos en claves que se puedan comparar; se hace una vez y se guarda, así que cambiar de
/// orden o escribir otra letra es solo recorrerlas. Aun así, con más de `inlineLimit` elementos se hace
/// siempre fuera del hilo principal (ver `PageModel.relist`).
struct ListIndex: Sendable {
    /// Hasta aquí, hacerlo en el acto cuesta mucho menos que un fotograma y se ve antes.
    static let inlineLimit = 300

    let content: PageContent
    private let natural: ListSort?
    let facts: SongFacts
    private var searchTexts: [ContiguousArray<UInt8>]?
    private var keys: [ListSort.Field: [String]] = [:]

    init(_ content: PageContent, natural: ListSort? = nil, facts: SongFacts = SongFacts()) {
        self.content = content
        self.natural = natural
        self.facts = facts
    }

    /// El mismo, con otros datos: los textos ya calculados no dependen de ellos.
    func with(_ facts: SongFacts) -> ListIndex {
        var index = ListIndex(content, natural: natural, facts: facts)
        (index.searchTexts, index.keys) = (searchTexts, keys)
        return index
    }

    /// Lo que hay que enseñar. Una página que no es una lista se queda como está.
    mutating func list(_ request: ListRequest) -> PageContent {
        guard !request.isPlain else { return content }
        switch content {
        case .tracks(let title, let tracks): return .tracks(title: title, arranged(tracks, request))
        case .detail(var header, let tracks, let more):
            // Buscando, el total y las filas de debajo no hablan de lo que se ve.
            if request.isFiltering { header.footnote = nil }
            return .detail(header, tracks: arranged(tracks, request), more: request.isFiltering ? [] : more)
        case .grid(let title, let cards): return .grid(title: title, arranged(cards, request))
        case .shelves, .artist, .libraryArtist, .concert, .placeholder: return content
        }
    }

    private mutating func arranged<Element: Listable>(_ elements: [Element], _ request: ListRequest) -> [Element] {
        var order = Array(elements.indices)
        if request.isFiltering { filter(&order, elements, request.filter) }
        if let sort = request.sort { self.sort(&order, elements, by: sort) }
        return order.map { elements[$0] }
    }

    /// Where each row of the list in that order is.
    mutating func order(of tracks: [TrackRow], by sort: ListSort) -> [Int] {
        var order = Array(tracks.indices)
        self.sort(&order, tracks, by: sort)
        return order
    }

    /// Las que tengan todo lo escrito, en cualquier orden y aunque sea a medias.
    private mutating func filter<Element: Listable>(_ order: inout [Int], _ elements: [Element], _ text: String) {
        let texts = searchTexts ?? elements.map { ContiguousArray(ListText.folded($0.searchText).utf8) }
        searchTexts = texts
        let terms = ListText.folded(text).split(whereSeparator: \.isWhitespace).map { Array($0.utf8) }
        order.removeAll { row in !terms.allSatisfy { texts[row].contains(bytes: $0) } }
    }

    /// Los empates se deshacen como en la biblioteca: por el artista en los títulos y, dentro de un artista o de
    /// un álbum, por su sitio en el disco. Al revés solo va lo que se ha pedido: de la Z a la A, cada álbum
    /// sigue empezando por su primera canción.
    private mutating func sort<Element: Listable>(_ order: inout [Int], _ elements: [Element], by sort: ListSort) {
        // Ya viene así: basta con darle la vuelta.
        if let natural, natural.field == sort.field {
            if natural.isReversed != sort.isReversed { order.reverse() }
            return
        }
        if sort.field == .time {
            let last = sort.isReversed ? Int.min : Int.max
            let times = elements.map { $0.sortDuration ?? last }
            return order.sort { times[$0] == times[$1] ? $0 < $1 : (times[$0] < times[$1]) != sort.isReversed }
        }
        if sort.field.facts != nil {
            // Los empates, que son casi todos, en el orden en el que ya vienen.
            let numbers = elements.map { $0.sortNumber(sort.field, facts) }
            return order.sort { numbers[$0] == numbers[$1] ? $0 < $1 : (numbers[$0] < numbers[$1]) != sort.isReversed }
        }
        let ties: [ListSort.Field] = switch sort.field {
        case .title: [.artist]
        case .artist: [Element.artistTie]
        case .genre: [.artist, .album]
        case .album, .time, .favorite, .plays: []
        }
        let main = keys(sort.field, elements), others = ties.map { keys($0, elements) }
        // Con la clave repetida, casi todo el tiempo se iba en comparar textos iguales: se compara su puesto.
        let ranks = Self.ranks(main), tieRanks = others.map(Self.ranks)
        order.sort { a, b in
            if ranks[a] != ranks[b] { return (ranks[a] < ranks[b]) != sort.isReversed }
            for tie in tieRanks where tie[a] != tie[b] { return tie[a] < tie[b] }
            if sort.field != .title, let first = elements[a].sortPlace, let second = elements[b].sortPlace, first != second { return first < second }
            return a < b
        }
    }

    private mutating func keys<Element: Listable>(_ field: ListSort.Field, _ elements: [Element]) -> [String] {
        if let known = keys[field] { return known }
        let new = elements.map { ListText.sortKey($0.sortText(field)) }
        keys[field] = new
        return new
    }

    /// El puesto de cada clave entre las distintas.
    private static func ranks(_ keys: [String]) -> [Int] {
        var rank: [String: Int] = [:]
        rank.reserveCapacity(keys.count)
        for (position, key) in Set(keys).sorted().enumerated() { rank[key] = position }
        return keys.map { rank[$0] ?? 0 }
    }
}

/// Lo que se puede ordenar y buscar en una lista: canciones y tarjetas.
private protocol Listable {
    var searchText: String { get }
    func sortText(_ field: ListSort.Field) -> String
    var sortDuration: Int? { get }
    func sortNumber(_ field: ListSort.Field, _ facts: SongFacts) -> Int
    var sortPlace: AlbumPlace? { get }
    /// Por qué siguen las de un mismo artista.
    static var artistTie: ListSort.Field { get }
}

extension TrackRow: Listable {
    fileprivate var searchText: String { [title, artist, album ?? ""].joined(separator: "\n") }
    fileprivate func sortText(_ field: ListSort.Field) -> String {
        switch field {
        case .title, .time, .favorite, .plays: title
        case .artist: artist
        case .album: album ?? ""
        case .genre: genre ?? ""
        }
    }
    fileprivate func sortNumber(_ field: ListSort.Field, _ facts: SongFacts) -> Int {
        field == .favorite ? (facts.favorites.contains(id) ? 1 : 0) : facts.plays[id] ?? 0
    }
    fileprivate var sortDuration: Int? { durationMs }
    fileprivate var sortPlace: AlbumPlace? { place }
    fileprivate static var artistTie: ListSort.Field { .album }
}

extension MediaCard: Listable {
    fileprivate var searchText: String { [title, subtitle ?? ""].joined(separator: "\n") }
    fileprivate func sortText(_ field: ListSort.Field) -> String { field == .artist ? subtitle ?? "" : title }
    fileprivate var sortDuration: Int? { nil }
    fileprivate func sortNumber(_ field: ListSort.Field, _ facts: SongFacts) -> Int { 0 }
    fileprivate var sortPlace: AlbumPlace? { nil }
    fileprivate static var artistTie: ListSort.Field { .title }
}

/// Textos para comparar: los mismos criterios que la biblioteca guardada (`TextKey`, en Store), que ordena lo
/// que viene ya ordenado. La interfaz no conoce el almacén, y aquí también hay listas que no salen de él.
enum ListText {
    private static let articles: Set<Substring> = ["the", "el", "la", "los", "las"]
    /// Letras que Unicode no considera «letra más acento».
    private static let special: [Character: String] = ["ø": "o", "æ": "ae", "œ": "oe", "ß": "ss", "ł": "l", "đ": "d", "ð": "d", "þ": "th", "ı": "i"]

    /// La ñ mientras se quitan los acentos: del área de uso privado, no sale en ningún título.
    private static let enye: Character = "\u{E000}"

    private static func isASCII(_ text: String) -> Bool { text.utf8.allSatisfy { $0 < 0x80 } }

    /// Sin mayúsculas ni acentos.
    static func folded(_ text: String) -> String {
        if isASCII(text) { return text.lowercased() }
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        guard folded.contains(where: { special[$0] != nil }) else { return folded }
        return folded.reduce(into: "") { $0 += special[$1] ?? String($1) }
    }

    /// Un nombre ya en minúsculas, sin el artículo del principio.
    static func withoutArticle(_ name: String) -> Substring {
        guard let space = name.firstIndex(of: " "), articles.contains(name[..<space]) else { return name[...] }
        return name[name.index(after: space)...]
    }

    /// Para ordenar: sin signos ni el artículo del principio, la ñ detrás de la n, los números por su valor, lo
    /// que no empieza por una letra detrás de la Z, y lo vacío lo último.
    static func sortKey(_ text: String) -> String {
        let marked = isASCII(text) ? text : text.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "ñ", with: String(enye)).replacingOccurrences(of: "Ñ", with: String(enye))
        var words = folded(marked).split { !($0.isLetter || $0.isNumber || $0 == enye) }
        if words.count > 1, articles.contains(words[0]) { words.removeFirst() }
        var key = ""
        for word in words {
            if !key.isEmpty { key += " " }
            var rest = word
            while let first = rest.first {
                if first.isASCII, first.isNumber {
                    let digits = rest.prefix { $0.isASCII && $0.isNumber }, value = digits.drop { $0 == "0" }
                    key += String(min(value.count, 9)) + value
                    rest = rest[digits.endIndex...]
                } else {
                    let letters = rest.prefix { !($0.isASCII && $0.isNumber) }
                    key += letters.contains(enye) ? letters.replacingOccurrences(of: String(enye), with: "n~") : String(letters)
                    rest = rest[letters.endIndex...]
                }
            }
        }
        guard let first = key.utf8.first else { return "|" }
        return (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(first) ? key : "{" + key
    }
}

private extension ContiguousArray<UInt8> {
    func contains(bytes: [UInt8]) -> Bool {
        withUnsafeBytes { text in bytes.withUnsafeBytes { memmem(text.baseAddress!, text.count, $0.baseAddress!, $0.count) != nil } }
    }
}
