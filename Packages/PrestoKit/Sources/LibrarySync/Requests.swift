import Foundation
import MusicAPI

extension LibraryTransport {
    /// Descarga y decodifica.
    func fetch<Response>(_ request: APIRequest<Response>) async throws -> Response {
        try Task.checkCancellation()
        return try request.decode(try await data(for: request))
    }

    /// Todas las páginas de una lista corta, siguiendo `next`.
    func fetchAll<Element>(_ first: APIRequest<Page<Element>>) async throws -> [Page<Element>] {
        var pages: [Page<Element>] = []
        var request: APIRequest<Page<Element>>? = first
        while let current = request {
            let page = try await fetch(current)
            pages.append(page)
            // Una página vacía con `next` no lleva a ninguna parte.
            request = page.data.isEmpty ? nil : current.next(after: page)
        }
        return pages
    }
}

/// Ejecuta `load` con cada elemento, `width` a la vez, y entrega los resultados de uno en uno según
/// llegan. Si algo falla, cancela lo que falta; lo ya entregado, entregado está.
func forEachConcurrently<Input: Sendable, Output: Sendable>(
    _ inputs: [Input], width: Int, load: @escaping @Sendable (Input) async throws -> Output, deliver: (Input, Output) async throws -> Void
) async throws {
    try await withThrowingTaskGroup(of: (Input, Output).self) { group in
        var remaining = inputs.makeIterator()
        func addNext() {
            guard let input = remaining.next() else { return }
            group.addTask { (input, try await load(input)) }
        }
        for _ in 0..<width { addNext() }
        while let (input, output) = try await group.next() {
            addNext()
            try await deliver(input, output)
        }
    }
}

extension Page {
    /// Elementos que mandó el servidor, contando los que no se han podido decodificar.
    var receivedCount: Int { data.count + droppedCount }

    /// El total es la base de todas las comprobaciones: sin él no se puede saber si falta algo.
    func requiredTotal() throws -> Int {
        guard let total else { throw MusicAPIError.decoding("la lista no trae el total") }
        return total
    }
}
