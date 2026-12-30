import Darwin
import Testing
@testable import AppCore

struct CompactMallocTests {
    /// Si la app se volviera a ejecutar con la variable ya puesta, no acabaría nunca de arrancar.
    /// Un fallo aquí no se ve como una expectativa rota: el proceso de los tests empieza de nuevo.
    @Test func doesNotRelaunchWhenAlreadySet() {
        let previous = getenv(CompactMalloc.variable).map { String(cString: $0) }
        defer {
            if let previous { setenv(CompactMalloc.variable, previous, 1) } else { unsetenv(CompactMalloc.variable) }
        }
        for value in ["1", "0", ""] {
            setenv(CompactMalloc.variable, value, 1)
            CompactMalloc.relaunchIfNeeded()
            #expect(getenv(CompactMalloc.variable).map { String(cString: $0) } == value)
        }
    }
}
