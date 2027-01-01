# Fase 10: la ventana ya no se queda parada un segundo al cambiar de canción

Rama `trabajo/fase-10-paron`. Con la cola abierta, cuando la música pasaba sola a la siguiente, la ventana se quedaba parada alrededor de un segundo. La fase 9 encontró buena parte de la explicación ([fase-9-prueba-real.md](fase-9-prueba-real.md)), pero lo que lo resolvía cambiaba lo que se ve. Aquí está el resto de la explicación y un arreglo que no cambia nada a la vista.

## La causa

Hacen falta dos cosas a la vez:

1. **Al cambiar de canción, el servidor de ventanas de macOS va lento** uno o dos segundos. Es lo que midió la fase 9 con un programa aparte, y no depende de Presto.
2. **AppKit vuelve a calcular por qué zona se arrastra la ventana, y se la manda.** Lo siguiente que se pinta queda a la espera de que el servidor conteste.

Lo que faltaba era por qué ocurre lo segundo si la lista de la cola empieza muy por debajo de la barra de título. Está visto desensamblando AppKit y SwiftUI (macOS 27.3) y contando las llamadas:

- `RootView` esconde el fondo de la barra de herramientas, y eso hace transparente la barra de título. Entonces AppKit pregunta también a lo que hay debajo.
- SwiftUI contesta por el contenido entero de cada lista y de cada `ScrollView`, no solo por la franja de la barra. Cada fila de la cola queda marcada como que cuenta para mover la ventana.
- Al pasar de canción, la lista quita una fila marcada. AppKit recalcula la zona y manda cinco propiedades al servidor **sin mirar si ha cambiado algo**. No cambia nunca.

## El arreglo

`steadyDragRegion()` (`PrestoUI/Support/SteadyDragRegion.swift`) es un `contentShape(Rectangle())`, que es API pública. Con una forma propia, SwiftUI da ese rectángulo y no pregunta por lo de dentro, así que las filas no se marcan. Está puesto en tres sitios:

- **la lista de la cola**, también la del minirreproductor;
- **la letra**, también la del minirreproductor;
- **la página**: viendo el álbum que suena, pasar de canción hacía lo mismo.

**La letra necesitaba algo más.** Llega hasta debajo de la barra de título, y AppKit recalcula la zona siempre que se *añade* una vista ahí, tenga la forma que tenga. La letra de cada canción era una lista nueva. Ahora `LyricsContent` tiene dos listas que están siempre y se turnan: la canción nueva entra en la que no se ve mientras la otra se funde, y a los 600 ms esa se vacía. Cada canción sigue empezando en su sitio, y el fundido es el mismo: comparado fotograma a fotograma con letras inventadas, en el panel y a pantalla completa. Lo usan el panel, la pantalla completa y el minirreproductor.

**El aviso de la primera lectura de la biblioteca** («Canciones: 1200 de 3050», en la barra de herramientas) cambiaba de ancho con cada página leída, y eso también recalcula la zona. Ahora reserva siempre el sitio del texto más largo. En español, con las canciones, se ve igual que antes; en inglés queda un poco más ancho. Con diez mil canciones o más reserva más sitio, así que puede cambiar una vez.

**Cuál de las dos se ve se lee fuera del bucle.** Dentro, con dos canciones muy seguidas y una tercera sin letra o cargando, SwiftUI no volvía a evaluar las filas: la letra anterior seguía a la vista, y VoiceOver podía leerla, unos 0,6 s. Lo encontró la revisión independiente; la prueba es `lyricsThenNone`.

**La zona por la que se arrastra la ventana es idéntica**, comparada rectángulo a rectángulo con y sin el arreglo en 18 situaciones: Inicio, un álbum y las canciones, quietos y desplazados; la cola y la letra, abiertas y cerradas; y el minirreproductor.

## Medio segundo, una vez por sesión

Era otra causa. La primera vez que MusicKit mira qué canciones hay en la cola del sistema, MediaPlayer carga entera la biblioteca, en el hilo que pregunta. En Presto ese es siempre el principal, porque el reproductor no se puede tocar desde otro: entre 435 y 687 ms parado, casi siempre al mover la posición por primera o segunda vez.

Ahora, al poner la primera cola, `SystemLibrary` (`Engine/SystemLibrary.swift`) hace una petición a la biblioteca que no encuentra nada (`MusicLibraryRequest`, API pública) desde otro hilo. Eso la deja cargada, y cuando MusicKit la necesita ya está. No toca el reproductor. Tardó 451 y 613 ms, y acabó antes de que empezara a sonar.

Lo que no sirvió, medido con música:

- **No pedir el identificador de cada canción, solo el título.** Leer el título hace lo mismo: 511 ms.
- **No preguntar ninguno de los dos.** MusicKit también mira la cola por su cuenta, sin que se le pregunte nada: 435 ms, esta vez en pleno cambio de canción.

Si MusicKit necesitara la biblioteca antes de que acabe de cargarse, el hilo principal esperaría lo que falte.

## Mover la barra antes de que suene la primera canción

Rama `trabajo/fase-10-primer-toque`. Pulsar la primera canción de la sesión y mover la barra a los 0,3 s paraba la ventana entre 0,6 y 1 s, en cinco pasadas de cinco con el reproductor de Apple. **Lo de ahora está probado solo con el servicio de mentira.**

**La causa.** Cambiar la posición espera a que el servicio de audio conteste, y mientras carga una cola no contesta. En las demás canciones Presto esperaba sin parar el hilo a tener noticias suyas. En la primera no sabía aún si llegarían, y a los 300 ms daba la orden igualmente.

**El arreglo.** Mientras carga la cola no se le pide al servicio nada que tenga que contestar:

- **Las colas nuevas van siempre en tres pasos:** preparar, mover si hace falta y sonar. Antes, las que empezaban por el principio iban directas a sonar. Es lo que ya hace MusicKit por dentro: en las pasadas de la fase 10 con una sola cola, pedida con `play()`, queda apuntado un `prepareToPlay`. Y en la fase 6, preparar (1.244 ms) y luego sonar (102) costó lo mismo que sonar sin preparar (1.351).
- **Mover la barra mientras carga cambia el sitio de la orden que está en marcha** (`Order.base`). La barra lo enseña en el acto, y al acabar de cargar va al último que se haya pedido. Como no hay ninguna orden de sonar de camino, no se oye el principio.
- **«Siguiente», otra fila de la cola o pulsar la canción de al lado mientras carga** ponen una cola nueva. Pasados 350 ms nombraban la entrada en la que estaba cargando, que espera igual que mover la posición.
- **Reanudar mientras carga** sigue los mismos tres pasos con la cola que ya está puesta.
- **Pausado mientras carga, el segundo que se enseña es el principio de la nueva**, y no por donde iba la anterior (`PositionReader.willChangeQueue`).

Vale para todas las canciones, no solo para la primera. En las demás la ventana no se paraba, pero el salto esperaba a que la canción ya sonara, y se podía oír un momento el principio.

**Lo que no cambia.** En pausa mientras carga, mover la barra recuerda el sitio y al reanudar va con otra cola. Las emisoras van directas a sonar, como antes.

**Sin comprobar con música:** que la ventana ya no se pare; que no se oiga el principio; que un clic normal tarde lo mismo, y también pulsando varias canciones seguidas.

**El parón de una sola vez, al arrancar, sigue.** Son los 160 ms de `player.engineStart` (crear el reproductor de Apple) y los 145–161 de la primera llamada al volumen. El volumen no espera respuesta: lo que tarda es abrir la conexión con el servicio, y eso le toca a la primera orden que llegue, sea cual sea. Quitar esa llamada solo lo pasaría a la siguiente. Lo que lo escondería es crear el reproductor antes del primer clic, con la app quieta, a cambio de tener el servicio de audio en memoria aunque no se ponga música. Es una decisión aparte y no está en `Engine`.

## El primer clic de la sesión

Tarda entre 1.061 y 1.262 ms antes de pedir permiso a Apple, en cuatro sesiones; los siguientes, unos 100. Según el registro del sistema:

| Parte | ms |
| --- | --- |
| Crear el reproductor y conectar con el servicio, en el hilo principal de Presto | 195–214 |
| El servicio lee por primera vez la cola que le llega | 269–305 |
| El servicio pide los datos de la canción a Apple, con una conexión nueva | 482–739 |

`PlayerWarmUp` quita la primera: conecta con la primera página ya pintada y el usuario quieto. Conectar no activa el audio ni cambia quién está sonando para el sistema: en el registro, las dos cosas pasan al sonar. Las otras dos necesitan una canción; las adelanta pasar el ratón por encima. **Sin comprobar con el servicio de verdad.** `PRESTO_COLD_PLAYER=1` lo apaga, para comparar.

Antes de conectar pregunta si hay permiso para Apple Music, que lo sabe otro proceso (`tccd`). Desde enero de 2027 lo pregunta fuera del hilo principal: si no contesta, no se precalienta, y el primer clic conecta como sin esto. Igual al mirar por qué no suena una canción: si `tccd` no contesta, al segundo y medio se sigue sin saberlo (`AccountInquiry`); antes ese plazo no contaba, porque el hilo que lo lleva era el que esperaba. Lo que tarda conectar se ve en el registro del sistema, categoría «Esperas» (`MainThreadWait`), menos en la compilación de publicación.

## Medidas con música de verdad

El peor parón de cada cambio de canción, en milisegundos. El Mac en silencio, Música cerrada y nadie usándolo. El antes y el después son la misma compilación, con el arreglo encendido o apagado por una variable que no está en el código final.

| Situación | Antes | Después |
| --- | --- | --- |
| Cola abierta, Presto detrás de otras apps | 1144, 1023 · 1300, 1001 | 198, 148 · 163, 163 |
| Cola sin abrir, Presto detrás | 135, 159 | 144, 154 |
| Cola abierta, Presto delante | 326, 326 | 164, 306 |
| Letra abierta, Presto detrás | 997, 881 | 158, 206 · 190, 157 · 163, 155 · 165, 160 · 209, 148 |
| Una vez por sesión, la biblioteca del sistema | entre 499 y 687, en 12 de 18 pasadas | no sale en ninguna de 2 pasadas |

Son dos cambios de canción por pasada; el punto separa pasadas. En la segunda de la cola se midió primero el después, por si el orden influía.

Con el arreglo, la cola y la letra abiertas quedan como si no lo estuvieran. El después de las dos últimas filas es de otras compilaciones, posteriores, medidas la misma noche con el mismo guion y las mismas canciones: el antes no se repitió, para no dejar más pasadas en el historial. Con `steadyDragRegion()` pero sin las dos listas, la letra daba 166 y 1704: la primera vez no se recalculó nada, y la segunda sí.

La letra tiene más pasadas porque con ella se probaron los arreglos de la biblioteca. Falta una sexta, 155 y 435: el segundo cambio coincidió con la carga de la biblioteca, todavía sin arreglar. Con el arreglo definitivo son las dos últimas. Como el parón de la biblioteca no salía siempre, dos pasadas sin él no lo prueban por sí solas; lo que lo respalda es que se ve la carga terminada antes de sonar, en otro hilo, y que no aparece en ninguna pila del principal.

En la primera de esas dos hubo un parón de 1475 ms al empezar a sonar. Coincidió con el arranque de `sample`, que congela la app, y en la siguiente, sin `sample`, fueron 339. Abrir la letra a la vez que empieza a sonar da unos 265–340 ms, y también los daba antes.

**No se llega a los 100 ms que se buscaban.** Durante ese segundo, cada vez que la app pinta tarda unos 100–150 ms, con cola o sin ella. Las pilas dicen que es el envío de lo pintado al servidor, que no lo recoge antes. Lo único que lo bajaría desde Presto es pintar menos veces en ese momento, es decir, quitar las animaciones del cambio de canción.

### Las medidas de antes estaban contaminadas

`Scripts/queue-check.sh` abre la app con una carpeta de datos nueva, así que en cada pasada estaba haciendo la primera lectura de la biblioteca. Su aviso en la barra de herramientas («Canciones: 1200 de 3050») cambia de ancho, y eso también recalcula la zona de arrastre. Así, con el arreglo puesto, todavía salían parones de 418, 533 y hasta 1074 ms, y este último sin abrir la cola. Ese aviso ya no cambia de ancho.

Todo lo de la tabla de arriba está medido con la biblioteca ya leída. Las tablas de la fase 9 salieron del mismo guion, así que es probable que lleven parte de esto. El guion explica ahora cómo evitarlo.

## Contado sin música

En `UIPreview`, por cada cambio de canción: veces que se recalcula la zona y cosas que se mandan al servidor.

| Situación | Antes | Después |
| --- | --- | --- |
| Cola abierta | 1 y 5 | 0 y 0 |
| Letra abierta, por sílabas | 2 y 10 | 0 y 0 |
| Letra abierta, sin tiempos, o de unas canciones sí y otras no | 1 y 5 (*) | 0 y 0 |
| Letra a pantalla completa | 1 y 5 (*) | 0 y 0 |
| Viendo el álbum que suena | entre 0 y 0, y 2 y 10 | 0 y 0 |
| Cola en el minirreproductor | 1 y 5 | 0 y 0 |
| Letra en el minirreproductor | 1 y 5, una de cada cuatro veces | 0 y 0 |
| Primera lectura de la biblioteca, por cada página leída | 1 y 5 (*) | 0 y 0 |
| Sin paneles, o viendo las canciones de la biblioteca | 0 y 0 | 0 y 0 |

(*) Contado ya con `steadyDragRegion()` puesto.

Lo comprueba `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=drag-region swift run -c release UIPreview`, que falla sin el arreglo. Para contar se cuelga de dos métodos privados de AppKit: eso está solo en `UIPreview`, la app no los toca, y si un macOS futuro los quita, la prueba se salta y lo dice.

## Lo que queda

- **Los 100–200 ms de cada cambio**, que están también sin abrir nada: ver arriba.
- **El álbum que suena y el minirreproductor** solo se han contado sin música. Dan 0 y 0, así que no se han medido con ella.
- **La primera lectura de la biblioteca** no se ha medido coincidiendo con un cambio de canción. En la app, sin reproducir nada, ya no pasaba de 60 ms antes de tocar el aviso.
- **Presto delante** solo se ha medido en una pasada de cada. Los 306 ms que quedan son de otra cosa: no hubo ningún recálculo, y a la vez otros hilos estaban con los fotogramas de las carátulas animadas.

## Cómo deshacerlo

Mover la barra mientras carga es `PlayerEngine.load`, `finishLoadingAndPlay` y el principio de `move`, en sus propios commits. Lo demás son cuatro cambios sueltos, cada uno con su commit: `steadyDragRegion()` en tres sitios, las dos listas de la letra, `SystemLibrary.load()` y el ancho del aviso. Ninguno depende de otro.

## Comprobado

- El autotest de `UIPreview`, sin fallos en las partes `drag-region`, `player`, `mini`, `lyrics`, `lyrics-full`, `panel` y `firstrun` con el código definitivo de la interfaz, y en `sidebar` y `queue-drag` antes de tocar la letra.
- `swift test` entero con el código definitivo: sin fallos. En una vuelta anterior falló una vez «Avanza, vuelve a empezar y al soltarlo no queda nada» (`AnimatedArtworkTests`), de las carátulas animadas, que depende del reloj y no toca nada de esto.
- La prueba de `SystemLibrary` solo mira en el código que se siga pidiendo y que no toque el reproductor: que de verdad evite el parón está medido, no probado.
