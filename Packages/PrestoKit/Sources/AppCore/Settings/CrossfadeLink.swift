import Engine
import PrestoUI

extension CrossfadeSetting {
    /// El de la app: solo existe para el usuario si el reproductor del sistema tiene la función.
    /// Preguntarlo no crea el motor ni arranca el servicio de audio.
    static func live() -> CrossfadeSetting { CrossfadeSetting(isAvailable: PlayerEngine.isCrossfadeAvailable) }

    /// Une el ajuste con el motor recién creado: le da lo elegido y le pasa cada cambio.
    ///
    /// El motor se lo dice al sistema con la siguiente cola nueva, no antes: cambiar el ajuste con música
    /// sonando no toca lo que suena.
    func drive(_ engine: PlayerEngine) {
        engine.crossfade = requested
        onChange = { [weak engine] in engine?.crossfade = $0 }
    }
}
