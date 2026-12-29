# El motor de reproducción: perfilado, flags y alternativas

Documento de referencia sobre cómo suena una canción en Presto, dónde se va el tiempo, qué interruptores tiene el motor de Apple y qué otros motores podríamos usar. Fecha de las mediciones: 29-12-2026, en un M1 Pro con macOS 27.3 y 17 ms de ping a los servidores de Apple.

Los experimentos están en `../spikes/runner/exp/` y sus registros en `../spikes/runner/logs/`.

## Cómo leer los tiempos

«Hasta que suena» es el tiempo desde la orden hasta que **el reloj del audio avanza**. Es la medida más conservadora que tengo: el sistema avisa de «reproduciendo» bastante antes (31–41 ms con una canción preparada), pero no puedo comprobar desde aquí en cuál de los dos momentos sale sonido por los altavoces. El sonido real empieza en algún punto entre ambos.

## 1. Qué pasa al pulsar reproducir

Traza de una canción con el motor ya en caliente (1,07 s en esa pasada):

| Paso | Dura | Qué es |
| --- | --- | --- |
| Datos de la canción | 150–320 ms | El motor pregunta a Apple qué es ese identificador. Sobra: ya los tenemos |
| Permiso (`webPlayback`) | 235–270 ms | Apple valida la cuenta y devuelve dónde está el audio y qué servidor da la clave |
| Lista del audio (`.m3u8`) | 25–100 ms | Descarga del índice |
| Apertura en el reproductor del sistema | 35–220 ms | El reproductor de WebKit carga el índice y el primer trozo. Muy variable |
| Certificado del DRM | 21–75 ms | Se vuelve a pedir en cada canción: el motor le añade `?t=<hora>` para saltarse la caché |
| Licencia (`acquireWebPlaybackLicense`) | 245–330 ms | Apple entrega la clave de esa canción |
| De «reproduciendo» a reloj avanzando | 165–260 ms | Arranque del reproductor del sistema. Ocurre también al reanudar tras una pausa |

**La red no es el cuello de botella.** Con 17 ms de ping y la conexión ya abierta, cada petición de permiso tarda 235–248 ms: unos 220 ms son tiempo de proceso en el servidor de Apple. Cinco permisos a la vez tardan 258 ms en total, así que se pueden pedir muchos por adelantado.

**El orden es obligado.** La licencia necesita un identificador de clave que viene dentro del audio, y el audio no se conoce hasta tener el permiso. No se pueden paralelizar; solo adelantar.

**La primera canción tras abrir la app** añade una comprobación de cuenta de 0,4–0,55 s.

## 2. Escalera de resultados

| Enfoque | Hasta que suena | Estado |
| --- | --- | --- |
| MusicKit por identificador | 1,27–1,46 s | Medido |
| MusicKit pasándole los datos completos | 0,84–0,92 s | Medido |
| MusicKit con el permiso pedido por adelantado | 0,65–0,72 s | Medido |
| Dos MusicKit, cambio a la canción preparada | 0,35–0,41 s | Medido |
| **Reproductor propio, canción preparada** | **0,27–0,32 s** | Medido (aviso del sistema a los 31–41 ms) |
| Reproductor propio, sin preparar nada | 0,82 s | Medido |
| Reproductor propio, pausa y reanudar | 0,26 s | Medido (aviso del sistema a 1 ms) |

Preparar una canción en el reproductor propio cuesta 0,57–0,67 s en segundo plano (permiso 240 ms, apertura 10–20 ms, licencia 300 ms) y no interrumpe la que suena.

El suelo de 0,26 s aparece hasta al reanudar una pausa, así que es del reproductor de audio de WebKit, no de la red ni de Apple. Cebar la canción (reproducirla un instante en silencio) no lo reduce: medido 0,36–0,40 s.

## 3. Flags del motor de Apple (MusicKit JS 3.2646)

No hay que construir nada: son interruptores que ya están en el código de Apple. Columna «Fuente»: **probado** significa que lo ejecuté y medí; **leído** significa que sale de leer el código minificado y no está comprobado.

### Flags en `localStorage` (valor `"1"`, puestos antes de cargar el motor)

| Flag | Qué hace | Fuente | Resultado |
| --- | --- | --- | --- |
| `mk-console-logging` | Activa el registro interno del motor, apagado por defecto | Probado | Útil: así apareció el error oculto de la radio |
| `mk-force-audio-mse` | Reproduce canciones troceándolas por JavaScript (MSE) en vez de dar la dirección al reproductor del sistema | Probado | **Roto.** No pide la licencia y el audio avanza a 0,4× sin descifrar. Aparentaba 0,48 s |
| `mk-safari-modern-eme` | Usa la API moderna de DRM en lugar de la antigua de WebKit | Probado | Funciona, pero más lento en la prueba (2,07 s en frío). Combinado con el anterior sigue roto |
| `mk-hlsjs-song-playback` | Canciones por el reproductor hls.js, el mismo de la radio en directo | Probado | Arranque más lento (0,97 s), pero solo 74 ms de silencio entre pistas. Dio un error de licencia en una pasada |
| `mk-hlsjs-item-preloading` | Precarga de la siguiente canción en hls.js | Probado junto al anterior | Lanzó un error interno (`prefetchSource`) |
| `mk-hlsjs-version` | Elige la versión de hls.js | Leído | Sin probar |
| `mk-bag-features-overrides` | Sobrescribe `features` con un JSON | Leído | Sin probar |

### Opciones de `MusicKit.configure`

| Opción | Qué hace | Fuente |
| --- | --- | --- |
| `developerToken`, `app` | Token e identificación de la app | Probado |
| `bitrate` | Calidad: 64 por defecto, 256 la alta | Probado. **Si no se fija, reproduce a 64 kbps** |
| `features: ["x", "-y"]` | Activa `x`, desactiva `y` | Leído |
| `sourceType` | Tipo de cliente. La web de Apple usa 16, Cider 24 | Probado el 16, sin efecto visible |
| `persist` | Dónde guarda la sesión. La web de Apple usa `"cookie"` | Leído |
| `suppressErrorDialog` | Quita el diálogo de error del motor | Leído |
| `debug`, `logLevel`, `logHandler` | Registro | Leído |
| `playbackMode` | Completo, solo muestras o mixto | Leído |
| `storefrontId` | Fija la tienda del país | Leído |

### Valores de `features`

| Feature | Por defecto | Qué hace | Fuente |
| --- | --- | --- | --- |
| `seamless-audio-transitions` | Activo | Transiciones sin corte. Solo actúa con MSE, así que en WebKit no hace nada: medí 0,68 s de silencio entre pistas | Leído + medido el silencio |
| `enhanced-hls` | Inactivo | Sin uso visible en el código | Leído |
| `bookmarking` | Inactivo | Recordar la posición | Leído |
| `broadcast-radio` | Inactivo | Solo afecta a emisoras Shoutcast, no a Apple Music 1 | Leído |
| `player-accurate-timing` | — | Temporización más precisa | Leído |
| `delay-seamless-cdm-updates` | — | Retrasa aplicar la clave hasta menos de 1 s del final de la pista | Leído |
| `fetch-container-pages` | — | Lo activa la web de Apple | Probado, sin efecto visible |
| `prefer-playready`, `restrict-platforms`, `api-data-store`, `api-session-storage`, `legacy-authenticate-method` | — | No relacionados con la latencia | Leído |

### Funciones internas útiles (no documentadas por Apple)

| Función | Qué hace | Resultado |
| --- | --- | --- |
| `setQueue({items: [recursoCompleto]})` | Evita la petición de datos | Probado: ahorra 150–320 ms |
| `music._mediaItemPlayback.prepareToPlay(item)` | Pide el permiso por adelantado, sin reproducir y sin avisos de reproducción | Probado: 283 ms en segundo plano, ahorra ~240 ms al pulsar |
| Precarga automática de la siguiente | El motor prepara la siguiente de la cola al 30 % de la actual | Probado: solo adelanta el permiso; la licencia se pide igualmente al saltar |
| Aviso `mk-player-tsid` | Con él un reproductor pausa a los demás del mismo origen | Probado: se bloquea interceptando el evento `storage` |

### Error oculto de la radio en directo

La radio usa hls.js, que el motor carga la primera vez que hace falta. Si antes sonaron canciones, el primer intento falla con «undefined is not a constructor» y el motor se traga el error. Reintentar funciona (4 de 4). Sin probar: cargar hls.js al arrancar.

## 4. Motores posibles

### A. MusicKit JS tal cual

Lo que hay ahora, con los datos completos y el permiso adelantado.

- **A favor:** casi sin trabajo. Apple mantiene el reproductor, las licencias y los avisos de reproducción.
- **En contra:** 0,65–0,92 s. Silencio de 0,68 s entre pistas. Depende de funciones internas que pueden cambiar.
- **Memoria:** ~100 MB sonando.

### B. Dos MusicKit en la misma página

- **A favor:** 0,35–0,41 s en la canción prevista. No hay que reescribir el reproductor.
- **En contra:** unos 20 MB más. Al preparar una canción se avisa a Apple de una reproducción que quizá no ocurra (19 avisos en 4 canciones). Necesita bloquear el aviso entre reproductores.
- **Memoria:** 120–122 MB.

### C. Reproductor propio sobre el DRM nativo de WebKit

Un `<audio>` nuestro por canción. Pedimos nosotros el permiso y la licencia a los mismos servidores que usa MusicKit y dejamos la canción cargada y en pausa. MusicKit se queda para la sesión y la radio.

- **A favor:** 0,27–0,32 s con la canción preparada, el mejor resultado medido. Preparar no envía avisos de reproducción. Sin segundo motor. Control total: se puede preparar la siguiente de la cola y la que está bajo el ratón.
- **En contra:**
  - Hay que escribir y mantener lo que hoy hace Apple: licencias y su renovación, errores, calidades.
  - **Hay que enviar nosotros los avisos de reproducción.** Sin ellos no se actualiza tu historial ni cuentan las escuchas para los artistas. No está investigado cómo; no daría este motor por bueno sin resolverlo.
  - Llama directamente a los servicios de reproducción de la web de Apple. Si Apple los cambia, se rompe hasta que lo arreglemos. Mitigación: dejar A como respaldo.
  - Sin preparar, un clic tarda lo mismo que A (0,82 s).
  - El silencio entre pistas fue de 304 ms arrancando la siguiente al acabar la anterior. Arrancarla unos 0,28 s antes del final está sin probar.
  - Solo probado con canciones del catálogo. Sin probar: canciones subidas a tu biblioteca, vídeos, contenido restringido.
- **Memoria:** 134–137 MB con cuatro canciones cargadas a la vez y 97 MB tras liberarlas, lo que da unos 10–13 MB por canción cargada. La configuración real (una sonando y una preparada) no está medida tal cual; por esa cuenta rondaría los 110 MB.

### D. Reproductor propio troceando el audio (MSE)

Descargar los trozos y dárselos al navegador por JavaScript, como hace la radio en directo.

- **A favor:** el reproductor por trozos arranca más rápido que el del sistema (unos 40 ms del aviso al reloj en las pruebas con hls.js) y permite encadenar pistas sin corte real.
- **En contra:** sin probar para canciones. El interruptor de Apple para esto está roto, así que habría que escribirlo entero, DRM incluido. Es la opción con más trabajo.
- **Indicio de que es viable:** la radio en directo ya reproduce así, con DRM, en este mismo WebView.

### E. Chromium (Electron o CEF) con Widevine

Lo que usan Sidra y Cider.

- **Sin medir.** No he comparado su tiempo de arranque de canción con el de WebKit.
- **Lo que sí se sabe:** las dos esperas de servidor (permiso y licencia, unos 500 ms) son las mismas con cualquier motor. Chromium solo podría ganar en la apertura del audio y en el arranque del reproductor, que juntos suman 0,2–0,5 s en WebKit.
- **En contra:** Sidra ocupa 273 MB en disco. La memoria de un Electron en reposo no la he medido aquí, pero es incompatible con el tope de 150 MB. Widevine exige que Google o un tercero firme la app.
- **Cuándo valdría la pena medirlo:** si C y D no llegan al objetivo.

### F. MusicKit nativo de Apple (framework de Swift)

**Probado sin la cuenta de pago: funciona.** Prueba en `../spikes/native/main.swift`.

Lo que Apple cobra es el token automático de la app, y ese falla como se esperaba (`developerTokenRequestFailed`). Pero el framework admite un proveedor de token propio, y con el token público de la web:

- El sistema entrega un token de usuario válido para ese token.
- La biblioteca local se lee sin token alguno.
- Las canciones se construyen decodificando el mismo JSON que ya obtenemos de la API.
- `ApplicationMusicPlayer` las reproduce.

| Caso | Hasta que suena |
| --- | --- |
| Primera canción tras abrir | 1,4–2,1 s |
| Cambio directo a otra canción | 0,77–0,78 s |
| Canción preparada con `prepareToPlay` | **49–86 ms** |
| Siguiente de la cola | 0,18–0,25 s |
| Canción insertada como siguiente y salto a ella | 0,18 s |
| Salto dentro de la canción | 0,26 s |
| Pausa y reanudar | 44–61 ms |
| Radio en directo (Apple Music 1) | 2,0 s (según el estado del reproductor) |

Preparar sin reproducir tarda 0,7–1,1 s en segundo plano.

**Funciona con Music.app cerrada** (comprobado: no estaba abierta ni antes, ni durante, ni después, y el sistema no la abrió).

- **A favor:**
  - El mejor arranque medido con la canción preparada, y la pausa más rápida.
  - Es el reproductor oficial del sistema: no hay que escribir licencias ni renovaciones.
  - Sin WebView para las canciones.
- **En contra:**
  - **Memoria:** el audio lo hace un proceso del sistema, `RemotePlayerService`, con 70–82 MB. La app se quedó en 19 MB usando solo el reproductor, y subió a 53 MB en cuanto usé las peticiones de datos del framework (`MusicDataRequest`, catálogo o biblioteca local). Total: 96 MB evitando esas peticiones, 123–135 MB usándolas. Hay que pedir los datos con nuestro propio cliente.
  - **Volumen propio solo por una función interna:** `ApplicationMusicPlayer` no tiene propiedad de volumen en macOS. El reproductor que hay debajo (`MPMusicPlayerApplicationController`) sí tiene `setRelativeVolume:`, que no figura en las cabeceras públicas de macOS. Probado: al ponerlo al 10 %, el proceso de audio registró el volumen del reproductor a 0,10 y el volumen del sistema no cambió. Funciona, pero Apple puede retirarlo sin avisar; si ocurre, la app sonaría al volumen del sistema.
  - **Una sola cola:** solo se prepara lo que está en la cola. Insertar una canción como siguiente es instantáneo (1 ms) y no interrumpe la actual, y saltar a ella tarda 0,18 s. Eso cubre «la siguiente» y «la del ratón», pero de una en una.
  - La búsqueda de catálogo del framework falla con este token (no envía la cabecera `Origin`). No importa: usamos nuestro cliente de API, que sí funciona.
  - Pide un permiso del sistema la primera vez, y con firma local lo vuelve a pedir en cada compilación nueva (comprobado).
  - Sigue apoyándose en el token de la web, con el mismo punto gris que el resto.
- **Comprobado después:**
  - **Avisos de reproducción: sí.** Tras 41 s de una canción que estaba en el puesto 10 de tu historial, subió al puesto 1 en menos de 20 s. Las canciones de las pruebas anteriores, de unos 3 s cada una, también aparecían en el historial.
  - **Calidad: AAC estéreo, 44,1 kHz, unos 256–276 kbps**, según el registro del proceso de audio. Es la misma calidad que la vía web. No reprodujo sin pérdida aunque Music.app lo tenga configurado.
  - **Canción entera:** saltó al segundo 75 de una canción de 202 s y siguió avanzando a velocidad normal. No es una muestra de 30 s.
- **Comprobado a medias:**
  - **Fin de pista:** al acabar una canción pasó sola a la siguiente; el reloj se detuvo como mucho 332 ms en el cambio. No sé cuánto de eso es silencio real.
  - **Radio en directo:** el reproductor pasó a «reproduciendo» con Apple Music 1 a los 2,0 s y sin el fallo del primer intento de la vía web. No lo verifiqué con el reloj del audio.
  - **Opción interna `prioritizeStartupOverQuality`:** existe y se deja activar. En tres clics válidos no cambió nada apreciable (1,01 s sin ella, 0,85 s con ella, 0,85 s sin ella). Prueba demasiado corta para concluir.
- **Sin comprobar:**
  - Emisoras personales, canciones subidas a tu biblioteca y vídeos.
  - Si una firma estable evita que el permiso se pida en cada compilación.
  - Comportamiento en macOS 26.

**Aviso sobre las pruebas:** cualquier canción que suene, aunque sean 3 s, entra en el historial de la cuenta. Las pruebas deben usar canciones que ya estén en el historial del usuario, no listas de éxitos.

### G. Controlar Music.app por debajo

Descartado: obliga a tener abierta la app que queremos sustituir, con sus 606 MB.

## 5. Recomendación

**F, MusicKit nativo, para canciones y radio.** Pasó la prueba decisiva: funciona con Music.app cerrada.

| | C. Reproductor propio (web) | F. MusicKit nativo |
| --- | --- | --- |
| Canción preparada | 0,27–0,32 s | 49–86 ms |
| Siguiente o insertada | — | 0,18–0,25 s |
| Clic sin preparar | 0,82 s | 0,77 s |
| Pausa y reanudar | 0,26 s | 44–61 ms |
| Memoria sin interfaz | ~110 MB (estimada) | 96 MB (135 si se usan las peticiones del framework) |
| Preparar cualquier canción | Sí, varias | De una en una, en la cola |
| Volumen propio | Sí | Sí, por una función interna |
| Avisos de reproducción | Hay que escribirlos | Los hace el sistema (comprobado) |
| Radio en directo | Con MusicKit JS aparte | Incluida |
| Calidad | AAC 256 kbps | AAC 256 kbps |
| Trabajo | Mucho | Poco |

Con F, el WebView dejaría de hacer falta para reproducir. Seguiría siendo necesario para iniciar sesión solo si no sirve el token de usuario que da el sistema; ese token ya funcionó contra la API de biblioteca (HTTP 200), así que es probable que tampoco haga falta. Sin WebView, la memoria base bajaría más.

Las tres comprobaciones pendientes salieron bien: avisos de reproducción, calidad y volumen. Los dos apoyos frágiles de F son el token de la web y la función interna de volumen. C queda como alternativa si Apple cierra alguno.

## 6. Lo que queda sin saber

- En qué momento exacto sale sonido: a los 31–41 ms del aviso o a los 0,27 s del reloj.
- Cómo enviar correctamente los avisos de reproducción desde un reproductor propio.
- Si se puede cerrar el silencio entre pistas arrancando la siguiente antes del final.
- Cada cuánto hay que renovar una licencia (la respuesta de Apple trae un campo `renew-after`).
- Si Chromium arranca más rápido.
- De MusicKit nativo: cuánto silencio real hay entre pistas, y si la opción de priorizar el arranque sirve de algo.
