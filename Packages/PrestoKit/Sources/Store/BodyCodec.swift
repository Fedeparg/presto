import Compression
import Foundation

/// Compresión de los cuerpos guardados.
///
/// Se usa LZFSE: en los JSON de Apple Music deja el cuerpo en el 10–27 % de su tamaño, igual o
/// mejor que zlib, y lo descomprime unas 2–3 veces más deprisa (0,11 ms para 245 KB en un M1 Pro).
/// LZ4 descomprime en 0,04 ms, pero ocupa entre un 35 % y casi el doble más, y al sumar lo que
/// tarda SQLite en leer esos bytes de más la lectura completa sale igual o más lenta.
/// Las comparaciones se repiten con los tests `compressionAlgorithms` y `endToEndByAlgorithm`.
enum BodyCodec {
    /// Formato con el que está guardado un cuerpo. El valor se escribe en la base de datos:
    /// no se puede cambiar el significado de un número ya publicado.
    enum Encoding: Int, Sendable {
        case raw = 0
        case lzfse = 1
    }

    /// Por debajo de este tamaño no se comprime: el ahorro no llega a una página de SQLite.
    static let minimumSizeToCompress = 1024

    static func encode(_ body: Data) -> (data: Data, encoding: Encoding) {
        guard body.count >= minimumSizeToCompress else { return (body, .raw) }
        // El destino mide lo mismo que el original: si el resultado no cabe, comprimir no compensa.
        guard let destination = malloc(body.count) else { return (body, .raw) }
        let written = body.withUnsafeBytes { source in
            compression_encode_buffer(
                destination.assumingMemoryBound(to: UInt8.self), body.count,
                source.bindMemory(to: UInt8.self).baseAddress!, body.count,
                nil, COMPRESSION_LZFSE
            )
        }
        defer { free(destination) }
        guard written > 0, written < body.count else { return (body, .raw) }
        return (Data(bytes: destination, count: written), .lzfse)
    }

    /// Devuelve `nil` si los datos no corresponden a un cuerpo de `originalSize` bytes.
    static func decode(_ data: Data, encoding: Encoding, originalSize: Int) -> Data? {
        switch encoding {
        case .raw:
            return data.count == originalSize ? data : nil
        case .lzfse:
            guard !data.isEmpty, originalSize > 0, originalSize <= ResponseCache.maximumBodySize,
                  let destination = malloc(originalSize) else { return nil }
            let written = data.withUnsafeBytes { source in
                compression_decode_buffer(
                    destination.assumingMemoryBound(to: UInt8.self), originalSize,
                    source.bindMemory(to: UInt8.self).baseAddress!, data.count,
                    nil, COMPRESSION_LZFSE
                )
            }
            guard written == originalSize else {
                free(destination)
                return nil
            }
            // `Data` se queda con el búfer y lo libera: así no se copia el cuerpo otra vez.
            return Data(bytesNoCopy: destination, count: originalSize, deallocator: .free)
        }
    }
}
