import Dispatch
import Metrics
import PrestoUI

/// Qué se suelta cuando el sistema avisa de que queda poca memoria.
///
/// Todo lo que se suelta se puede volver a leer del disco en milisegundos: carátulas ya
/// decodificadas (hasta 20 MB), páginas montadas que nadie está mirando y, si el aviso es
/// grave, las cachés de SQLite. Lo que está en pantalla no se toca.
@MainActor
struct MemoryRelief {
    enum Level: String, Sendable {
        case warning
        case critical
    }

    var purgeArtwork: @MainActor () -> Void
    var releaseIdlePages: @MainActor () -> Void
    var releaseDatabaseCaches: @MainActor () -> Void

    func relieve(_ level: Level) {
        purgeArtwork()
        releaseIdlePages()
        if level == .critical { releaseDatabaseCaches() }
        Metrics.event("memory.pressure", level.rawValue)
    }
}

/// Escucha los avisos de memoria del sistema y aplica `MemoryRelief`.
@MainActor
final class MemoryPressureWatcher {
    private let source: any DispatchSourceMemoryPressure

    init(relief: MemoryRelief) {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        self.source = source
        source.setEventHandler { [unowned source] in
            let level: MemoryRelief.Level = source.data.contains(.critical) ? .critical : .warning
            MainActor.assumeIsolated { relief.relieve(level) }
        }
        source.activate()
    }

    deinit { source.cancel() }
}
