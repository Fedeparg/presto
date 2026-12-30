import Foundation
import PrestoUI
import Store
import Testing

@testable import AppCore
@testable import Engine
@testable import EngineTestSupport

/// Unas preferencias que solo viven en la memoria de la prueba.
private final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
}

/// Del interruptor de Ajustes al reproductor del sistema (de mentira), pasando por el motor de verdad.
@MainActor
@Suite("El ajuste del fundido llega al motor")
struct CrossfadeLinkTests {
    @MainActor private final class Counter { var value = 0 }

    private let defaults = MemoryDefaults()
    private let backend = FakeBackend()
    private let store = LocalStore.inMemory()

    private func until(_ condition: () -> Bool) async -> Bool {
        let limit = ContinuousClock.now + .seconds(30)
        while !condition() {
            guard ContinuousClock.now < limit else { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    private func rows(_ ids: String) -> [TrackRow] {
        ids.map { TrackRow(id: String($0), title: String($0), artist: "Artista", album: "Álbum", durationMs: 200_000) }
    }

    private func album(_ ids: String) -> PageContent {
        .detail(DetailHeader(title: "Álbum de prueba", artwork: ArtworkSpec(urlTemplate: "https://example.com/{w}x{h}.jpg")), tracks: rows(ids), more: [])
    }

    @Test("Al crear el motor recibe lo elegido, y después cada cambio")
    func engineFollowsTheSetting() {
        defaults.set(true, forKey: CrossfadeSetting.enabledKey)
        defaults.set(4.0, forKey: CrossfadeSetting.secondsKey)
        let setting = CrossfadeSetting(isAvailable: true, defaults: defaults)
        let engine = PlayerEngine(backend: backend)
        setting.drive(engine)
        #expect(engine.crossfade == 4)
        setting.seconds = 9
        #expect(engine.crossfade == 9)
        setting.isOn = false
        #expect(engine.crossfade == nil)
        setting.seconds = 2
        #expect(engine.crossfade == nil, "apagado, la duración no enciende nada")
        setting.isOn = true
        #expect(engine.crossfade == 2)
        #expect(backend.crossfades.isEmpty, "sin cola nueva, al sistema no se le pide nada")
    }

    @Test("Apagado, que es como nace, el motor se crea sin fundido")
    func offByDefault() {
        let setting = CrossfadeSetting(isAvailable: true, defaults: defaults)
        let engine = PlayerEngine(backend: backend)
        setting.drive(engine)
        #expect(engine.crossfade == nil)
    }

    @Test("Si el sistema no tiene la función, al motor no le llega nada aunque la preferencia esté guardada")
    func unavailable() {
        defaults.set(true, forKey: CrossfadeSetting.enabledKey)
        let setting = CrossfadeSetting(isAvailable: false, defaults: defaults)
        let engine = PlayerEngine(backend: backend)
        setting.drive(engine)
        setting.seconds = 8
        setting.isOn = false
        setting.isOn = true
        #expect(engine.crossfade == nil)
    }

    @Test("El ajuste de la app existe si el motor dice que el sistema tiene la función")
    func liveSettingAsksTheEngine() {
        #expect(CrossfadeSetting.live().isAvailable == PlayerEngine.isCrossfadeAvailable)
    }

    /// `PrestoUI` no conoce el motor: los límites están escritos en los dos sitios.
    @Test("Lo que ofrece el deslizador es lo que admite el motor")
    func sameLimits() { #expect(CrossfadeSetting.range == PlayerEngine.crossfadeRange) }

    /// Como en `AppEnvironment`: el motor no existe hasta la primera reproducción.
    @Test("Elegido antes de que haya motor, la primera cola ya lo lleva por delante; apagado, no se llama a nada")
    func fromTheSettingToTheSystemPlayer() async {
        let setting = CrossfadeSetting(isAvailable: true, defaults: defaults)
        let created = Counter()
        let coordinator = PlayerCoordinator(state: store.state) { [backend] in
            let engine = PlayerEngine(backend: backend)
            setting.drive(engine)
            created.value += 1
            return engine
        }
        // Sin motor todavía: cambiar el ajuste no lo crea.
        setting.isOn = true
        setting.seconds = 5
        #expect(created.value == 0)

        coordinator.play(rows("B")[0], in: album("ABC"), routeName: "album")
        #expect(created.value == 1)
        #expect(await until { coordinator.engineStatus == .playing }, "\(backend.log)")
        #expect(Array(backend.log.prefix(2)) == ["fundido 5", "cola ABC"], "\(backend.log)")

        // Se apaga con música sonando: nada hasta la siguiente cola, que lo quita.
        backend.clearLog()
        setting.isOn = false
        #expect(backend.log.isEmpty && backend.isPlaying)
        coordinator.play(rows("Y")[0], in: album("XYZ"), routeName: "album")
        #expect(await until { coordinator.engineStatus == .playing && backend.text == "X[Y]Z" }, "\(backend.text) \(backend.log)")
        #expect(Array(backend.log.prefix(2)) == ["fundido no", "cola XYZ"], "\(backend.log)")
        #expect(backend.crossfades == [5, nil])
    }

    @Test("Con la preferencia apagada de siempre, reproducir no llama a la función interna")
    func neverCalledWhenOff() async {
        let setting = CrossfadeSetting(isAvailable: true, defaults: defaults)
        let coordinator = PlayerCoordinator(state: store.state) { [backend] in
            let engine = PlayerEngine(backend: backend)
            setting.drive(engine)
            return engine
        }
        coordinator.play(rows("A")[0], in: album("ABC"), routeName: "album")
        #expect(await until { coordinator.engineStatus == .playing && backend.text == "[A]BC" })
        coordinator.play(rows("Z")[0], in: album("XYZ"), routeName: "album")
        #expect(await until { coordinator.engineStatus == .playing && backend.text == "Y[Z]" })
        #expect(backend.crossfades.isEmpty)
    }
}
