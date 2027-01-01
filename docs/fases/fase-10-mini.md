# Fase 10 — El minirreproductor, como el de Música

Rama `trabajo/fase-10-mini`, sobre `9213a05`. Equipo: macOS 27.3; la app pide macOS 26. Todo con `UIPreview` (datos inventados), en segundo plano y sin música. **No se ha abierto la app real.**

El nuestro funcionaba como el de Música, pero no se parecía. Las medidas de aquí salen de una captura de Música a 320 × 320 puntos; lo que hace, de la guía de Apple [Usar el minirreproductor](https://support.apple.com/guide/music/use-music-miniplayer-mus71d7dcfce/mac).

## Qué cambia

| Qué | Antes | Ahora |
| --- | --- | --- |
| Tamaño | 300 | 320, como Música |
| Fondo de los controles | La carátula con un velo | La carátula desenfocada y oscurecida, que entra poco a poco hacia el 40 % de la altura |
| Título y artista | Centrados | A la izquierda, y el álbum detrás del artista |
| Lo que no cabe | Puntos suspensivos | Se desplaza dos veces, con los bordes fundidos, y se para |
| Junto al título | Nada | Estrella y «…», en círculos |
| Línea de tiempo | 2 puntos | 5 puntos, redondeada; los tiempos, en gris |
| Aleatorio y repetir | Como los demás | Más pequeños y apagados; los tres centrales, más grandes |
| Arriba a la derecha | Una cápsula oscura: volumen, letra, cola y «…» | Una de cristal del sistema: letra, cola y volumen |
| Botones de la ventana | En la esquina | Más adentro, a la altura de la cápsula |
| Botón verde | Apagado; con un panel abierto, ampliaba la ventana | Abre el reproductor a pantalla completa |

Los controles salen al pasar el ratón y se van al apartarlo, como dice la guía («When you move the pointer over the artwork, controls appear»). Eso ya era así.

## Por qué así

- **El desenfoque es una imagen y no un filtro.** `ArtworkVeil` la hace una vez por canción, fuera del hilo principal y a 160 píxeles. Un material o un `blur` se rehacen cada vez que se pinta algo encima, y el progreso se pinta cada segundo.
- **El texto se lee sobre cualquier carátula.** Cada píxel del fondo tiene un tope de luminancia, así que el blanco de encima tiene un contraste mínimo conocido: 4,5:1 en los textos y 3:1 en los símbolos. Lo comprueba una prueba con carátulas blancas, negras, de colores puros y a rayas.
- **La cápsula va en la barra de herramientas del sistema.** Es lo que mete los botones de la ventana hacia dentro, y el cristal es el suyo. Ese cristal toma el color de lo que tiene debajo: sobre una carátula blanca, los símbolos se quedaban en 2:1. Por eso la carátula se oscurece un poco por arriba mientras se ven los controles. Es la única sombra propia que hay detrás de un cristal: la regla de `Glass.swift` es no poner ninguna, y aquí manda que se lea.
- **Con la ilustración grande la ventana es siempre oscura**, también los menús. El tamaño pequeño sigue la apariencia del sistema.
- **El botón verde** lleva a la ventana principal con la letra a pantalla completa (o la cola, si la canción no tiene letra) y cierra el minirreproductor. Si la principal estaba cerrada, la abre. Ocupa la ventana, no el monitor: la pantalla completa de Presto es así.
- **AirPlay tiene su sitio entre la cola y el volumen**, pero no sale hasta que `PlayerBarActions.showOutput` haga algo. En el tamaño pequeño iría en el «…».
- **El texto da dos vueltas y se para**, y vuelve a empezar al sacar los controles o cambiar de canción: así, en reposo, no gasta.

## Excepciones de AppKit

- **`MiniPlayer/FullScreenButton.swift`** cambia lo que hace el botón verde. SwiftUI no tiene con qué. En una ventana de tamaño fijo el sistema no deja encenderlo, así que le añade el estilo `resizable`; el tamaño sigue fijo porque el mínimo y el máximo son iguales.
- **`MiniPlayer/TitleBarReader.swift`** lee de la ventana lo que mide la barra de título, que hay que descontar para que el contenido llegue arriba. Antes se leía de `safeAreaInsets`. Esa lectura depende de dónde esté la vista, y SwiftUI la centra mientras ajusta la ventana: cada medida daba otra. Con la barra de 52 puntos, al volver del 110 al 100 % de texto, la app se quedó colgada en la autoprueba.

## Accesibilidad

- **Reducir movimiento:** el texto no se desplaza; se corta con puntos suspensivos.
- **Reducir transparencia:** detrás de los controles, un color liso y opaco.
- **Aumentar contraste:** textos en blanco puro y fondos más oscuros.
- **Texto ampliado:** por encima del 100 %, el título va en dos líneas y no se desplaza. Mirado al 150 y al 200 %.
- **VoiceOver:** la estrella es una casilla con su estado; lo demás, igual que antes. El texto que se desplaza se lee entero, una vez.

## Archivos compartidos

| Archivo | Cambio |
| --- | --- |
| `Player/PlayerBarView.swift` | `ThinProgressLine` admite otro grosor y otra opacidad; la cápsula se queda con los suyos |
| `Navigation/RootModel.swift` | `showFullScreenPlayer()`, y atenderlo al abrirse la ventana |
| `Lyrics/ArtworkBackdrop.swift` | `BackdropColor.softened(to:)` |

## Medidas

Posiciones en puntos, sobre capturas de 320 × 320:

| Qué | Música | Presto |
| --- | --- | --- |
| Título (izquierda, arriba) | 17, 164 | 17, 164,5 |
| Estrella y «…» (centro) | 257 y 291, 181 | 257 y 291, 182 |
| Línea de tiempo | 226 a 231 | 225,5 a 230,5 |
| Tiempos | 243,5 | 243 |
| Anterior, reproducir, siguiente (centro, altura) | 102, 161 y 218; 286 | 101, 160 y 219; 286 |
| Aleatorio y repetir (centro) | 34 y 286 | 34 y 286 |
| Primer botón de la ventana (centro) | 26, 26 | 26, 26 |
| Cápsula | 36 de alto, a 8 del borde | Igual |

Contraste medido con una carátula blanca, que es el peor caso: título 10:1, artista 6,8:1, tiempos 6,8:1, aleatorio y repetir 5,2:1, símbolos de la cápsula 3,2:1.

Procesador, con la autoprueba en Debug y el Mac ocupado, así que solo sirve la comparación:

| Milisegundos por segundo | Antes, una pasada | Ahora, seis pasadas |
| --- | --- | --- |
| Sonando | 11,4 | De 3,0 a 8,8 |
| Sonando y tapado | 1,0 | De 0,1 a 0,4 |
| En pausa | 1,5 | De 0,2 a 2,6 |

Sonando solo se repinta el progreso, una vez por segundo; tapado o en pausa, nada.

## En qué se diferencia todavía de Música

- No hay botón de AirPlay.
- El botón verde no llena el monitor.
- La carátula se oscurece un poco por arriba. No se sabe si Música lo hace: su captura es de una carátula negra.
- El menú «…» es el que había; lo ordena otra rama.
- No se sabe cuántas vueltas da el texto en Música, ni a qué velocidad.

## Sin comprobar

- **Pulsar la cápsula con Presto en segundo plano.** Está en la barra de título, y en la autoprueba, que corre con la ventana inactiva, los clics simulados no le llegaban. En una ventana inactiva, lo normal en la app es que el primer clic solo la active. La autoprueba la pulsa por accesibilidad y mira que nada la tape.
- **Con un ratón de verdad:** que los controles sigan a la vista al pasar por la cápsula y por los botones de la ventana, y el menú de mosaico que el sistema saca al parar sobre el verde.
- **Arrastrar la ventana** desde la franja de arriba, que ahora es la barra de herramientas, y desde la carátula.
- **Los ajustes del sistema puestos de verdad:** Reducir movimiento, Reducir transparencia y Aumentar contraste. De ellos solo se ha probado la lógica o leído el código.
- **VoiceOver hablando.** Se ha mirado el árbol de accesibilidad: cada botón tiene su nombre.
- **El tabulador dentro de la cápsula.** Saca los controles y siguen ahí al recorrerlos; no se ha seguido el foco botón a botón.
- **La app real**, con carátulas y vídeos de verdad, y macOS 26.

## Pruebas

- `swift test` entero: fallan dos pruebas que esta rama no toca, la del informe de la cola (`JumpCheckTests`) y la de la línea de tiempo del vídeo (`VideoTests`). Las arregla `c8e303e`, posterior a la base de esta rama; con esos dos archivos puestos, pasan.
- Autoprueba: la parte `mini`, sin fallos, con pasos nuevos para la estrella, la cápsula y el botón verde; y la parte `player`, por el cambio en la línea de progreso, también.
