# Prototipos de la fase 0

Código desechable para comprobar los riesgos antes de construir la app. No forma parte de Presto.

- `webkit-probe/`: ¿tiene FairPlay el WebKit de macOS? Carga la web de Apple Music en un `WKWebView`.
- `phase0/`: inicio de sesión, API nativa, reproducción, radio, letras y memoria con un motor ligero propio.
- `runner/`: banco de pruebas del motor web. `run.sh <experimento.js>` ejecuta un experimento de `exp/` y deja el registro en `logs/`.
- `native/`: MusicKit nativo sin cuenta de pago, con el token de la web.
- `carrera-posicion/`: por qué el reproductor solo se toca desde el hilo principal. No es de la fase 0 y sigue valiendo: conviene pasarla con cada macOS nuevo. Se compila como dice al principio.
- `servicio-callado/`: qué órdenes al reproductor cuelgan la app si el servicio de audio no contesta. Como la anterior.

Las demás se compilan, una por carpeta, con `swiftc main.swift` dentro de un `.app` mínimo. Los resultados están en `../PLAN.md` y `../docs/MOTOR.md`.
