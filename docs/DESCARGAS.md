# Descargas y uso sin conexión

Investigación del 30-12-2026 (SDK de macOS 27.3). Estado: **aparcado, con una prueba pendiente que decide el
camino** (ver «Prueba pendiente»). No hay código de esto en Presto.

## Respuesta corta

Presto **no puede ofrecer un «Descargar» propio**. Lo que quizá sí pueda es **reproducir sin red lo que el
usuario ya haya descargado con la app Música**: la función para listar ese contenido es pública, pero nadie
ha documentado que el reproductor del sistema use la copia local cuando lo pide una app de terceros.

## Por qué no hay «Descargar» propio

- **MusicKit no descarga.** Un ingeniero de Apple lo dijo en su foro en 2022 («MusicKit doesn't offer any
  support to download any songs to the local device») y el SDK actual sigue sin ofrecerlo. En macOS ni
  siquiera existe `MusicLibrary.add`.
- **El archivo cifrado no basta: hace falta la clave, y la clave caduca.** FairPlay distingue la clave de
  streaming, que vale para la sesión, de la persistente, que se guarda en disco y solo concede el servidor de
  licencias, con fecha de caducidad y renovación. El servidor es de Apple y no hay vía documentada para que
  un tercero obtenga claves persistentes del catálogo de Apple Music. La licencia de la vía web ya traía un
  campo `renew-after` (ver `MOTOR.md`), señal de clave temporal.
- **La licencia lo prohíbe.** El acuerdo del programa de desarrolladores (3.3.6 D, MusicKit) no permite
  descargar contenido de MusicKit ni dejar que lo hagan los usuarios.
- **Descifrar o extraer el audio queda descartado** sin más análisis: es incompatible con un proyecto que
  quiere distribuirse.
- **Ningún cliente de terceros descarga catálogo por una vía autorizada.** En iOS, alguno enseña solo lo
  descargado cuando no hay red, y ese filtrado lo hace el sistema.

Sobre la app oficial: Apple no publica cuánto aguantan las descargas sin conectarse. En su foro de usuarios
se habla de unos 30 días; al reconectar vuelven a sonar sin bajarlas otra vez.

## Lo que sí existe en macOS

| Pieza | Estado |
|---|---|
| `MusicLibraryRequest.includeOnlyDownloadedContent` (macOS 14+) | Pública. Es un filtro de la petición; no hay un `isDownloaded` por canción. Apple lo presentó en la WWDC22 como base de «a fully offline experience». |
| Reproducir ese contenido sin red con `ApplicationMusicPlayer` | **Por probar.** |
| `MPMediaItem`, `MPMediaQuery`, `MPMusicPlayerController` | No disponibles en macOS: la vía de iOS no existe en una app nativa de Mac. |
| `ITLibrary` (`location`, `isCloud`, `isDRMProtected`) | Pública. Sirve para contrastar, no para reproducir. |
| Orden `download` del diccionario de AppleScript de Música | Por probar. Abre el proceso de Música (606 MB medidos en este proyecto) y pide el permiso de Automatización. Solo acepta pistas que ya estén en la biblioteca. |
| Caché del sistema de lo recién escuchado | Desconocida. No se puede prometer nada sobre ella. |

## Prueba pendiente (la hace el usuario: hay que cortar la red)

Decide si Presto puede tener un modo sin conexión **con audio**.

1. En Música, descargar dos canciones que ya estén en el historial. Elegir otra sin descargar como control.
2. Con red, comprobar que la petición con `includeOnlyDownloadedContent` devuelve las dos y no la de control.
3. Cerrar Música y Presto, y cortar la red.
4. Reproducirlas de dos formas: con el `Song` que devuelve `MusicLibraryRequest` y con la forma en que Presto
   pone hoy las canciones en la cola (la segunda puede fallar al resolver la canción en línea).
5. Dejar una entera, pasar a la siguiente y probar la de control, que debe fallar. Anotar los errores.
6. Mirar también si Presto arranca sin red: el token de la app se pide a la web.

Si no suenan, la respuesta es «no» y no hace falta más. Si suenan, repetir una vez **tras reiniciar el Mac**
antes de construir nada: el reinicio descarta que sonara gracias a claves o audio que el sistema aún tuviera
en memoria, que es justo lo que no habrá cuando alguien abra el portátil sin conexión. Queda para más
adelante repetirlo tras más de 24 horas sin red.

Falta por construir la orden de prueba (un modo de comprobación de la app firmada, como `PRESTO_PLAYBACK_CHECK`).

## Qué haría Presto según el resultado

- **Si suena:** indicador «Descargado», filtro y modo sin conexión con audio. La descarga en sí se sigue
  haciendo desde Música. `MusicLibraryRequest` deja unos 35 MB ocupados en la app (ver
  `fases/fase-3-biblioteca.md`), así que conviene leerlo en un proceso auxiliar que se cierre.
- **Si no suena:** modo sin conexión sin audio, para navegar la biblioteca, las carátulas y las letras
  guardadas, con un aviso claro. La biblioteca ya está en SQLite.
- **«Descargar en Música»** por AppleScript: para después, y solo si la prueba anterior sale bien.

## Fuentes

- Apple, foro de desarrolladores (2022): <https://developer.apple.com/forums/thread/707227>
- `includeOnlyDownloadedContent`: <https://developer.apple.com/documentation/musickit/musiclibraryrequest/includeonlydownloadedcontent>
- WWDC22, «Explore more content with MusicKit»: <https://developer.apple.com/videos/play/wwdc2022/110347/>
- Acuerdo del programa de desarrolladores: <https://developer.apple.com/support/terms/apple-developer-program-license-agreement/>
- FairPlay Streaming: <https://developer.apple.com/streaming/fps/>
- Soporte de Apple, descargar música en el Mac: <https://support.apple.com/guide/music/add-and-download-music-mus02acedfe/mac>
- En local: `MusicKit.swiftinterface`, `MPMediaQuery.h`, `ITLibMediaItem.h` y `AVContentKeySession.h` del SDK,
  y el diccionario de AppleScript de Música.
