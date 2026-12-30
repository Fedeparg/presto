# Fase 8 — La letra: relleno continuo, desplazamiento, brillo y desenfoque

Rama `trabajo/fase-8-letra-relleno`. Vale para el panel lateral y para la pantalla completa: son la misma vista con otros tamaños.

## Resumen

- Lo cantado se enciende **de forma continua por dentro de cada palabra**, con el borde suave, y no palabra a palabra.
- Al cambiar de línea la letra sube con un **muelle**: arranca deprisa y frena despacio. Las líneas de debajo salen una detrás de otra.
- Lo cantado tiene un **brillo** suave, más fuerte en la sílaba que suena.
- Las líneas se **difuminan** según se alejan de la que suena, por arriba y por abajo.
- **Al desplazar a mano se ve todo nítido.** Tras dos segundos quieta, la letra vuelve en el siguiente cambio de línea.
- Cuesta bastante más procesador mientras se canta (ver [Coste](#coste)). En pausa, nada.
- **El movimiento no lo ha juzgado nadie con sus ojos todavía**: hay medidas y capturas fijas.

## Valores para ajustar a ojo

Todos están en `LyricsTuning` (`Packages/PrestoKit/Sources/PrestoUI/Lyrics/LyricsEffects.swift`). Apple no publica los suyos: son elecciones de partida, no una copia medida de Música.

| Valor | Ahora | Qué hace | De dónde sale |
| --- | --- | --- | --- |
| `scrollDuration`, `scrollBounce` | 0,5 s y 0 | Muelle del cambio de línea | Es `.spring(duration:bounce:)` del sistema con sus valores por defecto. Otros reproductores usan muelles parecidos: [ArchoeraMusic](https://github.com/BetaStudio2/ArchoeraMusic/pull/35), rigidez de 170 a 220 y casi sin rebote |
| `cascadeStep`, `cascadeLimit` | 40 ms y 8 líneas | Retraso de cada línea respecto a la de encima | 50 ms en [ECHO](https://github.com/xotwodfr/ECHO/pull/3); algo menos, para que la última no llegue tarde |
| `blurPerLine`, `blurLimit` | 3 % y 13 % del tamaño de la letra | Radio por línea de distancia, y su tope. En el panel (22 pt), 0,7 y 2,9 pt; a pantalla completa (32 pt), 1 y 4,2 | [lyric-player](https://github.com/Ruytha/lyric-player) suma 1 px por línea hasta 5. Aquí es proporcional para que sirva en los dos tamaños |
| `linesAbove`, `linesBelow` | 7 y 16 | Líneas que se difuminan. Las demás no están a la vista | Las que caben, con margen |
| `sharpenDuration` | 0,25 s | Lo que tarda en verse todo nítido al desplazar | A ojo |
| `glowRadius`, `glowAtCut`, `glowBehind`, `glowTrail` | 22 % del tamaño, 0,75, 0,25 y 3 tamaños | Radio del brillo, fuerza en la sílaba que suena, fuerza en lo ya cantado y cuánto tarda en pasar de una a otra | A ojo |
| `quietTime` | 2 s | Lo que hay que estar quieto para que vuelva | Lo pedido: «un par de segundos» |

No se ha copiado código de esos proyectos: solo se han mirado sus números, y tal como los cuentan sus páginas.

## Cómo funciona

### Relleno

Un `TextRenderer` pinta la línea que suena: base atenuada y, encima, lo cantado a través de una máscara con el borde degradado. Lo mueve **una sola animación lineal por línea**, desde el instante actual hasta el final de la línea; qué parte de cada sílaba corresponde a cada instante lo calcula `SungTimeline`. El modelo no repinta nada en cada fotograma.

- **60 pasos por segundo como mucho.** En una pantalla de 120 Hz, los fotogramas intermedios no cambian nada y no se pintan.
- **El texto animado va encima de otro fijo e invisible**, que es el que da el tamaño. Si el tamaño dependiera del animado, SwiftUI recolocaría la lista entera en cada fotograma: costaba un tercio más.
- **Cada pausa, reanudación o salto empieza una animación nueva.** SwiftUI suma las animaciones: cambiar el valor sin animar no detiene la que ya corre.
- **Desfases con el reproductor:** hasta 8 ms se ignoran, hasta 250 ms se corrigen sin salto cambiando el ritmo, y a partir de ahí se recoloca de golpe.

Se probaron también `TimelineView` y `keyframeAnimator` en un programa aparte: gastan lo mismo o más.

### Por qué la letra saltaba

El desplazamiento ya estaba animado, pero fallaba por dos motivos:

1. **La lista era perezosa** (`LazyVStack`). Al crear una fila en plena animación corregía la altura estimada, y la letra saltaba o retrocedía. No pasaba en todos los cambios de línea. Ahora es un `VStack`: se crean todas las filas al abrir, que son unas decenas de textos.
2. **SwiftUI pierde un desplazamiento animado si ya hay otro en marcha.** Con dos saltos seguidos, la letra se quedaba en la línea que no era: 8 de 14 veces. Pasa igual con `ScrollViewReader` y con `ScrollPosition`, y ni siquiera un desplazamiento sin animar lo interrumpe.

Por lo segundo, **la lista ya no se anima**. Va de golpe a su sitio y su contenido se dibuja donde estaba, corrido lo mismo, y recorre esa distancia con el muelle (`LyricsGlide`). Los recorridos encadenados se suman: 14 de 14 acaban bien.

### Cascada

Cada línea lleva dos desplazamientos opuestos hacia el mismo sitio: uno con el muelle de la lista y otro con ese muelle y retraso. Quietos se anulan. En marcha dejan la línea un poco por debajo de donde le tocaría. Los anima el sistema y no hay trabajo propio por fotograma. Solo ocurre al pasar a la línea siguiente: tras un salto o al volver de otro sitio, la letra se mueve entera.

Los desplazamientos son un `GeometryEffect` propio (`Shift`) y no `offset`: dos `offset` seguidos con animaciones distintas no se animan.

### Brillo

Una copia desenfocada de lo cantado, debajo del texto, pintada por el mismo `TextRenderer`. Con texto alineado a la derecha, SwiftUI corre los renglones al reservar sitio para el halo; `SungRenderer.misplacement` lo compensa y hay una prueba que avisará si el sistema deja de hacerlo.

### Desenfoque y desplazamiento a mano

Cada fila mira solo su propio estado (`LyricLineState`), que reparte `LyricsFollower`. Al cambiar de línea se evalúan las filas cercanas (hasta 24) y no la letra entera.

## Qué pasa en cada caso

| Caso | Qué hace |
| --- | --- |
| Pausa | El corte se queda quieto y no se pinta nada. Al reanudar sigue desde ahí |
| Salto en la canción | Se recoloca de golpe, sin barrido |
| Letra solo por líneas | La línea se enciende entera. Es una **suposición**: lo cuentan páginas de terceros; no se ha encontrado en la documentación de Apple |
| Letra sin tiempos | Quieta y nítida |
| Voz de fondo | Se rellena con sus propios tiempos, más pequeña |
| Segundo cantante | Igual, alineado a la derecha |
| Árabe y hebreo | Avanza de derecha a izquierda |
| Japonés y chino | Avanza dentro de cada sílaba: no necesita espacios |
| Varios renglones | Acaba uno antes de empezar el siguiente |
| Pausa instrumental | Nítida la línea que viene |
| Pulsar una línea | Salta a ella y vuelve a seguir en el acto |
| Modo claro | Sin brillo: un halo oscuro alrededor de letra negra ensucia |

## Accesibilidad

| Ajuste | Efecto |
| --- | --- |
| Reducir movimiento | Sin barrido (cada palabra se enciende de golpe), sin muelle ni cascada, y el desenfoque cambia sin animarse |
| Reducir transparencia | Sin desenfoque ni brillo. Las líneas atenuadas se ven más (0,5 en vez de 0,32) |
| Aumentar contraste | Sin desenfoque ni brillo, atenuadas a 0,65 y lo cantado subrayado |
| Diferenciar sin color | Lo cantado se subraya |
| VoiceOver | Lee la línea entera, con la voz de fondo detrás, y no cambia mientras se rellena |
| Tamaño del texto | Del 100 al 200 %: todo es proporcional |

Los ajustes se han probado simulándolos en las pruebas, no cambiándolos en el sistema.

## Coste

Orientativo: el Mac estaba compilando otras cosas a la vez. Milisegundos de procesador por segundo, contando la barra del reproductor.

| | Antes de esta rama | Solo el relleno | Con todo |
| --- | --- | --- | --- |
| Panel, cantando | 17 | 127 | 139 a 162 |
| Pantalla completa, cantando | 21 | 151 | 231 a 249 |
| En pausa o con la ventana tapada | 0,1 a 1,3 | 0,1 a 0,8 | 0,1 a 1,4 |
| Memoria que añade abrir la letra (MB) | no se midió igual | 6 a 7 | 10 a 12 |

- Esas cifras son con la ventana aparcada casi fuera de la pantalla. **Con la ventana delante gasta más del doble: 342 en el panel y 400 a pantalla completa**, es decir, entre un tercio y dos quintos de un núcleo mientras se canta. Delante no hay medida de antes de esta rama.
- Con la ventana aparcada, el desenfoque añade unos 20 en el panel y unos 45 a pantalla completa. El brillo no se distingue del ruido.
- El grueso es el ciclo de animación del sistema a 120 Hz: pintar el texto es una parte pequeña.
- En pausa no se evalúa ninguna vista ni se pinta nada.

## Comprobado

- **Pruebas:** 835 con `swift test`, todas bien. Después solo cambió cómo se mueve la lista, y se repitieron las 194 de la interfaz: falló una ajena a la letra (`HoverPrefetcherTests`, que depende de tiempos y falla a ratos con el Mac cargado).
- **Autotest de la letra, con la ventana delante y la app activa:** todo bien salvo «sin repintar la página» al abrir la pantalla completa, que ya fallaba antes de esta rama.
- **Movimiento, medido en las capas en esa pasada:** la mitad del recorrido en 117 ms, el 90 % en 300 y el 99 % en 533. Ningún salto: 3,7 puntos por paso como mucho en un recorrido de 76. La línea visible de más abajo va unos 250 ms por detrás.
- **Volver tras desplazar a mano:** a los 4,7 s, 24 ms después de empezar una línea, y no a los 2 s justos.
- **Autotest entero, en segundo plano:** siete fallos. Uno es el anterior. Cinco son del tamaño del texto y los causaba el argumento `-textSizePercent 100` con el que se lanzó: sin él pasan todos. El último, «solo cambian los iconos de dos filas», es del reproductor y pasó dos de dos veces al repetirlo.
- **Capturas miradas:** la secuencia de un cambio de línea, el desenfoque, la letra nítida al desplazar, la segunda voz, el hebreo, el japonés y las líneas largas.

Para probarlo delante hay que abrir la herramienta de pruebas como `.app` con `open`. Como ejecutable suelto no llega a estar activa aunque se pida, y el autotest lo dice.

## Sin comprobar

- **Cómo se siente el movimiento.** Las curvas, la cascada, el brillo y el desenfoque hay que mirarlos con la app delante y música sonando, y ajustar los valores de arriba.
- El parecido con Música: no se ha comparado con ella.
- Una canción real de la cuenta: todo se ha hecho con letras inventadas.
- El trackpad: el desplazamiento a mano se ha probado con eventos de rueda fabricados.
- VoiceOver en marcha: se ha leído el árbol de accesibilidad, no se ha escuchado.

## Cómo deshacerlo

- **Quitar un efecto:** en `LyricsTuning`, `blurLimit = 0`, `cascadeStep = 0`, o `glowAtCut` y `glowBehind` a 0.
- **Volver al desplazamiento anterior, sin brillo ni desenfoque:** `git revert ed5bd9f 1d109cd f77503f fc6158a f6b9abc`.
- **Volver a la palabra que se enciende de golpe:** además, `git revert 853aaa5 8382588 16a60da`.
