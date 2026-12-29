# Fase 1: esqueleto

Rama: `fase-1-esqueleto`. Empezada el 30-12-2026.

## Objetivo

Una app que abre y navega con datos reales de la cuenta: proyecto, ventana, barra lateral, navegación, cliente de la API, caché en SQLite, imágenes e instrumentación. Sin reproducción todavía.

## Decisiones y por qué

### Un paquete Swift con un módulo por responsabilidad

`Packages/PrestoKit` contiene `Metrics`, `MusicAPI`, `Store`, `Engine`, `PrestoUI` y `AppCore`. La app (`App/`) es un fichero que arranca `AppCore`.

- **Por qué:** cada módulo compila y se prueba solo con `swift test`, sin abrir Xcode, y las dependencias quedan a la vista en `Package.swift`. `PrestoUI` no puede importar `MusicAPI` ni `Store`: la interfaz solo conoce modelos de presentación.
- **Cómo deshacerlo:** fusionar módulos es mover ficheros y borrar líneas de `Package.swift`.

### La interfaz no conoce la API

`PrestoUI/DisplayModels.swift` define lo que se pinta (`MediaCard`, `Shelf`, `TrackRow`, `PageContent`…) y el protocolo `PageSource`. `AppCore` traduce las respuestas de Apple a esos modelos.

- **Por qué:** la interfaz se puede desarrollar y capturar con datos de mentira (`UIPreview`), sin red ni cuenta, y un cambio en la API de Apple no toca las vistas.

### Sin inicio de sesión: la cuenta es la del Mac

`Engine.MusicSession` pide el permiso de Apple Music al sistema y obtiene de MusicKit el token de usuario. Las peticiones de datos van por `URLSession` propio.

- **Medido:** el token de usuario tarda 20 ms la primera vez y menos de 1 ms después; la app se queda en 13 MB tras pedirlo y en 18 MB tras 21 peticiones a la API. Con las peticiones de datos de MusicKit (`MusicDataRequest`) subía a 53 MB.
- **Comprobado:** con ese token, `amp-api.music.apple.com` responde 200 a recomendaciones, escuchado recientemente, biblioteca, playlists y búsqueda.
- **Cómo deshacerlo:** el origen del token de usuario está detrás de un protocolo; el diseño alternativo con WebView está en `docs/MOTOR.md`.

### Firma con certificado local

Con firma ad hoc, macOS trata cada compilación como una app nueva y vuelve a pedir el permiso de Apple Music. Un certificado autofirmado en un llavero aparte (`~/dev/apple-music/signing/`, fuera del repositorio) lo evita.

- **Comprobado:** tras recompilar y firmar con el certificado, el permiso sigue concedido sin aviso.
- **En el repositorio:** `Scripts/build.sh` firma con el certificado solo si existe `Scripts/local-signing.env`; sin él, la app compila con firma ad hoc en cualquier Mac.

### La API de biblioteca es lenta: caché obligatoria

Medido con 17 ms de ping: 0,8–1,2 s por página de 25 elementos de la biblioteca; el catálogo, 200–300 ms. Las recomendaciones de Inicio pesan 245 KB y tardan 1,3 s.

- **Consecuencia:** toda pantalla se pinta desde la caché y se revalida en segundo plano.

## Reparto del trabajo

Tres agentes en paralelo, cada uno en su carpeta y sin tocar git: `MusicAPI`, `Store` y `PrestoUI`. La sesión principal escribió el esqueleto, `Metrics`, `Engine`, el contrato de la interfaz y la integración.

## Mediciones

Pendiente: se rellenan al integrar.

## Pruebas

Pendiente.

## Pendiente y bloqueos

Pendiente.
