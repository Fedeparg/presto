import Foundation
import os
@testable import Store

/// Reloj que solo avanza cuando el test lo pide.
final class TestClock: Sendable {
    private let time = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_800_000_000))
    var now: Date { time.withLock { $0 } }
    func advance(_ seconds: TimeInterval) { time.withLock { $0 += seconds } }
}

extension LocalStore.Configuration {
    static func test(clock: TestClock, maximumCacheBytes: Int = 200 * 1_048_576, maximumCacheAge: TimeInterval? = nil) -> Self {
        var configuration = Self(maximumCacheBytes: maximumCacheBytes, maximumCacheAge: maximumCacheAge)
        configuration.now = { clock.now }
        return configuration
    }
}

/// Carpeta propia de un test, que se borra al terminar.
final class TestFolder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("StoreTests-\(UUID().uuidString)")
    var database: URL { url.appendingPathComponent("sub/presto.sqlite") }
    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Bytes que no se pueden comprimir, para que el tamaño guardado sea exacto.
func randomBody(_ count: Int) -> Data {
    var generator = SystemRandomNumberGenerator()
    return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
}

/// JSON con la forma de una página de canciones de la API, de `size` bytes como poco.
func syntheticJSON(size: Int) -> Data {
    var items: [String] = []
    var length = 0
    while length < size {
        let item = """
        {"id":"i.\(UUID().uuidString.prefix(14))","type":"library-songs","href":"/v1/me/library/songs/i.\(items.count)",\
        "attributes":{"name":"Canción \(Int.random(in: 0..<100_000))","albumName":"Álbum \(Int.random(in: 0..<5000))",\
        "artistName":"Artista \(Int.random(in: 0..<900))","durationInMillis":\(Int.random(in: 90_000..<400_000)),\
        "trackNumber":\(Int.random(in: 1..<20)),"hasLyrics":true,"genreNames":["Pop","Música"],"releaseDate":"2019-05-\(Int.random(in: 10..<29))",\
        "artwork":{"width":1200,"height":1200,"url":"https://is1-ssl.mzstatic.com/image/thumb/Music/\(UUID().uuidString)/{w}x{h}bb.jpg"}}}
        """
        items.append(item)
        length += item.utf8.count + 1
    }
    return Data("{\"data\":[\(items.joined(separator: ","))]}".utf8)
}
