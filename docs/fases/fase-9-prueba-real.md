# Fase 9 — La app real, con una cuenta de verdad

Rama `trabajo/fase-9-prueba-real`, sobre `556b929`. 31-12-2026, macOS 27.3. Hasta aquí toda la fase 9 se había probado con reproductores y servidores de mentira.

**Cómo se ha hecho.** La app en Release, abierta detrás de las demás, con el Mac silenciado y el volumen de Presto a cero: nadie ha oído nada, así que **lo que se dice aquí del sonido sale de posiciones y estados, no del oído**. Datos en una carpeta temporal y edición apagada, salvo en la prueba de edición. Otras compilaciones usaban el Mac a la vez (carga de 15 a 45): los tiempos son peores que con el Mac libre.

Han sonado cinco canciones distintas del historial y un videoclip de la biblioteca, siempre los mismos. Ninguna emisora.

## 1. Lo básico

| Qué | Resultado |
| --- | --- |
| Primera vez, sin datos: ventana / primer contenido | 0,50 s / 2,2 s |
| Primera sincronización (unas 3.000 canciones, 800 álbumes y 6.700 pistas de playlists) | 36,5 s, 125 peticiones |
| Con datos: primer contenido / sincronización | 0,78 s / 2,0 s, 4 peticiones |
| Página nueva / ya visitada | 0,9–2,0 s / 27–89 ms |
| Clic → suena, la primera vez | 1,3–1,8 s |
| Reanudar / saltar / siguiente / anterior | 23–210 ms / 77–165 ms / 240–255 ms / 540 ms |
| Lo que dice la barra frente al reproductor del sistema | mediana 0,000–0,03 s |
| La siguiente, sola | siempre, también al acabar la lista |

**Memoria y procesador, abierta 18 minutos y cambiando de página cada 15 segundos:** la app se queda en 70 MB desde el segundo minuto (74 al final) y el servicio de audio en 69. Gasta un 2 % de un núcleo, y lo más que se ha parado la ventana son 0,17 s. Con cinco canciones y fundido, 56 MB fijos.

Las páginas principales, y un álbum, un artista y una playlist, salen completas y con carátulas. También van «repetir una» (la barra vuelve a cero en menos de una décima), «repetir todo», el aleatorio y saltar desde fuera de la app, como el Centro de Control.

**La migración con la base de una persona:** una copia de la que tenía el dueño, de la versión 3 del esquema, pasa a la 7 entera, `integrity_check` da «ok» y la sincronización siguiente son 5 peticiones.

## 2. Fundido y final de canción

Con cinco canciones avanzando solas, sin fundido y con seis segundos:

- **MusicKit cambia de canción a mitad del solape.** Con seis segundos, la nueva ya va por el 3,03–3,05 cuando el sistema dice que es la actual. Ha sido igual en todos los cambios. El motor y la barra lo siguen en el acto (la barra, en 0,2–0,3 s).
- **Añadir la canción siguiente dentro del solape no mueve la posición.** Era lo primero de la lista de [fase-8-fundido.md](fase-8-fundido.md#8-lo-que-falta-por-oír). Que no se oiga nada raro sigue sin saberse.
- **Saltar dentro del solape** (a 3 s del final, con seis de fundido): no hay fundido. La canción acaba y la siguiente empieza desde cero, sin espera.
- **Encenderlo o apagarlo con música sonando** vale desde la siguiente cola nueva, como estaba diseñado: tras pulsar «siguiente» ya funde, o deja de fundir. Si se apaga y se deja avanzar sola, siguen fundiendo las que ya iban en esa cola: visto en dos cambios seguidos.
- **Quitar la siguiente durante el solape**, cuando era la última: la que sonaba sigue y la lista acaba bien, un segundo tarde. El sistema recoloca el audio, así que puede oírse un corte.
- **La última de la lista** acaba entera y el motor se para.

## 3. Letra

La petición con traducción y pronunciación (`extend=ttmlLocalizations`, `l[lyrics]`, `l[script]`) **la acepta**: 200, ningún 400, entre 250 y 340 ms. De 17 letras miradas, sin guardar ningún texto:

- Las localizaciones llegan dentro del propio TTML, y el analizador las entiende todas. Con la app en español Apple manda `es-MX` para `es-ES`; muchas son automáticas (`automaticallyCreated="true"`) y algunas traen también la voz de fondo.
- **Fallo, arreglado:** dos traían una traducción o una pronunciación idéntica al original. Se ofrecía el botón y no cambiaba nada. Ahora no cuenta como traducción.
- Sin letra, Apple contesta 404 y sale «no disponible». `hasLyrics` coincidió en las cinco canciones del historial.

No ha salido ninguna pronunciación con tiempos por sílaba. Eso sigue solo con ejemplos inventados.

## 4. Vídeo

Un videoclip de la biblioteca, con escucha privada: ventana en 148 ms, avanza a los 3,7–5,1 s, salta y pausa bien, 0 fotogramas perdidos de 333. Al abrirlo la música se pausa; al cerrarlo el motor se suelta, la música sigue en pausa donde estaba y al reanudar suena en 0,2 s. Con el vídeo, 78 MB de la app y 104 de WebKit; cerrado, quedan 21 de WebKit.

## 5. Edición de la biblioteca

22 pasos de 22 contra la cuenta. **Al acabar estaba igual, identificador a identificador**: canciones, álbumes y playlists, con las mismas fechas de cambio.

- **Varias a la vez:** una playlist con 120 canciones (una petición con 100 y otra con 20), en su orden; diez más de golpe; y 30 quitadas, una petición por canción. **Apple admite cien por petición y no frena treinta seguidas**: tardan 10,9 s en enviarse, y la pantalla cambia en el primer milisegundo.
- Un álbum añadido tarda seis segundos en verse en la lista de Apple; una playlist borrada, de uno a siete en desaparecer de ella.
- **Lo que ya no se prueba si no se pide** (`--con-huella`): marcar una favorita, que cambia sin remedio la fecha de la playlist de favoritas, y añadir canciones sueltas de fuera, que una vez dejó un álbum vacío.

**Cómo quedó todo.** La cuenta se leyó otra vez al final: los mismos identificadores y las mismas fechas de las playlists. En el Mac, tras devolver la caché desde la copia, todos los archivos de Presto y sus preferencias tenían la misma suma que antes de empezar. La base de datos y las preferencias no han cambiado en ningún momento. La caché de carátulas ha vuelto a cambiar después: la llenan las pruebas de las otras ramas (ver abajo). Lo que no se puede deshacer es que las cinco canciones han vuelto a sonar varias veces; en «Escuchado recientemente» siguen en su orden.

## 6. Fallos encontrados

| Fallo | Estado |
| --- | --- |
| Traducción o pronunciación igual que el original | Arreglado |
| Con la lista acabada, mover la barra la dejaba en el sitio nuevo, y al reproducir sonaba el principio | Arreglado: vuelve al principio |
| La prueba de edición daba por malo borrar una playlist: preguntaba por su identificador, que sigue respondiendo un rato | Arreglado: mira la lista |
| **La ventana se queda parada entre 0,6 y 1,6 s al pasar sola a la siguiente canción, si se ha abierto la cola** | **Sin arreglar** |
| Cada prueba deja un archivo vacío en `~/Library/Preferences` | Sin arreglar |
| `UIPreview` y las pruebas guardan carátulas en la caché de la app de verdad | Sin arreglar |

### La ventana se para al cambiar de canción con la cola abierta

**Cómo verlo:** `Scripts/queue-check.sh --con-mi-cuenta "queue,play:0,wait:2,tail:3,changes:12,wait:3,tail:3,changes:12,wait:3"`. Sale en «Hilo principal ocupado».

| Caso | Lo más que se para |
| --- | --- |
| Cola abierta, pasa sola a la siguiente | 0,6–1,6 s, casi siempre |
| Cola abierta y cerrada antes del cambio | 1,4 s |
| Cola sin abrir en toda la sesión | 0,15 s |
| Cola abierta, botón «siguiente» | 0,18 s |
| Cola abierta, pasa sola, **sin ninguna animación** | 0,13–0,23 s |

La música no se corta y la app se recupera sola. No es trabajo de Presto: el hilo principal está parado dentro de `CA::Context::commit_transaction`, esperando un candado y al compositor. Tampoco depende de las carátulas animadas ni de la página. Quitando las animaciones de una en una (título, cola, botones, desenfoque) sigue igual; solo desaparece quitándolas todas. La ventana estaba a la vista, pero detrás de otras apps: **con Presto delante no se ha podido medir**, y es lo primero que hay que mirar.

Está en la interfaz (`PrestoUI/Queue` y `PrestoUI/Player`), que otra rama está cambiando, y no hay un arreglo pequeño a la vista. Una pista: con «siguiente» la canción pasa por «cargando» y no ocurre; al cambiar sola pasa de sonar a sonar.

### Archivos de las pruebas en `~/Library/Preferences`

Las pruebas crean `UserDefaults(suiteName: "presto.tests.<UUID>")` y los vacían, pero el archivo queda: 42 bytes cada uno, unos cuarenta por pasada, más de nueve mil en este Mac. No afectan a la app. No se han borrado.

### `UIPreview` escribe en la caché de la app de verdad

`UIPreviewApp` llama a `ArtworkPipeline.configure()` sin carpeta, y sin ella se usa `~/Library/Caches/app.presto.Presto/Artwork`, la misma de la app. No se ve en pantalla, pero ocupa parte de sus 300 MB. Bastaría con darle una carpeta propia.

## 7. La compilación de publicación

`Scripts/build.sh Release --publica` compila y pasa su comprobación. Abierta con una copia de los datos en otra carpeta personal (`open --env CFFIXED_USER_HOME=/carpeta`, que es del sistema y no de Presto), migra, sincroniza y enseña Inicio con carátulas en menos de 25 segundos; 74 MB.

**No tiene modo de prueba, así que no se ha pulsado reproducir en ella.** Lo que se ha hecho es firmar la de pruebas igual (`codesign --options runtime`, sin permisos especiales) y pasarle una cola entera: reproduce, pausa, salta, cambia de canción y enseña la letra sin diferencias. Lo único que cambia entre las dos es `PRESTO_PUBLICA`. Falta un clic a mano.

## 8. Lo que sigue sin comprobar

- **Nada se ha oído.** Si el fundido suena bien, con 6, 1 y 12 segundos, y entre canciones de un mismo disco.
- **La reproducción automática**: pondría emisoras, con música que el dueño no ha elegido.
- La ventana parada al cambiar de canción, con Presto delante.
- La tecla multimedia con la ventana de vídeo, y VoiceOver.
- Marcar favoritas y añadir canciones sueltas con esta versión: por la huella que dejan.
- El diálogo de permiso en un Mac limpio.
- Pulsar reproducir en la compilación de publicación.

Un detalle que no es de Presto: la cuenta tiene seis canciones guardadas dos veces en el mismo álbum, con el mismo número de catálogo, y salen dos veces. No se ha mirado qué enseña Música.

## 9. Lo que queda para las próximas veces

`Scripts/queue-check.sh` recorre una cola entera en la app real con un guion de pasos, y compara el motor, la barra y el reproductor del sistema cada 50 ms. `Scripts/edit-check.sh` prueba varias canciones a la vez. Todo dentro de `#if !PRESTO_PUBLICA`.

Para deshacerlo: cada cosa va en su commit. `git revert` de los de `QueueCheck` y `EditCheck` quita las pruebas sin tocar la app.
