# Fase 9 — La app real, con una cuenta de verdad

Rama `trabajo/fase-9-prueba-real`, sobre `556b929`. 31-12-2026, macOS 27.3. Hasta aquí toda la fase 9 se había probado con reproductores y servidores de mentira.

**Cómo se ha hecho.** La app en Release, abierta detrás de las demás, con el Mac silenciado y el volumen de Presto a cero: nadie ha oído nada, así que **lo que se dice aquí del sonido sale de posiciones y estados, no del oído**. Datos en una carpeta temporal y edición apagada, salvo en la prueba de edición. Otras compilaciones usaban el Mac a la vez (carga de 15 a 45): los tiempos son peores que con el Mac libre.

Han sonado cinco canciones distintas del historial y un videoclip de la biblioteca, siempre los mismos. Ninguna emisora.

## 1. Lo básico

| Qué | Resultado |
| --- | --- |
| Primera vez, sin datos: ventana / primer contenido | 0,50 s / 2,2 s |
| Primera sincronización, de una biblioteca grande | 36,5 s |
| Con datos: primer contenido / sincronización | 0,78 s / 2,0 s, 4 peticiones |
| Página nueva / ya visitada | 0,9–2,0 s / 27–89 ms |
| Clic → suena, la primera vez | 1,3–1,8 s |
| Reanudar / saltar / siguiente / anterior | 23–210 ms / 77–165 ms / 240–255 ms / 540 ms |
| Lo que dice la barra frente al reproductor del sistema | mediana 0,000–0,03 s |
| La siguiente, sola | siempre, también al acabar la lista |

**Memoria y procesador, abierta 18 minutos y cambiando de página cada 15 segundos:** la app se queda en 70 MB desde el segundo minuto (74 al final) y el servicio de audio en 69. Gasta un 2 % de un núcleo, y lo más que se ha parado la ventana son 0,17 s. Con cinco canciones y fundido, 56 MB fijos.

Las páginas principales, y un álbum, un artista y una playlist, salen completas y con carátulas. También van «repetir una» (la barra vuelve a cero en menos de una décima), «repetir todo», el aleatorio y saltar desde fuera de la app, como el Centro de Control.

**La migración con la base de una persona:** una copia de una que ya se usaba, de la versión 3 del esquema, pasa a la 7 entera, `integrity_check` da «ok» y la sincronización siguiente son 5 peticiones.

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
| **La app se cerró sola una vez, al leer la posición** (`MusicKitBackend.sampleTime()`) | Arreglado: el reproductor solo se toca desde el hilo principal |
| Cada prueba deja un archivo vacío en `~/Library/Preferences` | Arreglado después, en `trabajo/fase-9-publicacion` |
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

> **Resuelto en la fase 10 para la cola, sin cambiar lo que se ve**: [fase-10-paron.md](fase-10-paron.md). Allí se cuenta también por qué estas cifras pueden llevar parones de otra causa.

**No se ha cambiado nada en la interfaz**, porque lo que funciona cambia lo que se ve. Para elegir:

- **Dejar el fondo de la barra de herramientas** (quitar una línea de `RootView`). Lo resuelve, pero sale una franja gris con una línea debajo en lo alto de la página.
- **Que la lista de la cola avance tres segundos después que la barra.** Lo resuelve sin quitar ninguna animación, pero durante ese rato la cola enseña la canción anterior.
- **Probar antes sin «Ahora suena» en la barra de menús** (Ajustes del Sistema). Si el servidor deja de atascarse, el fallo es de macOS y no compensa cambiar Presto. No se ha probado.

Descartado: poner `titlebarAppearsTransparent = false` desde AppKit, `.toolbarBackground(.clear)` y `.scrollEdgeEffectHidden` (o sale la franja, o no lo resuelve), y anular el método de AppKit, que es privado. No hay prueba automática: sin música de verdad no ocurre.

### La app se cerró sola al leer la posición

Una vez en unas cuarenta pasadas, a los 12 segundos de abrirla y con el Mac muy cargado: `EXC_BAD_ACCESS` en `objc_retain`, desde `-[MPMusicPlayerApplicationController _snapshot]`, desde `MusicKitBackend.sampleTime()`, que leía la posición en otro hilo. El hilo principal estaba ocioso. Arreglado en la rama `trabajo/fase-9-cierre-posicion`.

**La causa.** Debajo de MusicKit hay un objeto de MediaPlayer que guarda la última posición que le ha dado el servicio de audio (`_serverTimeSnapshot`) y la extrapola con el reloj. No la protege ningún candado: quien la lee coge el puntero y lo retiene después, y si entretanto otro hilo la cambia, retiene memoria liberada. Desensamblando MediaPlayer se ve quién la escribe:

- **el sistema, en el hilo principal**, con cada aviso del servicio (más de cien en 40 segundos de prueba);
- **cada orden** (sonar, pausar, saltar, mover la posición), que la borra en el hilo en que se da;
- **la propia lectura**, si no hay posición guardada: la pregunta, espera la respuesta y la guarda.

Y una cosa que no se sabía: `await player.play()`, `prepareToPlay()` y `skipToNextEntry()` no se quedan en el hilo de quien llama. MusicKit las ejecuta en otro, así que las órdenes de Presto también borraban la posición fuera del principal.

**Demostrado** con `spikes/carrera-posicion/carrera.m`, que usa el código de MediaPlayer con un servicio de mentira, sin cuenta ni sonido. Tres pasadas de 10 segundos, siempre igual:

| Caso | Resultado |
| --- | --- |
| Todo en el hilo principal: lecturas, avisos y órdenes | Aguanta: 30 millones de lecturas, 270.000 avisos, 600.000 órdenes |
| Seis lecturas a la vez fuera, sin que nadie escriba | Aguanta: 26 millones |
| Seis lecturas a la vez justo después de una orden | Se cierra en 1 ms |
| **Una sola** lectura fuera y los avisos del sistema | Se cierra en 1 ms |
| Lecturas fuera, **en fila**, y los avisos | Se cierra en menos de 10 ms |
| Una lectura fuera y órdenes en el principal | Se cierra en 30–40 ms |

La pila es la misma que la del informe. O sea que poner en fila nuestras lecturas no habría servido. **Lo que no se sabe es cuál de los que escriben coincidió aquella vez**: el informe solo enseña al que lee.

**El arreglo.** Quien escribe es el sistema y lo hace en el hilo principal, así que todo va ahí:

- La posición se lee y se escribe en el hilo principal.
- Las funciones asíncronas de MusicKit pasan por `onMainThread`, que las ejecuta en el principal con un ejecutor propio (`MainThreadExecutor`).
- `PlayerBackend.swift` importa MusicKit sin `@preconcurrency`: con eso el compilador rechaza leer la posición desde otra tarea y llamar a `player.play()` sin `onMainThread` (comprobado con los dos). Una prueba impide quitar esa protección, y `Scripts/queue-check.sh` da por fallida la pasada si algo toca el reproductor desde otro hilo.

**El precio.** Leer la posición guardada cuesta casi siempre menos de 0,2 ms; lo que tarda es preguntarla cuando una orden la acaba de borrar. Pero el servicio la manda sin que se la pidan, y tarda lo mismo: 2 ms tras mover la posición, de 4 a 8 al pausar, de 10 a 37 al empezar a sonar y 88 al cambiar de canción. Así que `PositionReader` espera a que llegue, sin ocupar el hilo, y nunca la pregunta: a los 300 ms da la última que se sabe. Para saber si ha llegado se mira `serverTimeSnapshot`, que es interna. Si Apple la quita, le cambia el tipo o la deja siempre vacía, se nota y se lee sin mirar: todo funciona igual, pero se para lo que dice la columna de en medio. Si solo tardaba (quizá una emisora, siendo lo primero que suena), en cuanto se ve una vez se vuelve a esperar.

| Lo que para el hilo principal cada llamada, como mucho | Antes | Todo en el principal, sin más | Ahora |
| --- | --- | --- | --- |
| Leer la posición | 0,1 ms (y 88 en otro hilo) | **81 ms** | 0,1–1,6 ms |
| Preparar / sonar / siguiente | en otro hilo | 7 / 2 / 3 ms | 12 / 3 / 5 ms |
| Mover la posición, sonando | 0 (67–72 ms en otro hilo) | 57–68 ms | **54–68 ms** |
| Mover la posición, en pausa | — | — | 5 ms |

| La pasada entera | Antes (2 pasadas) | Ahora (2 pasadas) |
| --- | --- | --- |
| Clic → suena | 1.340 y 1.403 ms | 1.305 y 1.339 ms |
| Siguiente → suena | 258 y 264 ms | 249 y 254 ms |
| Mover la posición → suena | 94–99 ms | 78–92 ms |
| La barra frente al sistema: mediana / lo más | 0 / 234 y 265 ms | 0 / 178 y 200 ms |

La segunda de «ahora» no repite los mismos pasos: salta desde fuera, funde, mueve la posición en pausa y deja acabar la lista. Son pocas pasadas y con otras compilaciones en marcha: valen para ver que no ha empeorado, no para decir que ha mejorado.

**Lo que queda, y es a propósito: al soltar la barra con música, la ventana se para unos 60 ms** (unos cuatro fotogramas), una vez. También al volver al principio con «anterior». MediaPlayer espera ahí la respuesta del servicio. Antes no se notaba porque iba en otro hilo, que es lo que podía cerrar la app. Con una flecha pulsada en la barra no se suma: el primer salto sale en el acto y, de los que van detrás a menos de 250 ms en la misma canción, solo el último (`PlayerEngine.seekGap`). Ese sale hacia donde ha llegado la barra mientras se esperaba, para que no dé un paso atrás.

**Sin probar:** «anterior» en los tres primeros segundos (`skipToPreviousEntry`, que usa el mismo camino que «siguiente»), la canción preparada al pasar el ratón y las emisoras.

### Y si el servicio de audio no contesta

Una orden que espera respuesta para el hilo que la da. MediaPlayer se rinde a los 4 s, pero manda soltar la conexión al hilo principal: si es él quien espera, **no se sale nunca**. Lo enseña `spikes/servicio-callado/callado.m`, con el código de MediaPlayer y un servicio de mentira que se calla:

| Esperan respuesta: la app se cuelga | No la esperan: vuelven en el acto |
| --- | --- |
| Preguntar la posición o el estado sin tenerlos guardados, preguntar la canción actual o el modo de repetir, mover la posición, elegir una entrada de la cola | Sonar, pausar, parar, siguiente, volver al principio, volumen, cambiar el modo de repetir |

Preparar una cola y cambiarla son asíncronas de verdad, y MediaPlayer se rinde a los 9 y a los 4 s sin parar a nadie (leído en su código, no probado).

**Lo que hace Presto:**

- **Leer no pregunta nunca** (`PositionReader`). La espera de 300 ms es una por orden, no por lectura: una emisora que no mandara posición no la paga cada vez. Si no llega nada, actúan los plazos del motor (1,5 s para un salto, 12 para una canción).
- `isPlaying` y `hasLostQueue` tampoco preguntan: `playbackStatus` y `currentEntry` son valores que MusicKit guarda y pone al día con cada aviso. En las pasadas de la prueba se leyeron cientos de veces, y MediaPlayer solo recibió entre 5 y 11 preguntas.
- **Mover la posición e ir a una fila que no es la siguiente** esperan antes, sin parar el hilo, a tener noticias del servicio desde la orden anterior. A los 4 s sin ellas no se piden: se prueba una vez con una cola nueva desde ese segundo, y si tampoco, sale el error. En pausa solo se recuerda el sitio. Mientras esperan no se dan por mandadas: pausar, mover o pulsar otra canción entretanto parte de lo que se ha pedido, no de lo que lleva el sistema.

**Lo que sigue pudiendo colgar la app**, si el servicio se queda callado (no si se cierra, que eso se nota):

1. Que se calle justo entre su último aviso y un salto en la barra, «anterior» o el clic en una fila lejana de la cola. Con una canción sonando tranquila el último aviso puede ser de hace minutos, así que un servicio que se hubiera colgado entretanto no se detecta. **Con una cola recién puesta pasa lo mismo**: ponerla no borra la posición guardada, y la de la canción anterior cuenta como noticia. Desde que se pulsa una canción hasta que se le manda sonar (o hasta que acaba de prepararse, si empieza a mitad o en pausa), mover la barra o elegir otra fila no espera a nada. No se distingue a propósito: el servicio no siempre manda otra al recibir la cola, y se esperarían 4 s en balde.
2. **MusicKit pregunta por su cuenta**, en el hilo principal y con cada cambio de estado, el modo de repetir y el aleatorio (medido el primero: hasta 38 ms). Es justo después de un aviso, y Presto no lo puede evitar.
3. **En la primera canción de la sesión, mover la barra mientras carga** da la orden que espera respuesta a los 300 ms, sin saber si el servicio contesta. Hasta entonces nunca se ha visto llegar una posición, y que falte no dice nada: puede que el servicio esté callado o que Apple haya dejado de usar esa propiedad. En las demás canciones se esperan los 4 s y no se da. En pausa mientras carga, tampoco se da: solo se recuerda el sitio. **Ya no pasa:** desde la [fase 10](fase-10-paron.md) no se da ninguna hasta que la cola carga.
4. La primera orden que abre la conexión, al arrancar el motor o tras una caída, también espera (medido: 149–207 ms al poner el volumen). Que ahí no haya rescate está leído en el código de MediaPlayer, no probado.

Ninguno se ha visto pasar. Hacerlo desde otro hilo lo evitaría, y es lo que cerraba la app. La única función pública que mueve la posición sin esperar es `restartCurrentEntry()`, que solo sirve para volver al principio: quitaría los 60 ms y el riesgo de «anterior», pero hay que oírla antes, también en pausa.

### Lo que encontró la última revisión del motor

Rama `trabajo/fase-9-motor-final`, sobre `b9a4a69`. Los encontró un revisor leyendo el código. Los cinco eran ciertos, y cada arreglo tiene una prueba que falla sin él, **con reproductores de mentira: ninguno se ha visto ni comprobado con MusicKit**.

| Qué pasaba | Ahora |
| --- | --- |
| Pulsar una canción, pausar mientras carga y mover la barra o pulsar «siguiente»: arrancaba sola. La orden de sonar no se para al cancelarla, y al acabar no se callaba si detrás esperaba otra orden | Se calla siempre que esté en pausa |
| «Siguiente» justo cuando la canción acaba sola: se saltaba una, y al segundo y medio se corregía | Se mira por dónde va el sistema al ir a mandar. Si ya está en la pedida, se sigue con ella; si está en otra, se nombra la entrada |
| «Anterior» en ese mismo momento retrocedía una de más, porque leía el segundo de la canción nueva | Vuelve al principio de la que se oía |
| En la primera canción de la sesión, mover la barra antes de que cargue: si el sistema no hacía caso, sonaba desde el principio y a los 12 s salía un error; en pausa se perdía el sitio. En las demás no pasa, porque se espera a que el servicio conteste | Sonando, se repite el salto si ha empezado desde cero. En pausa se recuerda el sitio y, al reanudar, va con cola nueva |
| Un aviso de MusicKit que llegara por otro hilo cerraría la app: el cierre que lo recibe era del actor principal, y Swift 6 lo comprueba al entrar | Los dos llevan `@Sendable`. Que se cierra sin él está visto en un programa aparte; que MusicKit avise por otro hilo no se ha visto |
| Pausar mientras se va a la siguiente: se mandaba sonar después igualmente, y luego se callaba | No se manda |

Lo del hilo se ha mirado en el código compilado de los nueve módulos de la app, no solo en el texto. De los cierres que llevan esa comprobación, los demás los llama quien los crea o llegan siempre por el hilo principal.

**Lo que queda:**

- Entre que se mira por dónde va el sistema y que este obedece pasa un momento. Si la canción acaba justo ahí, «siguiente» todavía se salta una, y a los 1,5 s se corrige.
- Pausar mientras carga y mover la barra cuesta una cola nueva al reanudar: algo más de un segundo en vez de unas décimas.
- «Siguiente», pausar y «anterior» en lo que tarda un salto (200 ms en el reproductor de mentira de las pruebas; el real no se ha medido) no vuelve al segundo en que estaba la canción: va a su principio, y si el salto acaba después, queda en pausa al principio de la siguiente.
- Mover la barra casi hasta el final mientras la canción carga: si el sistema lo ignora, no se repite y suena desde el principio.

Una segunda revisión encontró tres casos más, ya arreglados y con su prueba en `AudioServiceTests`: «siguiente», pausar y reanudar muy rápido podía quedarse 12 s cargando y dar error; reproducir con la tecla multimedia o el Centro de Control olvidaba el sitio elegido en la barra mientras cargaba; y una orden vieja, al acabar en pausa, podía tener a la siguiente hasta 4 s esperando.

### La pasada con música que falta

```
Scripts/queue-check.sh --con-mi-cuenta saltos
```

Con el Mac silenciado y Presto cerrado. **Recorre diecisiete casos y dice BIEN o MAL en cada uno**, y acaba con error si hay alguno mal. En cada caso, el motor, la barra y el reproductor del sistema tienen que decir la misma canción, el mismo estado y el mismo segundo:

1. pulsar la primera canción y mover la barra antes de que suene;
2. pausar y mover la barra enseguida (en menos de 1,5 s);
3. pausar, «siguiente», mover y sonar;
4. «anterior» pasados los tres segundos, y 5. en los tres primeros;
6. «siguiente» justo cuando la canción se acaba sola: el sistema no pisa la de después;
7. pulsar una canción sin cargar, pausar a los 0,5 s y mover la barra: no arranca sola, y al reanudar suena desde ahí;
8. «siguiente» dos veces muy rápido y pausar, y luego sonar;
9. «siguiente» y una fila lejana;
10. pausar dos veces, una desde fuera, otra más desde fuera, y mover (en menos de 1,5 s);
11. una flecha pulsada tres segundos: al sistema le llegan dos saltos y la barra no retrocede;
12. una flecha pulsada mientras se acaba la canción, pausar y sonar;
13 a 15. con una sonando, pulsar otra y pausar a los 10, 100 y 300 ms: no arranca sola, y al reanudar suena (de la [fase 10](fase-10-errores.md));
16. «Detener» con la canción cargando y luego sonando: se calla, vuelve al principio y deja la cola;
17. pulsar una canción sin cargar y mover la barra antes de que suene.

Y cuatro de toda la pasada: que se vea cuándo llega la posición (`player.positionBlind`), que nadie se la pregunte al servicio, que nada toque el reproductor en OTRO HILO y que las llamadas se hayan apuntado de verdad.

Con el reproductor de mentira dura 37 s; con el de verdad se calcula alrededor de un minuto, más lo que tarde en compilar. **Pone siete canciones, las últimas del historial**, de la más antigua a la más nueva, todas a volumen cero: cinco, varios segundos, y dos (la cuarta y la sexta), un instante. El orden del historial puede cambiar en una o dos, porque hay casos que vuelven a la anterior. No pone emisoras. Al primer error de reproducción se para y lo que falte sale MAL.

El caso 6 tiene que pulsar en las centésimas que tarda el motor en enterarse. Si no llega a tiempo sale MAL con «no se ha pulsado a tiempo: no se ha podido probar»: no es un fallo del motor, y hay que repetir la pasada.

Está en `JumpCheck.swift`, y `JumpCheckTests` la recorre con un reproductor de mentira: sale bien con el motor como está, y MAL si el sistema no hace caso a los saltos o a las pausas, si suena otra canción o si el servicio se calla.

**Aparte, a mano:** una emisora, y reanudar tras una caída del servicio.

### Archivos de las pruebas en `~/Library/Preferences`

Las pruebas creaban `UserDefaults(suiteName: "presto.tests.<UUID>")` y los vaciaban, pero el archivo quedaba: 42 bytes cada uno, unos cuarenta por pasada. No afectan a la app.

**Arreglado:** `ScratchPreferences`, en `PreferencesTestSupport`, da a cada prueba un almacén en una carpeta temporal y lo borra al acabar. `noTestLeavesPreferencesBehind` falla si una prueba vuelve a usar un nombre suelto. Los que ya hubiera se pueden borrar a mano: `~/Library/Preferences/presto.tests.*.plist`.

### `UIPreview` escribe en la caché de la app de verdad

`UIPreviewApp` llamaba a `ArtworkPipeline.configure()` sin carpeta, y sin ella se usaba `~/Library/Caches/app.presto.Presto/Artwork`, la misma de la app. Lo mismo hacía cualquier prueba de `swift test` que tocara la canalización sin configurarla antes. No se veía en pantalla, pero ocupaba parte de sus 300 MB.

**Arreglado:** sin carpeta no se guarda nada en disco (la app siempre da la suya), y `UIPreview` usa `~/Library/Caches/app.presto.UIPreview`. Lo que ya hubiera en la de la app sigue ahí; se irá solo al llegar al tope.

**Al fusionar con `trabajo/fase-9-reproductor`** choca una línea de `UIPreviewApp.swift`: hay que quedarse con lo que añade esa rama y con el `configure` de esta, el que lleva carpeta. El resto entra solo.

## 7. La compilación de publicación

`Scripts/build.sh Release --publica` compila y pasa su comprobación. Abierta con una copia de los datos en otra carpeta personal (`open --env CFFIXED_USER_HOME=/carpeta`, que es del sistema y no de Presto), migra, sincroniza y enseña Inicio con carátulas en menos de 25 segundos; 74 MB.

**No tiene modo de prueba, así que no se ha pulsado reproducir en ella.** Lo que se ha hecho es firmar la de pruebas igual (`codesign --options runtime`, sin permisos especiales) y pasarle una cola entera: reproduce, pausa, salta, cambia de canción y enseña la letra sin diferencias. Lo único que cambia entre las dos es `PRESTO_PUBLICA`. Falta un clic a mano.

## 8. Lo que sigue sin comprobar

- **Nada se ha oído.** Si el fundido suena bien, con 6, 1 y 12 segundos, y entre canciones de un mismo disco.
- **La reproducción automática**: no se ha puesto ninguna emisora.
- Las soluciones para la ventana parada, con Presto delante; y si el atasco del servidor de ventanas desaparece sin «Ahora suena» en la barra de menús.
- La tecla multimedia con la ventana de vídeo, y VoiceOver.
- Marcar favoritas y añadir canciones sueltas con esta versión: por la huella que dejan.
- El diálogo de permiso en un Mac limpio.
- Pulsar reproducir en la compilación de publicación.

## 9. Lo que queda para las próximas veces

`Scripts/queue-check.sh` recorre una cola entera en la app real con un guion de pasos, y compara el motor, la barra y el reproductor del sistema cada 50 ms. Al acabar dice desde qué hilo se ha tocado el reproductor de MediaPlayer y cuánto ha tardado cada llamada (`PlayerTrace`). Con `PRESTO_QUEUE_STALL=20` apunta los parones desde 20 ms y no desde 100. Con `PRESTO_QUEUE_THREADS=/ruta.txt` apunta qué hacía cada hilo de la app en cada parón de la ventana (`StallWatcher`). `Scripts/edit-check.sh` prueba varias canciones a la vez. Todo dentro de `#if !PRESTO_PUBLICA`.

Para deshacerlo: cada cosa va en su commit. `git revert` de los de `QueueCheck` y `EditCheck` quita las pruebas sin tocar la app.
