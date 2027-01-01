import Testing
@testable import Engine
@testable import EngineTestSupport

@Suite("Detector de arranque")
struct StartDetectorTests {
    /// Alimenta el detector con un reloj simulado y devuelve lo que tardó en sonar, en segundos.
    private func run(base: Double = 0, isAnywhere: Bool = false, until: Double = 5, _ clock: (Double) -> (position: Double, playing: Bool)) -> Double? {
        var detector = StartDetector(base: base, isAnywhere: isAnywhere)
        for ms in stride(from: 0, to: Int(until * 1000), by: 15) {
            let t = Double(ms) / 1000
            let (position, playing) = clock(t)
            if let sound = detector.feed(elapsed: t, position: position, isPlaying: playing) { return sound }
        }
        return nil
    }

    @Test func arranqueNormal() throws {
        let sound = try #require(run { t in t < 0.7 ? (0, false) : (t - 0.7, true) })
        #expect(abs(sound - 0.7) < 0.03)
    }

    /// Medido: el reloj corre desde los 46 ms hasta 0,37 s, rebobina, y el audio sale después.
    @Test func descartaElAdelantoFalso() throws {
        let sound = try #require(run { t in
            if t < 0.05 { return (2.6, true) }
            if t < 0.45 { return (t - 0.05, true) }
            if t < 0.64 { return (0.01, true) }
            return (t - 0.64, true)
        })
        #expect(abs(sound - 0.64) < 0.03)
    }

    @Test func laPosicionDeLaPistaAnteriorNoCuenta() throws {
        let sound = try #require(run { t in t < 0.3 ? (95 + t, true) : (t - 0.3, true) })
        #expect(abs(sound - 0.3) < 0.03)
    }

    @Test func saltoDentroDeLaPista() throws {
        let sound = try #require(run(base: 60) { t in t < 0.1 ? (2 + t, true) : (60 + t - 0.1, true) })
        #expect(abs(sound - 0.1) < 0.03)
    }

    /// Al reanudar no se ha pedido un sitio, y el que decía el sistema podía ser el de antes de moverla.
    @Test func sinSitioPedidoValeCualquiera() throws {
        let far: (Double) -> (Double, Bool) = { t in t < 0.3 ? (0, t > 0.1) : (80 + t - 0.3, true) }
        #expect(run(far) == nil)
        let sound = try #require(run(isAnywhere: true, far))
        #expect(abs(sound - 0.3) < 0.05)
        #expect(run(isAnywhere: true) { t in (t < 0.3 ? 0 : 80, true) } == nil, "ha cambiado de sitio, pero no avanza")
    }

    @Test func enPausaNoSuenaNunca() {
        #expect(run { _ in (0, false) } == nil)
        #expect(run { _ in (0, true) } == nil, "dice que suena, pero el reloj no avanza")
    }
}
