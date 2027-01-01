# Fase 9: álbum, playlist y Canciones, y la barra de herramientas

Arreglos de la revisión del 30 de diciembre de 2026 antes de la 0.1. Rama `trabajo/fase-9-paginas`, desde `556b929`. Sigue a
[fase-8-paginas.md](fase-8-paginas.md).

**Estado:** hecho y probado con datos inventados. No se ha abierto la app real ni se ha tocado ninguna cuenta.

## Qué cambia para quien usa Presto

| Antes | Ahora |
| --- | --- |
| La barra de herramientas estaba vacía | Compartir y «…» en álbumes, playlists y artistas; ordenar en Canciones, Álbumes y Artistas; y un campo para buscar en la lista |
| No se podía ordenar nada | Las cabeceras de las columnas ordenan, y el orden de cada sección se recuerda |
| La página de un álbum se teñía de un gris sucio, sobre todo en claro | Lleva el color de la carátula, y el texto pasa a claro u oscuro según él |
| «…» solo salía con el ratón encima | Está siempre, en la última columna |
| La descripción se cortaba y no había forma de leerla | «MÁS» la abre entera |
| Un álbum de dos discos repetía los números sin explicación | «Disco 1», «Disco 2» |
| Una sección o una playlist vacía decía lo mismo que cualquier otra página | Cada una dice lo suyo |
| Con las flechas, VoiceOver no decía a qué canción se había llegado | La dice |

## Punto por punto

| | Qué | Commit |
| --- | --- | --- |
| diseño 1 | `PageToolbar` y `PageFindField`. Todo está también en la barra de menús: «Ordenar por» en Visualización y «Buscar en la página» (⌥⌘F) en Ir | `6d1d716` |
| diseño 2 | `CoverPalette`: el color de Apple, corregido solo hasta que el texto secundario llega a 4,5:1 | `58b85ac`, `07bfd43` |
| diseño 6 | «…» siempre a la vista. Es un dibujo; el menú de verdad solo se monta en la fila activa | `afd80bc` |
| diseño 17 | Las cabeceras son botones, con su flecha. Lo ordenado y filtrado es lo que suena | `e267ba0`, `afd80bc` |
| diseño 18 | Cabeceras también en las playlists. La descripción mide como mucho 560 puntos | `07bfd43` |
| diseño 19, accesibilidad 16 | «MÁS» abre la descripción en un `popover`, con texto que se puede seleccionar | `07bfd43` |
| diseño 20 | Marca de explícito junto al título y encabezado de cada disco. La calidad **no** se enseña: ver abajo | `07bfd43` |
| diseño 21 | En una columna estrecha, todo centrado, la carátula a 200 puntos y los botones en una línea | `07bfd43` |
| diseño 28 | El aviso de «contenido guardado», en cristal y con el texto principal | `07bfd43` |
| accesibilidad 3 | Álbum, número y detalle de cada fila, como contenido adicional de VoiceOver | `afd80bc` |
| accesibilidad 4 | Las flechas dicen la fila, en las listas y en los resultados de Buscar | `afd80bc` |
| accesibilidad 5, 6 | La selección usa los colores del sistema: de énfasis si las teclas van a la lista, apagados si no | `afd80bc` |
| accesibilidad 10 | Se dice la página que llega y lo que falla, también en un videoclip | `afd80bc` |
| accesibilidad 18 | Desde el 125 %, el título ocupa hasta dos líneas. **La cápsula y la cabecera de la cola son del encargo del reproductor** y aquí no se tocan | `afd80bc` |
| accesibilidad 38 | Inicio, Fin y escribir el principio de un título | `afd80bc` |
| estados 3 | Una frase para cada sección vacía, para una playlist vacía y para una búsqueda sin resultados. Lo que viene de Apple se puede reintentar | `07bfd43` |
| estados 9 | **Ya estaba**, de la primera ola: `lasElegidasDeUnaPáginaSoltadaSiguenSiendoLasMismas` | – |
| calidad 14 | `PageSource` partido en cuatro protocolos, sin implementaciones vacías por defecto | `ac364e5` |

**Por qué no se enseña la calidad.** Presto reproduce AAC a unos 256 kbps, como la web, y el sonido sin pérdida está fuera del
plan (`PLAN.md`, «Fuera por limitación de Apple»). Apple dice que un álbum es «Lossless», pero no es lo que se oye aquí.

## Arreglos tras la segunda revisión

Una revisión independiente encontró siete cosas, y las siete eran ciertas.

| | Qué pasaba | Ahora | Commit |
| --- | --- | --- | --- |
| 1 | Una lista ordenada o filtrada que no había llegado entera dejaba la cola a medias, sin decirlo | Una fila suena en el acto y lo que falta entra en su sitio. «Reproducir» en una lista ordenada y «Aleatorio» esperan a tenerla entera. Si no llega, se dice | `745b963` |
| 2 | Con un orden recordado, Canciones enseñaba primero las cien primeras, mal ordenadas, y el esqueleto en cada visita | Se espera a tenerla entera, y al volver sale ya ordenada | `284b9c7` |
| 3 | En oscuro, con una carátula clara, la cápsula y la barra de herramientas salían blancas sobre un color claro | Van en claro sobre esa página, y los avisos también | `1708c8f` |
| 4 | La estrella y las barritas no se veían sobre algunos colores | Si no llegan a 3:1, van del color del texto | `cf91dad` |
| 5 | En una página que no se ordena, las cabeceras eran botones para VoiceOver, y ordenaban | Son solo títulos | `b849411` |
| 6 | Intro en el campo antes de acabar de buscar elegía la primera de la lista anterior | Espera a lo buscado | `7e6c711` |
| 7 | El color del texto sobre la carátula y la llamada que pone al día la barra no tenían prueba | La tienen | `93c7edd` |

La 3 estaba a la vista en las capturas de la primera entrega, y no se vio.

- **La primera sincronización.** Con un orden recordado, Canciones enseña el esqueleto hasta que llega entera, en vez de las cien
  primeras. Si falla, enseña lo que haya.
- **Memoria.** `ListShelf` guarda una lista ya ordenada por sección con orden recordado (tres como mucho). Se vacía al olvidar las
  páginas.

## Ordenar y buscar

- **Quién manda.** `PageModel` guarda dos cosas: `state`, lo que ha llegado, y `shown`, lo que se pinta. Reproducir, elegir,
  arrastrar y los menús usan `shown`.
- **Qué se recuerda.** El orden de Canciones, Álbumes y Artistas, entre arranques. El de una playlist, no: su orden es suyo, y
  una tercera pulsación en la misma cabecera lo devuelve. Un álbum no se ordena.
- **Cómo compara.** Igual que la base de datos: sin artículos, tildes ni signos, con los números por su valor y la ñ detrás de la n.
- **Dónde se hace.** Hasta 300 elementos, en el acto. Más, fuera del hilo principal, y mientras tanto se ve la lista anterior.
- **Escape** suelta lo elegido y, si no hay nada, lo buscado. Con el cursor en el campo, es del campo.
- **Intro en el campo** pasa a la lista con la primera elegida, cuando ha acabado de buscar.

## Accesibilidad

- **VoiceOver:** las cabeceras dicen «Ordenar por Artista» y su sentido. Al buscar se dice cuántas quedan. Las copias de la
  descripción con las que se mide no se leen.
- **Contraste:** el texto secundario sobre el color de la carátula llega a 4,5:1, comprobado con 12 colores de carátulas y tres
  extremos. Con «Aumentar contraste» no hay color.
- **Teclado:** todo lo de la barra de herramientas está en los menús. Pulsar una fila ya elegida devuelve el teclado a la lista.
- **Texto ampliado:** visto al 200 % en las dos anchuras.

## Componentes del sistema

`searchable`, `searchFocused`, `ShareLink`, `Menu`, `Picker`, `popover`, `ContentUnavailableView`, `accessibilityCustomContent`,
cristal y los colores de selección de `NSColor`.

Lo propio, y por qué:

- **Las cabeceras ordenables.** Las del sistema solo existen en `Table`, y las listas de Presto no lo son
  ([fase-8-paginas.md](fase-8-paginas.md)).
- **Los colores de selección se piden a AppKit** porque SwiftUI solo los da dentro de `List`.
- **El modo de la barra de título se cambia con AppKit** (`TitlebarAppearance`). `toolbarColorScheme` solo llega a los iconos: el
  cristal y el campo de buscar seguían en oscuro.
- **La barra cambia después que la página** (`RootModel.updateToolbar`). El sistema tarda unos 20 ms en poner o quitar cada
  elemento, y hecho a la vez doblaba lo que tarda Álbumes en verse.

## Cifras

En Release, con el Mac ocupado por otros trabajos.

### Con 3.000 canciones, en la ventana

| | Hilo principal, mediana | Máximo | En verse, mediana |
| --- | --- | --- | --- |
| Ordenar | 7,2 ms | 33,1 ms | 37,5 ms |
| Buscar | 10,6 ms | 39,3 ms | 52,6 ms |

Un fotograma de 60 Hz son 16,7 ms: la mediana cabe, el máximo no siempre. Solo se rehacen las filas que se ven. La primera vez
que se ordena por artista se ve en unos 80 ms. En la pasada entera, con el Mac cargado, tardó 211 ms, y buscar, 125 ms de mediana;
el hilo principal siguió por debajo de 13 ms de mediana.

### El cálculo, fuera del hilo principal

| 3.000 canciones | Mediana | Máximo |
| --- | --- | --- |
| Ordenar por artista, la primera vez (hay que preparar los textos) | 17,95 ms | 37,08 ms |
| Ordenar por artista, después | 2,14 ms | 2,38 ms |
| Ordenar por duración | 0,26 ms | 0,29 ms |
| Buscar la primera letra | 9,84 ms | 71,69 ms |
| Otra letra | 0,22 ms | 0,26 ms |
| Otra letra, con la lista ordenada | 2,02 ms | 25,96 ms |
| Recolocar las 3.000 elegidas (en el hilo principal) | 2,65 ms | 23,06 ms |

`swift test -c release -Xswiftc -enable-testing --filter ListingPerformanceTests`

### Cambiar de sección (mediana de tres pasadas, procesador despierto)

| | Antes | Barra a la vez | Ahora |
| --- | --- | --- | --- |
| Inicio | 58,8–62,2 ms | 67,2–72,9 ms | 62,4–72,8 ms |
| Álbumes | 44,2–50,1 ms | 86,8–87,3 ms | 46,0–54,4 ms |
| Canciones | 51,3–57,3 ms | 60,3–65,5 ms | 55,6–68,3 ms |

Canciones e Inicio quedan unos milisegundos por encima; las pasadas se solapan.

## Pruebas

`swift test`: 1.928 pruebas, todas bien (1.852 antes). Con `PRESTO_PUBLICA`, 1.919, todas bien, y `WindowSnapshot` se compila sin
ninguna de las variables nuevas.

Se han estropeado a la vez 19 de los cambios y cada uno lo ha notado su prueba. Con los demás no se ha hecho.

Autotest, cada parte a solas, en Release:

| Parte | Comprobaciones | Parte | Comprobaciones |
| --- | --- | --- | --- |
| `lists` (nueva) | 27 | `firstrun` | 61 |
| `pages` | 79 | `text` | 36 |
| `selection` | 30 | `nav` | 4 |
| `menu` | 27 | `reposo` | 39 |
| `menubar` | 21 | `lyrics` | 63 |
| `search` | 30 | | |

La pasada entera se ha hecho dos veces, las dos con otros trabajos en marcha:

- **La última: 694 bien y un fallo**, «segundo plano: las barras frenan hasta su reposo sin saltos ni volver atrás». Mide
  velocidades con el reloj, y esta rama no toca esas barras. La parte `player`, a solas, ha pasado tres veces de tres (111).
- **La primera: ocho fallos**, y ninguno ha vuelto a salir en la última:
  - Uno era de verdad: `firstrun` esperaba el texto antiguo de Canciones sin nada. Arreglado.
  - Una medida de Buscar, que a solas pasa.
  - Dos del botón de reproducir de un artista, que salían a ratos y solo en esta rama (tres pasadas de once; en la base, ninguna
    de tres). Lo más probable es que el clic cayera antes de llegar la página. Ahora la prueba la espera, y desde entonces
    `pages` ha pasado las seis veces que se ha repetido a solas y en la pasada entera.
  - Cuatro de la letra, que esta rama no toca. A solas falla a ratos aquí (dos pasadas de seis) y en `556b929` (una de seis),
    con una comprobación en común: «la letra pasa de línea sin saltar ni retroceder».

Parte nueva del autotest: `PRESTO_SELFTEST_ONLY=lists`. Capturas de una lista ordenada, filtrada o elegida: `PRESTO_PAGE_SORT`,
`PRESTO_PAGE_FIND`, `PRESTO_PAGE_SELECT` y `PRESTO_ACTIVE`, con `PRESTO_SNAPSHOT`. Nada de eso va en la app publicada.

### Tras la segunda revisión

`swift test`: 1.948 pruebas, todas bien. Con `PRESTO_PUBLICA` compila; las pruebas no se han repetido así.

Se han estropeado, uno a uno, 15 de los cambios, al menos uno de cada punto, y cada uno lo ha notado su prueba.
`conUnOrdenRecordadoNoSeVenLasCienPrimeras` no nota el suyo si la lista entera llega antes de acabar de ordenar las cien; sí lo
hace siempre `conUnOrdenRecordadoSeEsperaATenerlaEntera`.

Autotest en Release, cada parte a solas y con otros trabajos en marcha: `lists` (27), `pages` (79), `selection` (30), `search` (30),
`menubar` (21) y `text` (36), todo bien. Dos partes fallan a ratos:

- **`lyrics`:** dos pasadas limpias de cinco. Tres comprobaciones de una pasada no se han repetido. Las otras dos veces fueron cinco
  fallos con un solo origen: el clic simulado en el botón de ampliar la letra no hacía nada. **Ya pasaba antes:** repitiendo solo ese
  clic, falla 37 veces de 120 en `556b929` y 32 de 120 aquí. No se sabe por qué.
- **`player`:** una pasada limpia (111) de tres. En las otras, un fallo cada vez y distinto: «segundo plano: las barras frenan hasta su
  reposo», ya conocido, y «al volver a abrirla empieza por lo siguiente», que no se ha comparado con la base.

## Sin comprobar

- **La tinta de la cápsula, con una prueba.** El cristal la recolorea al componerse y no sale en ningún mapa de bits. Las pruebas
  miran que la ventana le ponga el modo de la página y cuál es; que se lee se ha visto en capturas.
- **La barra y la cápsula en claro con la ventana activa.** Las capturas son con la ventana en segundo plano, donde el sistema
  apaga los iconos de la barra.
- **Con la cuenta real:** nada. En particular, que los colores, los números de disco y la dirección de un artista lleguen como se
  supone.
- **Con VoiceOver encendido:** se ha leído el árbol de accesibilidad y lo que se le manda decir, no se ha oído.
- **Con la ventana delante:** el menú de compartir del sistema, el `popover` de la descripción y ⌥⌘F con el teclado de verdad.

## Para decidir

1. **El color de la página no depende del modo.** Un álbum oscuro se ve oscuro también en claro, como en Música. Desde la
   [fase 10](fase-10-tinte.md), en modo oscuro la página siempre es oscura, y su color pasa por debajo de las columnas.
2. **Las carátulas casi grises** se quedaban sin color. Desde la fase 10 también llevan el suyo.
3. **El orden de una playlist no se recuerda.**
4. **⌥⌘F** para buscar en la página.
5. **Los artistas** ofrecen «Compartir» también en su tarjeta.
6. **Con un panel abierto,** el campo de buscar queda en la esquina, sobre el borde entre la página y el panel. Es donde lo pone el
   sistema. Se probó a separarlo con un hueco en la barra del panel y no se movió.

7. **La barra y la cápsula se ponen en claro** en modo oscuro sobre una carátula clara. Con un panel abierto, que sigue oscuro, el
   cristal claro cae a medias sobre él. La otra opción es oscurecer el color de la página en modo oscuro: es lo que se hizo
   en la [fase 10](fase-10-tinte.md).
8. **Lo encendido en la cápsula** lleva un fondo gris, en vez del color de énfasis, sobre las páginas con color. Ya no: desde la
   [fase 10](fase-10-tinte.md) lleva el de énfasis siempre.

## Cómo deshacerlo

Cada fila de la tabla es un commit, pero se apoyan unos en otros: hay que revertirlos del último al primero. Para quitar solo el
color, que `CoverPalette.init` devuelva siempre `nil`. Para dejar la barra vacía, quitar `PageToolbar` y `PageFindField` de
`RootView.swift`.
