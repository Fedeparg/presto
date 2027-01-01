/// Averigua cuándo ha empezado a sonar una pista a partir del reloj del reproductor.
///
/// No basta con «el reloj avanza»: al saltar a una pista que aún no está cargada, MusicKit
/// adelanta el reloj por su cuenta y lo rebobina cuando el audio arranca de verdad (medido:
/// decía 39 ms y el primer fotograma de audio salió a los 553 ms). Por eso se calcula el
/// origen (`ahora - posición`) y se da por bueno cuando deja de moverse durante un rato.
struct StartDetector {
    /// Más que el mayor adelanto falso observado (unos 420 ms).
    static let settleTime = 0.8
    static let tolerance = 0.04

    /// Posición en la que tiene que empezar: 0, o el destino de un salto. Si vale cualquiera, aquella en la que se la ve.
    private(set) var base: Double
    private let isAnywhere: Bool
    private var origin: Double?
    private var stableSince = 0.0
    private var lastPosition: Double?

    /// El reloj ha avanzado al menos una vez. Puede ser un adelanto falso.
    var hasAdvanced: Bool { advancedAt != nil }
    /// La última vez que ha avanzado, en segundos desde la orden.
    private(set) var advancedAt: Double?

    /// - Parameter isAnywhere: no se ha pedido ningún sitio, solo que siga. `base` es entonces por dónde parecía ir.
    init(base: Double = 0, isAnywhere: Bool = false) { (self.base, self.isAnywhere) = (base, isAnywhere) }

    /// `elapsed`: segundos desde la orden. Devuelve los segundos que tardó en sonar cuando está seguro.
    mutating func feed(elapsed: Double, position: Double, isPlaying: Bool) -> Double? {
        defer { lastPosition = position }
        guard isPlaying, let last = lastPosition else {
            origin = nil
            return nil
        }
        if position <= last {
            // Quieto o rebobinado: lo anterior no valía. Un reloj quieto entre dos muestras muy
            // seguidas lo absorbe la tolerancia.
            if let origin, elapsed - (position - base) - origin <= Self.tolerance { return nil }
            origin = nil
            return nil
        }
        // Lejos del destino: todavía es el reloj de la pista (o de la posición) de antes.
        if position - base <= -0.25 || position - base >= elapsed + 0.5 {
            origin = nil
            guard isAnywhere else { return nil }
            base = position
        }
        advancedAt = elapsed
        let candidate = elapsed - (position - base)
        guard let known = origin, abs(candidate - known) <= Self.tolerance else {
            origin = candidate
            stableSince = elapsed
            return nil
        }
        return elapsed - stableSince >= Self.settleTime ? max(known, 0) : nil
    }
}
