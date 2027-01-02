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
- **El texto se lee sobre cualquier carátula.** Cada píxel del fondo tiene un tope de luminancia, así que el blanco de encima tiene un contraste mínimo conocido. El título y el artista pasan de 4,5:1. Los tiempos, la línea, aleatorio y repetir son del gris de Música: 5:1 sobre negro y nunca menos de 3:1. Con «Aumentar contraste» el tope es mucho más bajo y todo el texto pasa de 4,5:1. Lo comprueba una prueba con carátulas blancas, negras, de colores puros y a rayas.
- **La carátula y el fondo de los controles cambian a la vez.** `MiniPlayerCover` espera a tener las dos cosas. Si la imagen no llega, no se queda la de la canción anterior: se ve el color que manda Apple para la nueva.
- **La cápsula va en la barra de herramientas del sistema.** Es lo que mete los botones de la ventana hacia dentro, y el cristal es el suyo. Ese cristal toma el color de lo que tiene debajo: sobre una carátula blanca, los símbolos se quedaban en 2:1. Por eso la carátula se oscurece detrás de la cápsula, y solo ahí, mientras se ven los controles; con «Aumentar contraste», por todo lo ancho. Es la única sombra propia que hay detrás de un cristal: la regla de `Glass.swift` es no poner ninguna, y aquí manda que se lea.
- **Con la ilustración grande la ventana es siempre oscura**, también los menús. El tamaño pequeño sigue la apariencia del sistema, y la dice con su nombre: con `preferredColorScheme(nil)`, al venir de la grande el fondo se aclaraba y el texto se quedaba en blanco. Poner la apariencia de la ventana a mano arreglaba la fila pequeña, pero el cristal de la cápsula de la grande se quedaba en claro.
- **El botón verde** lleva a la ventana principal con la letra a pantalla completa (o la cola, si la canción no tiene letra) y cierra el minirreproductor. Si la principal estaba cerrada, la abre. Ocupa la ventana, no el monitor: la pantalla completa de Presto es así.
- **AirPlay tiene su sitio entre la cola y el volumen**, pero no sale hasta que `PlayerBarActions.showOutput` haga algo. En el tamaño pequeño iría en el «…».
- **El texto da dos vueltas y se para**, y vuelve a empezar al sacar los controles o cambiar de canción: así, en reposo, no gasta. Con la ventana tapada o minimizada no se mueve. La rueda de carga sale encima del final de la línea, sin quitarle ancho: si se lo quitara, el texto volvería a empezar al salir y al irse.
- **El tabulador saca los controles y va al primero.** Mirar solo si el foco está en un control no basta: entre la ilustración y la cápsula hay paradas que no son de ninguno, y ahí se escondían. Por eso se recuerda que se está usando el tabulador, hasta que el ratón pasa por la ventana y se va. Entonces los controles se esconden, salvo que el foco siga en uno de ellos.
- **Un título en árabe o en hebreo que no cabe** empieza por la derecha y se mueve hacia allí. Manda la primera letra del texto.
- **Si la canción cambia con la fila pequeña**, la carátula preparada para la grande se olvida: al volver se ve el color de la nueva hasta que llega, y nunca la de antes.

## Excepciones de AppKit

- **`MiniPlayer/FullScreenButton.swift`** cambia lo que hace el botón verde. SwiftUI no tiene con qué. En una ventana de tamaño fijo el sistema no deja encenderlo, así que le añade el estilo `resizable`; el tamaño sigue fijo porque el mínimo y el máximo son iguales.
- **`MiniPlayer/TitleBarReader.swift`** lee de la ventana lo que mide la barra de título, que hay que descontar para que el contenido llegue arriba. Antes se leía de `safeAreaInsets`. Esa lectura depende de dónde esté la vista, y SwiftUI la centra mientras ajusta la ventana: cada medida daba otra. Con la barra de 52 puntos, al volver del 110 al 100 % de texto, la app se quedó colgada en la autoprueba. A new height is told in the same turn in which the toolbar comes or goes: told later, the window jumped 20 points and came back, and with a panel open it kept them every time.
- **`Support/SystemAppearance.swift`** dice si el sistema está en claro o en oscuro. Dentro de una ventana, `colorScheme` es el de la ventana, y el minirreproductor necesita el otro.
- **`Components/MarqueeText.swift`** (`MarqueeGlide`) mueve el texto con Core Animation. Con una animación de SwiftUI, la app calcula cada fotograma; así lo hace el sistema y la app no trabaja. Es lo mismo que ya hace `EqualizerIcon`. Las cifras están en «Medidas».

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

Los tiempos, aleatorio y repetir son del mismo gris que en Música (125 de 255 sobre negro), y estos dos miden lo mismo: 19,5 × 15,5 y 18 × 15,5.

Contraste medido con una carátula blanca, que es el peor caso: título 5,3:1, artista 4,7:1, tiempos 3,9:1, línea 3,6:1, aleatorio y repetir 4,8:1, símbolos de la cápsula 3,2:1. Sobre una carátula negra, los tiempos dan 5:1.

Lo que gasta un título que no cabe mientras se mueve, en Release, con la app delante y el Mac sin nada más compilando. Milisegundos de procesador por segundo, línea de tiempo incluida:

| | Movido por SwiftUI | Movido por Core Animation |
| --- | --- | --- |
| A la vista | 289,3 | 11,6 |
| Con la ventana tapada | 0,2 | 0,1 |

Con la canción sonando y el texto parado se repinta solo el progreso, una vez por segundo; tapado o en pausa, nada.

## En qué se diferencia todavía de Música

- No hay botón de AirPlay.
- El botón verde no llena el monitor.
- La carátula se oscurece detrás de la cápsula. No se sabe si Música lo hace: su captura es de una carátula negra.
- Las manchas claras se ven algo más apagadas que en Música, donde detrás del título llegan a 2:1 con el blanco. Aquí no bajan de 4,5:1.
- **Ventana › Zoom abre también la pantalla completa**, igual que el botón verde. El sistema ejecuta esa orden pulsando el botón, y a quien lo atiende le llega lo mismo en los dos casos. Distinguirlos pediría adivinar por el último evento de la app, y entonces dejaría de funcionar pulsarlo con VoiceOver.
- El menú «…» es el que había; lo ordena otra rama.
- Un título en árabe o en hebreo que sí cabe, o en dos líneas con la letra ampliada, se queda a la izquierda. Y la señal de carga, que sale a la derecha, tapa un momento el principio del que no cabe.
- No se sabe cuántas vueltas da el texto en Música, ni a qué velocidad.

## Sin comprobar

- **Pulsar la cápsula con Presto en segundo plano.** Está en la barra de título, y en la autoprueba, que corre con la ventana inactiva, los clics simulados no le llegaban. En una ventana inactiva, lo normal en la app es que el primer clic solo la active. La autoprueba la pulsa por accesibilidad y mira que nada la tape.
- **El menú de mosaico** que el sistema saca al parar el ratón sobre el botón verde. Que los controles sigan a la vista al pasar por la cápsula y por los botones de la ventana lo vio la revisión independiente, moviendo el puntero sobre `UIPreview`.
- **Arrastrar la ventana** desde la franja de arriba, que ahora es la barra de herramientas, y desde la carátula.
- **Los ajustes del sistema puestos de verdad:** Reducir movimiento, Reducir transparencia y Aumentar contraste. De ellos solo se ha probado la lógica o leído el código.
- **VoiceOver hablando.** Se ha mirado el árbol de accesibilidad: cada botón tiene su nombre.
- **La app real**, con carátulas y vídeos de verdad, y macOS 26.

## Pruebas

- `swift test` entero: 2317 pruebas, todas pasan.
- Autoprueba `mini`, con la app delante: sin fallos. Sigue el foco del tabulador control a control, por la API de accesibilidad: pasa por los once. También mira que el título lo mueva el sistema, que no se mueva tapado y que el siguiente salga parado.
- **Los colores se miran en la imagen de la ventana**, no en su apariencia, que era la buena con el texto en blanco sobre blanco. Pasa de un tamaño a otro en los dos sentidos, con el sistema en claro y en oscuro, y cambiándolo con cada tamaño puesto. La prueba de `swift test` también mira lo pintado, con una apariencia del sistema fingida; el fallo tal como se veía solo se ha reproducido en la autoprueba.
- Autoprueba `player`, en segundo plano: sin fallos. Con las carátulas dibujadas (`PRESTO_PREVIEW_ARTWORK=generated`) fallan diez pasos; no se ha investigado, pero sin esa opción no falla ninguno.
- Diez cambios de esta rama quitados a la vez: falla la prueba de cada uno. Lo mismo con los cinco arreglos de la segunda revisión.
- **En la ventana de una prueba, que no se enseña,** el tabulador no pasa de un control a otro y Core Animation no guarda las animaciones. Por eso esas dos cosas solo las cubre la autoprueba, y la primera, solo con la app delante.
