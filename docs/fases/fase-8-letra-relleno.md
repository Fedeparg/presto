# Fase 8 — La letra: relleno continuo, desplazamiento, brillo y desenfoque

Rama `trabajo/fase-8-letra-relleno`. Vale para el panel lateral y para la pantalla completa: son la misma vista con otros tamaños.

## Resumen

- Lo cantado se enciende **de forma continua por dentro de cada palabra**, con el borde suave, y no palabra a palabra.
- Al cambiar de línea la letra sube con un **muelle**: arranca deprisa y frena despacio. Las líneas de debajo salen una detrás de otra.
- Lo cantado tiene un **brillo** suave, más fuerte en la sílaba que suena.
- Las líneas se **difuminan** según se alejan de la que suena, por arriba y por abajo.
- **Al desplazar a mano se ve todo nítido.** Tras dos segundos quieta, la letra vuelve en el siguiente cambio de línea.
- Mientras se canta cuesta la mitad que en la primera versión en el panel y un tercio a pantalla completa, pero **sigue siendo bastante**: unos 160 ms de procesador por segundo (ver [Coste](#coste)). En pausa, nada.
- **El movimiento no lo ha juzgado nadie con sus ojos todavía**: hay medidas y capturas fijas.

## Valores para ajustar a ojo

Todos están en `LyricsTuning` (`Packages/PrestoKit/Sources/PrestoUI/Lyrics/LyricsEffects.swift`). Apple no publica los suyos: son elecciones de partida, no una copia medida de Música.

| Valor | Ahora | Qué hace | De dónde sale |
| --- | --- | --- | --- |
| `scrollDuration`, `scrollBounce` | 0,5 s y 0 | Muelle del cambio de línea | Es `.spring(duration:bounce:)` del sistema con sus valores por defecto. Otros reproductores usan muelles parecidos: [ArchoeraMusic](https://github.com/BetaStudio2/ArchoeraMusic/pull/35), rigidez de 170 a 220 y casi sin rebote |
| `cascadeStep`, `cascadeLimit` | 40 ms y 8 líneas | Retraso de cada línea respecto a la de encima | 50 ms en [ECHO](https://github.com/xotwodfr/ECHO/pull/3); algo menos, para que la última no llegue tarde |
| `blurPerLine`, `blurLimit` | 3 % y 13 % del tamaño de la letra | Radio por línea de distancia, y su tope. En el panel (22 pt), 0,7 y 2,9 pt; a pantalla completa (32 pt), 1 y 4,2 | [lyric-player](https://github.com/Ruytha/lyric-player) suma 1 px por línea hasta 5. Aquí es proporcional para que sirva en los dos tamaños |
| `panelBlur` | 40 % | Parte de ese desenfoque que se queda en el panel y en el minirreproductor (fase 9) | A ojo: entero no dejaba leer lo que viene |
| `farthest` | 5 | Líneas de distancia a partir de las cuales ya no crece (fase 9: antes, las muy lejanas salían nítidas) | De los dos valores de arriba |
| `sharpenDuration` | 0,25 s | Lo que tarda en verse todo nítido al desplazar | A ojo |
| `glowRadius`, `glowAtCut`, `glowBehind`, `glowTrail` | 22 % del tamaño, 0,75, 0,25 y 3 tamaños | Radio del brillo, fuerza en la sílaba que suena, fuerza en lo ya cantado y cuánto tarda en pasar de una a otra | A ojo |
| `quietTime` | 2 s | Lo que hay que estar quieto para que vuelva | Lo pedido: «un par de segundos» |

No se ha copiado código de esos proyectos: solo se han mirado sus números, y tal como los cuentan sus páginas.

## Cómo funciona

### Relleno

El texto de la línea que suena se pinta **una sola vez**. Encima lleva una máscara: atenuada en lo que falta y opaca en lo cantado. Cada palabra tiene su cortina, un rectángulo con la punta degradada que se desliza por dentro de su hueco. Las mueve **una sola animación lineal por línea**, desde el instante actual hasta el final de la línea.

`Text.LayoutKey` dice dónde ha quedado cada letra; con eso y los tiempos, `SungLayout` calcula el recorrido de cada cortina una vez (`SungPath`), y no en cada fotograma. El modelo no repinta nada.

- **60 pasos por segundo como mucho**, y solo en la palabra que suena. Entre dos sílabas no se mueve nada.
- **El texto animado va encima de otro fijo e invisible**, que es el que da el tamaño. Si el tamaño dependiera del animado, SwiftUI recolocaría la lista entera en cada fotograma: costaba un tercio más.
- **Cada pausa, reanudación o salto empieza una animación nueva.** SwiftUI suma las animaciones: cambiar el valor sin animar no detiene la que ya corre.
- **Desfases con el reproductor:** hasta 8 ms se ignoran, hasta 250 ms se corrigen sin salto cambiando el ritmo, y a partir de ahí se recoloca de golpe.

La primera versión repintaba el texto en cada paso con un `TextRenderer`. Además de costar más, al encenderse una línea larga partía los renglones por otro sitio y llegaba al borde del panel; ahora parte igual encendida que apagada.

### Por qué la letra saltaba

El desplazamiento ya estaba animado, pero fallaba por dos motivos:

1. **La lista era perezosa** (`LazyVStack`). Al crear una fila en plena animación corregía la altura estimada, y la letra saltaba o retrocedía. No pasaba en todos los cambios de línea. Ahora es un `VStack`: se crean todas las filas al abrir, que son unas decenas de textos.
2. **SwiftUI pierde un desplazamiento animado si ya hay otro en marcha.** Con dos saltos seguidos, la letra se quedaba en la línea que no era: 8 de 14 veces. Pasa igual con `ScrollViewReader` y con `ScrollPosition`, y ni siquiera un desplazamiento sin animar lo interrumpe.

Por lo segundo, **la lista ya no se anima**. Va de golpe a su sitio, y cada fila se dibuja donde estaba, corrida lo mismo, y recorre esa distancia con el muelle (`LyricsGlide`). Los recorridos encadenados se suman: 14 de 14 acaban bien.

### Cascada

Cada fila hace su propio recorrido, con el mismo muelle y un poco más de retraso cuanto más abajo está. **Solo se mueven las que se ven en el camino**; el resto no se toca. Los anima el sistema y no hay trabajo propio por fotograma. La cascada solo ocurre al pasar a la línea siguiente: tras un salto o al volver de otro sitio, la letra se mueve entera.

En marcha van de medio en medio píxel, así que la cola del muelle, que dura más de dos segundos, no mueve nada.

Los desplazamientos son un `GeometryEffect` propio (`Shift`) y no `offset`: dos `offset` seguidos con animaciones distintas no se animan.

### Brillo

Una copia desenfocada de cada renglón, debajo del texto, con otra máscara que va pegada al corte. También se pinta una sola vez.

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
| Japonés y chino | Avanza dentro de cada sílaba: no necesita espacios. Con «Reducir movimiento», sílaba a sílaba |
| Varios renglones | Acaba uno antes de empezar el siguiente |
| Pausa instrumental | Nítida la línea que viene |
| Pulsar una línea | Salta a ella y vuelve a seguir en el acto |
| Modo claro | Sin brillo: un halo oscuro alrededor de letra negra ensucia |

## Accesibilidad

| Ajuste | Efecto |
| --- | --- |
| Reducir movimiento | Sin barrido (cada palabra se enciende de golpe), sin muelle ni cascada, y el desenfoque cambia sin animarse |
| Reducir transparencia | Sin desenfoque ni brillo. Las líneas atenuadas se ven más (0,5 en vez de 0,32, o de 0,45 en claro) |
| Aumentar contraste | Sin desenfoque ni brillo, atenuadas a 0,65 y lo cantado subrayado |
| Diferenciar sin color | Lo cantado se subraya |
| VoiceOver | Lee la línea entera, con la voz de fondo detrás, y no cambia mientras se rellena |
| Tamaño del texto | Del 100 al 200 %: todo es proporcional |

Los ajustes se han probado simulándolos en las pruebas, no cambiándolos en el sistema.

## Coste

Las dos versiones, seguidas y en las mismas condiciones: autotest de la letra en Release, en segundo plano, con la ventana aparcada en la esquina y visible para el sistema. Cuenta toda la app, barra del reproductor incluida.

**Lo que vale para comparar son las instrucciones.** Los milisegundos cambian al doble según lo ocupado que esté el Mac y en qué núcleos caiga: el mismo programa ha dado 139 y 260.

| | Instrucciones por segundo (millones), primera versión | Ahora | Milisegundos por segundo, primera versión | Ahora |
| --- | --- | --- | --- | --- |
| Panel, cantando | 1.325 | **690** | 271 | **158** |
| Pantalla completa, cantando | 1.883 | **625** | 352 | **173** |
| En pausa o con la ventana tapada | 0 | 0 | 0,1 | 0,1 |

Abrir la letra añade 7 MB en el panel y 12 a pantalla completa, como antes. No hay medida nueva con la ventana delante: las cifras antiguas de ese caso (342 y 400 ms) eran en parte carga del Mac y no se pueden comparar con estas.

### De dónde venía

Medido apagando una cosa cada vez, en tandas de 5 segundos con la ventana detrás de las demás. En millones de instrucciones por segundo, en la primera versión:

| Pieza | Panel | Pantalla completa |
| --- | --- | --- |
| Todo apagado | 20 | 19 |
| Relleno | + 364 | + 1.025 |
| Brillo | + 35 | + 41 |
| Desenfoque de las líneas quietas | + 8 | + 7 |
| Muelle y cascada | + 536 | + 572 |

- **La pantalla completa gastaba el triple en el relleno por la línea de progreso.** Sus `TimelineView` hacían que SwiftUI volviera a medir la columna entera en cada fotograma mientras se animara cualquier cosa. Ahora el tamaño lo pone una copia quieta: de 1.044 a 407.
- **El muelle y la cascada movían 24 filas**, con dos animaciones cada una y la lista entera por debajo. Ahora, una animación por fila y solo en las que se ven.
- **El relleno** ya no repinta el texto.
- **Lo que no era:** solo la línea que suena se rellenaba, y las difuminadas y quietas no costaban casi nada.

### El suelo

> Medido otra vez después: la barra lateral no cuesta nada por fotograma, y no se sabe por qué antes salían 60. La cápsula, entre 3 y 11 M con otra cosa animándose en el panel, y unos 80 con la letra cantando. Ver [lo que gasta en reposo](fase-8-dieta-reposo.md#una-animación-de-swiftui-en-la-ventana).

Mientras haya **una sola animación viva en la ventana**, la que sea, SwiftUI trabaja 120 veces por segundo:

| Ventana | Millones de instrucciones por segundo |
| --- | --- |
| Una vista suelta con una animación, en un programa aparte | 45 a 56 |
| La ventana de Presto vacía | 71 a 98 |
| Con la barra lateral | 114 a 175 |
| Entera, sin la letra | 164 a 170 |

- **La mayor parte de la diferencia es el `List` de la barra lateral**, unos 60. No es cosa de sus filas: una lista cualquiera de 14 textos cuesta lo mismo, y ninguna vista suya se evalúa.
- La cápsula del reproductor son unos 18, y la página, entre 15 y 50. El material del panel no cuesta nada: lo pone el sistema.
- **No se ha encontrado cómo evitarlo sin dejar los componentes del sistema.** Aislar la letra con `compositingGroup` no cambia nada (359 frente a 374), y con `drawingGroup` baja a 319, pero gasta el doble de milisegundos.

Con la letra abierta y sin cambiar de línea son unos 340 a 375. El resto, hasta 690, es el paso de una línea a otra. Para acercarse a unas decenas de milisegundos habría que recortar efectos.

### Descartado

| Idea | Por qué no |
| --- | --- |
| `TimelineView` a 60 o 30 pasos | Gasta más: 546 y 472 frente a 343 |
| `Canvas`, `keyframeAnimator` | Lo mismo o más, en un programa aparte |
| `drawingGroup` en la línea que suena | Igual que sin él |
| Desenfoque a escalones | No baja |
| Desenfoque que cambia en 0,25 s en vez de con el muelle | Ahorra algo, pero cambia el aspecto |

## Comprobado

- **Pruebas:** 841 con `swift test`, todas bien.
- **Autotest de la letra, en segundo plano:** todo bien en la pasada con la que se midió el coste.
- **El aspecto no ha cambiado con la rebaja.** Sin brillo, las imágenes de prueba son iguales punto por punto, salvo el redondeo del subrayado. Con brillo, el halo es un poco más vivo en la punta del corte.
- **El movimiento tampoco:** la mitad del recorrido en 117 ms, el 90 % en 302 y el 99 % en 509. Ningún salto, ni con dos cambios de línea seguidos.
- **Volver tras desplazar a mano:** en el siguiente cambio de línea, y no a los 2 s justos.
- **Abrir la pantalla completa ya no evalúa la página.** Cerraba la columna lateral por debajo, y la página cambiaba de ancho en cada paso. Ahora la columna sigue abierta y vacía.
- **Autotest entero, en segundo plano:** dos fallos, «en pausa no se repinta nada» y «a pantalla completa también avanza». En el segundo, el sistema empezó a mitad a dar las capturas a menos de la mitad de resolución. El primero se achaca a lo mismo, sin comprobarlo. Los dos pasan en las dos pasadas del autotest de la letra solo.
- **Una pasada más del autotest de la letra dio otro fallo**, «al reanudar sigue desde ahí». Repetido 25 veces, reanudó bien en las 24 en que la ventana estaba visible. En la otra, el sistema la dio por tapada, y entonces la letra se para a propósito.
- **Capturas miradas:** las dos versiones lado a lado, con líneas largas, hebreo, voz de fondo, pausa y pantalla completa.

El autotest de la letra pone él mismo el texto al 100 %. **No hay que lanzarlo con `-textSizePercent 100`**: ese argumento manda sobre los cambios y hace fallar las pruebas del tamaño del texto. Si al empezar dice «visible para el sistema: false» (por ejemplo, con otra app a pantalla completa), las comprobaciones de VoiceOver fallan sin motivo. Lo mismo puede pasar con las del relleno si la ventana se tapa a mitad.

Para probarlo delante hay que abrir la herramienta de pruebas como `.app` con `open`. Como ejecutable suelto no llega a estar activa aunque se pida, y el autotest lo dice.

## Sin comprobar

- **Cómo se siente el movimiento.** Las curvas, la cascada, el brillo y el desenfoque hay que mirarlos con la app delante y música sonando, y ajustar los valores de arriba.
- El parecido con Música: no se ha comparado con ella.
- Una canción real de la cuenta: todo se ha hecho con letras inventadas.
- El trackpad: el desplazamiento a mano se ha probado con eventos de rueda fabricados.
- VoiceOver en marcha: se ha leído el árbol de accesibilidad, no se ha escuchado.

## Cómo deshacerlo

- **Quitar un efecto:** en `LyricsTuning`, `blurLimit = 0`, `cascadeStep = 0`, o `glowAtCut` y `glowBehind` a 0.
- **Volver a la versión que gastaba más:** `git revert 57f8222 d585ad0 da91ec9 883dccf`.
- **Volver al desplazamiento anterior, sin brillo ni desenfoque:** además, `git revert ed5bd9f 1d109cd f77503f fc6158a f6b9abc`.
- **Volver a la palabra que se enciende de golpe:** además, `git revert 853aaa5 8382588 16a60da`.
