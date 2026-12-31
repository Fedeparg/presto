import Foundation
import GRDB

extension LibraryStore {
    /// Busca en la biblioteca mientras se escribe: cada palabra vale como principio de palabra, sin
    /// distinguir mayúsculas ni acentos, y tienen que estar todas.
    ///
    /// Dentro de cada tipo van primero los que empiezan por lo escrito, después los que lo tienen
    /// en el título y por último los que casan por el artista o el álbum; en cada grupo, por orden
    /// alfabético.
    ///
    /// - Parameter includingPlaylistOnlySongs: añade las canciones que solo están en playlists.
    public func search(_ text: String, limitPerKind limit: Int = 20, includingPlaylistOnlySongs: Bool = false) throws -> LibrarySearchResults {
        guard let query = Query(text), limit > 0 else { return LibrarySearchResults() }
        return try read("library.search") { db in
            LibrarySearchResults(
                songs: try query.matches(db, "librarySong", sort: "titleSort", filter: includingPlaylistOnlySongs ? nil : "isInLibrary = 1", limit, Self.songs),
                albums: try query.matches(db, "libraryAlbum", sort: "titleSort", filter: Self.hasSongs, limit, Self.albums),
                artists: try query.matches(db, "libraryArtist", sort: "nameSort", filter: Self.hasMusic, hasOtherColumns: false, limit, Self.artists),
                playlists: try query.matches(db, "libraryPlaylist", sort: "nameSort", hasOtherColumns: false, limit) { db, clauses, arguments in
                    try Self.playlists(db, clauses, arguments).map(\.playlist)
                }
            )
        }
    }

    private struct Query {
        /// Principio de la clave de orden: encuentra por índice los títulos que empiezan por lo escrito.
        /// `nil` si lo escrito son solo signos, que no tienen clave.
        let prefix: String?
        /// `"can"* "cor"*`: todas las palabras, cada una como prefijo.
        let match: String
        /// `^ "the" + "we"*`: las mismas, seguidas y al principio. `nil` si `prefix` ya encuentra todos los que
        /// empiezan así.
        let start: String?

        init?(_ text: String) {
            let terms = TextKey.searchTerms(text)
            guard !terms.isEmpty else { return nil }
            let prefix = TextKey.sort(text, strippingArticle: false)
            self.prefix = prefix == TextKey.empty ? nil : prefix
            match = terms.map { "\"\($0)\"*" }.joined(separator: " ")
            // La clave de orden no lleva el artículo («The Weeknd» es `weeknd`) y compara los números por su
            // valor («1989» no empieza por «19»). Los que empiezan así tal como se leen los sabe el índice.
            let isPrefixEnough = self.prefix != nil && !TextKey.isStartOfArticle(terms[0]) && !text.contains(where: \.isNumber)
            start = isPrefixEnough ? nil : "^ " + terms.map { "\"\($0)\"" }.joined(separator: " + ") + " *"
        }

        /// Prueba criterios cada vez más amplios y para en cuanto reúne `limit` resultados. Con una
        /// sola letra casi siempre basta el primero, que no pasa por la búsqueda de texto.
        func matches<Item: Identifiable>(
            _ db: Database, _ table: String, sort: String, filter: String? = nil, hasOtherColumns: Bool = true, _ limit: Int,
            _ fetch: (Database, String, StatementArguments) throws -> [Item]
        ) throws -> [Item] {
            let filter = filter.map { "\($0) AND " } ?? ""
            let bySearch = "WHERE \(filter)key IN (SELECT rowid FROM \(table)Search WHERE \(table)Search MATCH ?) ORDER BY \(sort), key LIMIT ?"
            var found: [Item] = []
            var seen: Set<Item.ID> = []
            func add(_ items: [Item]) {
                for item in items where found.count < limit && seen.insert(item.id).inserted { found.append(item) }
            }
            if let prefix {
                add(try fetch(db, "WHERE \(filter)\(sort) >= ? AND \(sort) < ? ORDER BY \(sort), key LIMIT ?", [prefix, prefix + "\u{10FFFF}", limit]))
            }
            // Los ya encontrados pueden volver a salir, así que se piden otros tantos de más.
            if let start, found.count < limit { add(try fetch(db, bySearch, ["title : \(start)", limit + found.count])) }
            if found.count < limit { add(try fetch(db, bySearch, ["title : (\(match))", limit + found.count])) }
            if hasOtherColumns, found.count < limit { add(try fetch(db, bySearch, [match, limit + found.count])) }
            return found
        }
    }
}
