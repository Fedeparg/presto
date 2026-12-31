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
| **La ventana se queda parada entre 0,6 y 1,6 s al pasar sola a la siguiente canción, si se ha abierto la cola** | **Causa encontrada; sin arreglar**: lo que lo resuelve cambia lo que se ve |
| Con Presto delante, la ventana se para entre 0,3 y 1 s al cambiar de canción, también sin la cola | Sin arreglar |
| **La app se cerró sola una vez, al leer la posición** (`MusicKitBackend.sampleTime()`) | **Sin arreglar** |
| Cada prueba deja un archivo vacío en `~/Library/Preferences` | Sin arreglar |
| `UIPreview` y las pruebas guardan carátulas en la caché de la app de verdad | Arreglado |

### La ventana se para al cambiar de canción con la cola abierta

**Cómo verlo:** `Scripts/queue-check.sh --con-mi-cuenta "queue,play:0,wait:2,tail:3,changes:12,wait:3,tail:3,changes:12,wait:3"`. Sale en «Hilo principal ocupado».

| Caso | Lo más que se para |
| --- | --- |
| Cola abierta, pasa sola a la siguiente | 0,6–1,6 s, casi siempre |
| Cola abierta y cerrada antes del cambio | 1,4 s |
| Cola sin abrir en toda la sesión | 0,15 s |
| Cola abierta, botón «siguiente» | 0,18 s |
| Cola abierta, pasa sola, **sin ninguna animación** | 0,13–0,23 s |

La música no se corta y la app se recupera sola. Esa tabla es de la primera prueba; lo que sigue, de la segunda (rama `trabajo/fase-9-paron-cola`), que buscó la causa.

**Hacen falta dos cosas a la vez, y solo una es de Presto:**

1. **Tras cada cambio de canción, el servidor de ventanas de macOS va muy lento entre dos y tres segundos.** Un programa aparte, con una ventana de 40 puntos que no hace nada más, tarda entonces unos 0,1 s en pintar cada vez. No es por lo que pinta Presto: con la barra y la cola congeladas ocurre igual (seis cambios de seis), y cambiando la barra y la cola sin que cambie la música no ocurre (tres de tres). Quien más trabaja de más en esos segundos, aparte del propio servidor, es `MediaRemoteUIService`, la parte del sistema que enseña «Ahora suena»: del 16 al 39 % de un núcleo. Que sea el culpable es una sospecha, no está demostrado.
2. **Al avanzar la cola, AppKit recalcula por qué zona se puede arrastrar la ventana, y espera al servidor.** `RootView` esconde el fondo de la barra de herramientas, y eso pone `titlebarAppearsTransparent`. Con la barra de título transparente, AppKit tiene en cuenta también las vistas de debajo: cada fila de la cola que se mueve o se quita lanza `-[NSWindow _resetDragMargins]`, que ata lo siguiente que se pinta a una respuesta del servidor. Con el servidor libre no se nota; con el servidor lento, el hilo principal se queda esperando.

Lo que lo demuestra, con el peor parón de cada cambio de canción, en milisegundos y con Presto detrás de otras apps (carga del Mac de 4 a 49):

| Caso | Peor parón de cada cambio |
| --- | --- |
| Cola abierta, sin tocar nada (nueve pasadas) | 1062, 1127, 1050, 1243 · 234, 759, 1172, 1710 · 977, 1296, 328, 655 · 1497, 345, 328, 474 · 1225, 1088, 1580, 1223 · 1656, 315, 1736 · 1126, 975, 1346 · 1516, 165, 154 · 984, 1571, 1462 |
| Anulando `_resetDragMargins` (solo para probar) | 155, 143, 149, 152 · 137, 158, 137, 133 |
| Sin esconder el fondo de la barra de herramientas | 134, 154, 158, 140 · 147, 155, 150, 126 · 144, 148, 141, 130 |
| La lista de la cola cambia 3 s después que la barra | 150, 145, 178 |
| La lista de la cola cambia 0,7 s después | 312, 319, 623, 299 · 312, 336, 307, 333 |
| Con la música de verdad, el mismo cambio de barra y cola hecho a mano 0,3 s después de cambiar la canción | 797, 1064 · 276, 206 |
| Ese mismo cambio, 4 s después | menos de 100 · menos de 100 |

Sin tocar nada, 24 de 32 cambios pasan de 0,6 s. Con cualquiera de las tres primeras pruebas, ninguno de 23 pasa de 0,18 s.

Encaja con lo que no se entendía: con «siguiente» la interfaz cambia antes de que el servidor se atasque, y en `UIPreview` no se reproduce porque no suena nada.

**Con Presto delante** solo hay dos pasadas en las que consta que lo estaba, y son pocas:

| Presto delante | Peor parón de cada cambio |
| --- | --- |
| Cola abierta | 189, 788, 347, 386 |
| Cola sin abrir | 344, 965, 711, 466 |

O sea que delante también se para, pero ahí no hace falta la cola. En otra pasada igual sin cola (451, 484, 332, 306), en la que no se apuntó si estaba delante, los hilos dicen qué pasa: la app espera al servidor mientras otros hilos le mandan los fotogramas de las carátulas animadas. Sin ellas y sin cola, 151, 131, 145, 140; sin ellas y con cola, 1033, 308, 1081, 1036. Esas dos se lanzaron también para verlas delante, pero justo después de que un aviso del sistema se quedara con el foco: lo más probable es que Presto estuviera detrás. Las soluciones de arriba no se han podido medir delante por lo mismo.

**No se ha cambiado nada en la interfaz**, porque lo que funciona cambia lo que se ve. Para elegir:

- **Dejar el fondo de la barra de herramientas** (quitar una línea de `RootView`). Lo resuelve, pero sale una franja gris con una línea debajo en lo alto de la página.
- **Que la lista de la cola avance tres segundos después que la barra.** Lo resuelve sin quitar ninguna animación, pero durante ese rato la cola enseña la canción anterior.
- **Probar antes sin «Ahora suena» en la barra de menús** (Ajustes del Sistema). Si el servidor deja de atascarse, el fallo es de macOS y no compensa cambiar Presto. No se ha probado: es un ajuste del dueño.

Descartado: poner `titlebarAppearsTransparent = false` desde AppKit, `.toolbarBackground(.clear)` y `.scrollEdgeEffectHidden` (o sale la franja, o no lo resuelve), y anular el método de AppKit, que es privado. No hay prueba automática: sin música de verdad no ocurre.

### La app se cerró sola al leer la posición

Una vez en unas cuarenta pasadas, a los 12 segundos de abrirla y con el Mac muy cargado: `EXC_BAD_ACCESS` en `-[MPMusicPlayerApplicationController _snapshot]`, llamado por `currentPlaybackTime` desde `MusicKitBackend.sampleTime()`, que lee la posición fuera del hilo principal. El comentario de `PlayerBackend.swift` ya avisaba de que eso era una suposición «sin que se haya visto un fallo»: ya se ha visto uno. Era la app sin ningún cambio en el reproductor, solo con el vigilante de parones. La prueba de la cola lee la posición cada 50 ms, mucho más a menudo que la app en uso normal, así que ahí debería ser bastante más raro. No se ha tocado: leerla en el hilo principal probablemente lo evitaría, pero esa lectura espera al servicio de audio y puede parar la ventana.

### Archivos de las pruebas en `~/Library/Preferences`

Las pruebas crean `UserDefaults(suiteName: "presto.tests.<UUID>")` y los vacían, pero el archivo queda: 42 bytes cada uno, unos cuarenta por pasada, más de nueve mil en este Mac. No afectan a la app. No se han borrado.

### `UIPreview` escribe en la caché de la app de verdad

`UIPreviewApp` llamaba a `ArtworkPipeline.configure()` sin carpeta, y sin ella se usaba `~/Library/Caches/app.presto.Presto/Artwork`, la misma de la app. Lo mismo hacía cualquier prueba de `swift test` que tocara la canalización sin configurarla antes. No se veía en pantalla, pero ocupaba parte de sus 300 MB.

**Arreglado:** sin carpeta no se guarda nada en disco (la app siempre da la suya), y `UIPreview` usa `~/Library/Caches/app.presto.UIPreview`. Lo que ya hubiera en la de la app sigue ahí; se irá solo al llegar al tope.

**Al fusionar con `trabajo/fase-9-reproductor`** choca una línea de `UIPreviewApp.swift`: hay que quedarse con lo que añade esa rama y con el `configure` de esta, el que lleva carpeta. El resto entra solo.

## 7. La compilación de publicación

`Scripts/build.sh Release --publica` compila y pasa su comprobación. Abierta con una copia de los datos en otra carpeta personal (`open --env CFFIXED_USER_HOME=/carpeta`, que es del sistema y no de Presto), migra, sincroniza y enseña Inicio con carátulas en menos de 25 segundos; 74 MB.

**No tiene modo de prueba, así que no se ha pulsado reproducir en ella.** Lo que se ha hecho es firmar la de pruebas igual (`codesign --options runtime`, sin permisos especiales) y pasarle una cola entera: reproduce, pausa, salta, cambia de canción y enseña la letra sin diferencias. Lo único que cambia entre las dos es `PRESTO_PUBLICA`. Falta un clic a mano.

## 8. Lo que sigue sin comprobar

- **Nada se ha oído.** Si el fundido suena bien, con 6, 1 y 12 segundos, y entre canciones de un mismo disco.
- **La reproducción automática**: pondría emisoras, con música que el dueño no ha elegido.
- Las soluciones para la ventana parada, con Presto delante; y si el atasco del servidor de ventanas desaparece sin «Ahora suena» en la barra de menús.
- La tecla multimedia con la ventana de vídeo, y VoiceOver.
- Marcar favoritas y añadir canciones sueltas con esta versión: por la huella que dejan.
- El diálogo de permiso en un Mac limpio.
- Pulsar reproducir en la compilación de publicación.

Un detalle que no es de Presto: la cuenta tiene seis canciones guardadas dos veces en el mismo álbum, con el mismo número de catálogo, y salen dos veces. No se ha mirado qué enseña Música.

## 9. Lo que queda para las próximas veces

`Scripts/queue-check.sh` recorre una cola entera en la app real con un guion de pasos, y compara el motor, la barra y el reproductor del sistema cada 50 ms. Con `PRESTO_QUEUE_THREADS=/ruta.txt` apunta qué hacía cada hilo de la app en cada parón de la ventana (`StallWatcher`). `Scripts/edit-check.sh` prueba varias canciones a la vez. Todo dentro de `#if !PRESTO_PUBLICA`.

Para deshacerlo: cada cosa va en su commit. `git revert` de los de `QueueCheck` y `EditCheck` quita las pruebas sin tocar la app.
