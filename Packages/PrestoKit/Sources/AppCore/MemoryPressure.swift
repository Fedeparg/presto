import Dispatch
import Metrics
import PrestoUI

/// Qué se suelta cuando el sistema avisa de que queda poca memoria.
///
/// Lo primero, las carátulas animadas: cada una ocupa entre 14 y 30 MB, contando el decodificador
/// del sistema, y en su sitio queda la fija. Lo demás se puede volver a leer del disco en milisegundos: carátulas ya
/// decodificadas (hasta 20 MB), páginas montadas que nadie está mirando y, si el aviso es grave,
/// las cachés de SQLite. El resto de lo que está en pantalla no se toca.
@MainActor
struct MemoryRelief {
    enum Level: String, Sendable {
        case warning
        case critical

        /// Lo que dice el sistema. Si vienen los dos avisos a la vez, manda el grave.
        init(_ event: DispatchSource.MemoryPressureEvent) { self = event.contains(.critical) ? .critical : .warning }
    }

    var releaseAnimatedArtwork: @MainActor () -> Void
    var purgeArtwork: @MainActor () -> Void
    var releaseIdlePages: @MainActor () -> Void
    var releaseDatabaseCaches: @MainActor () -> Void

    func relieve(_ level: Level) {
        releaseAnimatedArtwork()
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
            let level = MemoryRelief.Level(source.data)
            MainActor.assumeIsolated { relief.relieve(level) }
        }
        source.activate()
    }

    deinit { source.cancel() }
}
