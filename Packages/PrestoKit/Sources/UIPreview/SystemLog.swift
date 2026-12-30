import Darwin
import Foundation
import Synchronization

/// Lo que los frameworks del sistema escriben en la salida de errores, para que un aviso haga fallar
/// la prueba en vez de quedarse en un registro que nadie mira. Todo sigue saliendo donde salía.
enum SystemLog {
    private static let text = Mutex("")

    static func start() {
        var ends: [Int32] = [0, 0]
        let original = dup(STDERR_FILENO)
        guard original >= 0, pipe(&ends) == 0, dup2(ends[1], STDERR_FILENO) >= 0 else { return }
        close(ends[1])
        let input = ends[0]
        let thread = Thread {
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(input, &buffer, buffer.count)
                guard count > 0 else { return }
                write(original, buffer, count)
                let piece = String(decoding: buffer[..<count], as: UTF8.self)
                text.withLock { $0 += piece }
            }
        }
        thread.start()
    }

    static func count(of message: String) -> Int {
        // Lo último escrito aún puede ir por la tubería.
        fflush(stderr)
        usleep(200_000)
        return text.withLock { $0.components(separatedBy: message).count - 1 }
    }
}
