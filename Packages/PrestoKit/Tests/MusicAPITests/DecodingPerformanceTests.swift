import Foundation
import Testing
@testable import MusicAPI

/// Mide la decodificación de las respuestas más grandes y escribe las cifras. Para que valgan:
///
///     swift test -c release -Xswiftc -enable-testing --filter MusicAPITests.DecodingPerformanceTests
@Suite(.serialized) struct DecodingPerformanceTests {
    /// Carpeta con las respuestas públicas enteras: `api-recon/raw` dentro de `PRESTO_FIXTURES_DIR`. Sin ella, se salta.
    private static let recordings = URL(filePath: ProcessInfo.processInfo.environment["PRESTO_FIXTURES_DIR"] ?? "/var/empty")
        .appending(path: "api-recon/raw")

    private func report<T: Decodable & Sendable>(_ name: String, _ data: Data, as type: T.Type) throws {
        let clock = ContinuousClock()
        _ = try MusicAPIDecoder.decode(T.self, from: data)
        let times = try (0..<31).map { _ in try clock.measure { _ = try MusicAPIDecoder.decode(T.self, from: data) } }.sorted()
        print("decodificar \(name): \(data.count / 1024) KB · mediana \(times[15]) · mínimo \(times[0]) · máximo \(times[30])")
        // Holgado: solo para detectar un desastre, también en depuración.
        #expect(times[15] < .seconds(1))
    }

    /// Página del tamaño de Novedades (unos 280 KB), repitiendo las estanterías de la fixture.
    @Test func syntheticEditorialPage() throws {
        var root = try #require(try JSONSerialization.jsonObject(with: try fixture("editorial-grouping-music")) as? [String: Any])
        func edit(_ node: inout [String: Any], _ path: ArraySlice<String>, _ change: (inout [Any]) -> Void) {
            guard let key = path.first else { return }
            if path.count == 1 {
                var list = node[key] as? [Any] ?? []
                change(&list)
                node[key] = list
            } else if var child = node[key] as? [String: Any] {
                edit(&child, path.dropFirst(), change)
                node[key] = child
            } else if var list = node[key] as? [[String: Any]], !list.isEmpty {
                edit(&list[0], path.dropFirst(), change)
                node[key] = list
            }
        }
        edit(&root, ["data", "relationships", "tabs", "data", "relationships", "children", "data"]) { shelves in
            shelves = shelves.compactMap { shelf in
                guard var shelf = shelf as? [String: Any] else { return nil }
                edit(&shelf, ["relationships", "contents", "data"]) { $0 = Array(repeating: $0, count: 10).flatMap(\.self) }
                return shelf
            }
            shelves = Array(repeating: shelves, count: 3).flatMap(\.self)
        }
        let data = try JSONSerialization.data(withJSONObject: root)
        #expect(data.count > 200_000)
        try report("página editorial sintética", data, as: Page<EditorialPage>.self)
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: recordings.path)))
    func recordedPages() throws {
        func data(_ name: String) throws -> Data { try Data(contentsOf: Self.recordings.appending(path: name + ".json")) }
        for (name, file, shelves) in [
            ("Novedades", "etag-new", 18), ("Novedades, campos mínimos", "new-tiles-min", 18),
            ("Radio", "radio-tabs-fields", 16), ("Radio, campos mínimos", "radio-tiles-min", 16),
        ] {
            let body = try data(file)
            let page = try #require(try MusicAPIDecoder.decode(Page<EditorialPage>.self, from: body).data.first)
            #expect(page.shelves.count == shelves && page.droppedCount == 0)
            #expect(page.shelves.allSatisfy { shelf in
                if case .unknown = shelf.kind { return false }
                let resources = (shelf.contents?.data ?? []) + (shelf.children?.data ?? []).flatMap { $0.contents?.data ?? [] }
                return (shelf.contents?.droppedCount ?? 0) == 0 && !resources.contains { if case .unknown = $0 { true } else { false } }
            }, "\(name): elementos perdidos")
            try report(name, body, as: Page<EditorialPage>.self)
        }
        let category = try data("curator-genre-fields")
        #expect(try MusicAPIDecoder.decode(Page<Curator>.self, from: category).data.first?.grouping?.data.first?.shelves.count == 11)
        try report("categoría", category, as: Page<Curator>.self)
        try report("artista", try data("artist-norel"), as: Page<Artist>.self)
        try report("búsqueda", try data("search-final"), as: SearchResults.self)
        try report("álbum con pie", try data("album-norel"), as: Page<Album>.self)
        try report("sugerencias", try data("sugg-omit"), as: SearchSuggestions.self)
    }
}
