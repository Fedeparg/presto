import Foundation
import Lyrics
import Metrics
import MusicAPI
import Store

/// Consigue la letra de una canción: primero de la caché en disco y, si no, de la API.
///
/// Se guarda el cuerpo de la respuesta tal cual, con la clave de la petición por sílabas. Que
/// una canción no tiene letra se recuerda igual, con una respuesta vacía bajo la misma clave.
@MainActor
final class LyricsRepository {
    enum Result: Sendable {
        case lyrics(Lyrics)
        /// La canción no tiene letra.
        case none
    }

    /// La letra de una canción no cambia, pero Apple a veces la corrige.
    nonisolated static let lifetime: TimeInterval = 90 * 24 * 3600
    /// Una canción sin letra puede recibirla más tarde.
    nonisolated static let absentLifetime: TimeInterval = 7 * 24 * 3600

    private static let empty = Data(#"{"data":[]}"#.utf8)

    private let access: APIAccess
    private let cache: ResponseCache
    /// Número de catálogo de una canción según la biblioteca local, si lo sabe.
    private let localCatalogID: @Sendable (String) -> String?

    init(access: APIAccess, cache: ResponseCache, localCatalogID: @escaping @Sendable (String) -> String? = { _ in nil }) {
        self.access = access
        self.cache = cache
        self.localCatalogID = localCatalogID
    }

    /// Lo que se puede saber sin esperar: se llama en el fotograma del clic que abre el panel. `nil` si hay que
    /// pedir algo a la red.
    func cached(_ song: LyricsSongID) -> Result? {
        guard let context = access.context else { return nil }
        return MainThreadWait.allow("abrir el panel de la letra con ella puesta") { Self.cached(song, context: context, cache: cache, localCatalogID: localCatalogID) }
    }

    /// Lo mismo al cambiar de canción con el panel abierto: leer y descifrar una letra son milisegundos, y justo entonces
    /// el hilo principal tiene que pintar la canción nueva.
    func loadCached(_ song: LyricsSongID) async -> Result? {
        guard let context = access.context else { return nil }
        return await Self.readCached(song, context: context, cache: cache, localCatalogID: localCatalogID)
    }

    @concurrent
    private static func readCached(_ song: LyricsSongID, context: APIContext, cache: ResponseCache, localCatalogID: @Sendable (String) -> String?) async -> Result? {
        cached(song, context: context, cache: cache, localCatalogID: localCatalogID)
    }

    private nonisolated static func cached(_ song: LyricsSongID, context: APIContext, cache: ResponseCache, localCatalogID: (String) -> String?) -> Result? {
        let catalogID: String
        switch song {
        case .catalog(let id):
            catalogID = id
        case .library(let id):
            if let local = localCatalogID(id) {
                catalogID = local
            } else {
                let key = RawRequest(.librarySongCatalog(id: id), context: context).cacheKey
                guard let hit = try? cache.response(forKey: key), let found = Self.catalogID(in: hit.body) else { return nil }
                guard let found else { return hit.age < Self.absentLifetime ? Result.none : nil }
                catalogID = found
            }
        }
        let key = RawRequest(.syllableLyrics(songID: catalogID, language: context.language), context: context).cacheKey
        guard let hit = try? cache.response(forKey: key), let result = Self.decode(hit.body) else { return nil }
        if case .none = result { return hit.age < Self.absentLifetime ? result : nil }
        return hit.age < Self.lifetime ? result : nil
    }

    /// Pide la letra y la guarda. Si la red falla y hay una copia caducada, la da.
    func load(_ song: LyricsSongID) async throws -> Result {
        let ready = try await access.ready()
        let catalogID: String
        switch song {
        case .catalog(let id):
            catalogID = id
        case .library(let id):
            guard let found = try await lookUp(librarySong: id, ready) else { return .none }
            catalogID = found
        }
        let request = RawRequest(.syllableLyrics(songID: catalogID, language: ready.context.language), context: ready.context)
        // Si mientras llega se cambia de cuenta, ya no se guarda.
        let ticket = cache.ticket()
        let body: Data
        do {
            if let syllables = try await syllables(request, songID: catalogID, ready) {
                body = syllables
            } else {
                body = try await Self.body(RawRequest(.lyrics(songID: catalogID), context: ready.context), client: ready.client) ?? Self.empty
            }
        } catch where !(error is CancellationError) {
            if let stale = try? await cache.loadResponse(forKey: request.cacheKey), let result = await Self.parse(stale.body) { return result }
            throw error
        }
        let result = await Self.parse(body)
        try Task.checkCancellation()
        // Una respuesta que no se entiende no se guarda: la próxima vez se vuelve a pedir.
        guard let result else { throw MusicAPIError.decoding("letra ilegible") }
        await store(body, forKey: request.cacheKey, ticket: ticket)
        return result
    }

    /// Si Apple no admite los parámetros de la traducción, la letra se pide sin ella: es lo que importa.
    private func syllables(_ request: RawRequest, songID: String, _ ready: APIAccess.Ready) async throws -> Data? {
        do {
            return try await Self.body(request, client: ready.client)
        } catch MusicAPIError.http(status: 400, detail: _) where ready.context.language != nil {
            return try await Self.body(RawRequest(.syllableLyrics(songID: songID), context: ready.context), client: ready.client)
        }
    }

    private func lookUp(librarySong id: String, _ ready: APIAccess.Ready) async throws -> String? {
        if let local = await Self.read(id, localCatalogID) { return local }
        let request = RawRequest(.librarySongCatalog(id: id), context: ready.context)
        if let hit = try? await cache.loadResponse(forKey: request.cacheKey), let found = Self.catalogID(in: hit.body) {
            if found != nil || hit.age < Self.absentLifetime { return found }
        }
        let ticket = cache.ticket()
        let body = try await Self.body(request, client: ready.client) ?? Self.empty
        guard let found = Self.catalogID(in: body) else { throw MusicAPIError.decoding("relación de catálogo ilegible") }
        await store(body, forKey: request.cacheKey, ticket: ticket)
        return found
    }

    /// En una tarea aparte: lo que ya se ha descargado se guarda aunque se cierre el panel.
    private func store(_ body: Data, forKey key: String, ticket: ResponseCache.Ticket) async {
        let cache = cache
        await Task.detached(priority: .utility) { try? await cache.store(body, forKey: key, ticket: ticket) }.value
    }

    /// Los bytes de la respuesta, o `nil` si no existe (404): así responde una canción sin letra.
    private static func body(_ request: RawRequest, client: MusicAPIClient) async throws -> Data? {
        do {
            return try await request.fetch(client)
        } catch MusicAPIError.http(status: 404, detail: _) {
            return nil
        }
    }

    /// `.some(nil)`: la respuesta está bien y no trae ninguna canción. `nil`: no se entiende.
    private nonisolated static func catalogID(in body: Data) -> String?? {
        guard let page = try? MusicAPIDecoder.decode(Page<Song>.self, from: body) else { return nil }
        return .some(page.data.first?.id)
    }

    @concurrent
    private static func read(_ id: String, _ localCatalogID: @Sendable (String) -> String?) async -> String? { localCatalogID(id) }

    /// Analizar una letra cuesta unos milisegundos: fuera del hilo principal.
    @concurrent
    private static func parse(_ body: Data) async -> Result? { decode(body) }

    nonisolated static func decode(_ body: Data) -> Result? {
        let interval = Metrics.begin("lyrics.parse")
        defer { interval.end("\(body.count) B") }
        do {
            let lyrics = try LyricsParser.parse(response: body)
            return lyrics.lines.isEmpty ? Result.none : .lyrics(lyrics)
        } catch .missingLyrics {
            return Result.none
        } catch {
            return nil
        }
    }
}
