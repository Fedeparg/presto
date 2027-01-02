# Fase 10 — La página Canciones, como la de Música

Rama `trabajo/fase-10-tabla-canciones`. Canciones es una tabla densa de una línea por canción, sin carátulas: filas de 24 puntos alternas y de borde a borde, cabecera fija con el título «Canciones» en la barra, y las columnas Título, Duración, Artista, Álbum, Género, Favorita y Reproducciones.

Todo lo de abajo, con `UIPreview` en Release, canciones inventadas, la ventana aparcada y detrás, y a 120 Hz. No se ha abierto la app real ni ha sonado nada.

## 1. Cómo está hecha

- **Las filas van dibujadas** de cuatro en cuatro en un `Canvas` de SwiftUI (`SongsPage.swift`). No es `Table`: el porqué, en el apartado 4.
- **Solo están puestos los dibujos que se ven y dos más por cada lado**, unas 56 filas con la ventana de siempre. Al desplazarse, el que sale por un lado entra por el otro con otras canciones. Lo que ocupa no depende de cuántas haya. Las canciones sí están enteras en memoria: ordenar, ⌘A, elegir un tramo y escribir para buscar no esperan a nada.
- Con VoiceOver o Control por botón es una lista perezosa: van de un elemento al siguiente, y lo que no está puesto no existe para ellos. Entonces la memoria sí crece al recorrerla.
- **Como todas las filas miden lo mismo, de un punto se sabe la fila** sin preguntar a ninguna vista. Una sola pieza, siempre puesta y del tamaño de la tabla, atiende el clic, el menú y el arrastre; los botones (reproducir, «…» y la estrella) solo se ponen en la fila señalada y en la última tocada. Con la tabla en marcha no hay ninguna señalada, y el primer clic al pararse no se pierde: al apretar se coloca la fila antes de que el clic llegue a la ventana.
- **VoiceOver** tiene un elemento por fila, con las mismas acciones que en las demás listas y el género y las reproducciones en «Más contenido». Se montan cuando la tabla se calma; con VoiceOver o Control por botón en marcha, desde el principio. Las cabeceras son botones de orden.
- **Las columnas** (`SongColumns.swift`) llenan la página hasta que se cambia el ancho de una. Desde entonces se quedan como estén, como en Música, y se recuerdan. Si no caben, encogen y luego se van quitando Género, Reproducciones, Álbum, Duración y Artista. No hay desplazamiento horizontal.
- **La columna de la nube, fuera**: Presto no sabe qué canciones están descargadas (`docs/DESCARGAS.md`).
- **Reproducciones**: se leen de la biblioteca del Mac (`MusicLibraryRequest<Song>`), con el permiso que Presto ya tiene, y se casan por identificador o por título, artista y álbum. Mientras no se sepa ninguna, no hay columna. **Sin probar con una biblioteca de verdad**: `library.plays`, en el registro, dice cuántas se han casado.
- Con el ratón sobre el artista o el álbum ya no sale su enlace: un clic ahí elige la fila. Se va desde el menú.

## 2. Contra la página de antes

El mismo banco, alternando las dos, con el Mac para ellas solas. Con 3.000 canciones, dos pasadas buenas de tres (en la otra no se desplazó ninguna de las dos versiones, porque la ventana no se veía); con 10.000, una.

| | Antes, 3.000 | Ahora, 3.000 | Antes, 10.000 | Ahora, 10.000 |
| --- | --- | --- | --- | --- |
| Volver a abrirla, hasta el contenido | 70 / 65 ms | 50 / 21 ms (ver abajo) | 70 ms | 63 ms |
| Impulso, bajar: perdidos | 4,2 / 0,9 % | 0 / 0 % | 1,7 % | 0 % |
| Impulso, volver: perdidos | 4,0 / 2,6 % | 6,2 / 0 % (ver abajo) | 2,5 % | 0 % |
| 25.000 pt/s, bajar: perdidos y vuelta más larga | 92 / 91 %, 103 / 94 ms | 29 / 5 %, 23 / 13 ms | 89 %, 124 ms | 0 %, 8 ms |
| 25.000 pt/s, volver | 92 / 90 %, 116 / 91 ms | 8 / 37 %, 25 / 18 ms | 92 %, 138 ms | 16 %, 14 ms |

- **Volver a abrirla es un empate**, no una mejora. Los 21 ms no son de fiar: en esa pasada la vuelta siguiente duró 93 ms, y en la de 50 ms, 90. Sumadas las dos primeras vueltas, las dos versiones andan por los 100 ms. Una versión anterior de la tabla, con tres pasadas de cada una: 78 / 63 / 66 antes y 70 / 67 / 73 ms después con 3.000; 65 / 66 / 65 y 61 / 48 / 71 con 10.000.
- **Un parón de 293 ms**, una sola vez, en el impulso de vuelta con 3.000. En las otras ocho pasadas de la tabla que reutiliza dibujos la vuelta más larga fue de 5 a 8 ms. Las vistas que se rehicieron son las mismas que en las demás, así que no es la tabla haciendo filas de más; la causa no se sabe. Podría tener que ver con la pausa de 404 ms que vio el dueño en la página de antes, que tampoco se ha explicado.
- A 25.000 pt/s los fotogramas perdidos bailan mucho entre pasadas (de 0 a 37 %) con el mismo trabajo hecho: el mismo número de instrucciones y de filas dibujadas.
- **Elegirlas todas cuesta más que antes**: con 3.000, ⌘A pasa de 11,6 a 19,1 ms, y soltarlas, de 13,5 a 22,2 (medianas; Mac sin exclusiva). Hay que volver a dibujar todas las filas a la vista, porque el texto cambia de color. Elegir una más, igual: 10,9 y 10,3.
  - Since 0.2 the table keeps its texts laid out, and choosing them all takes 11.7 ms again (18 ms just before, same Mac; medians), and letting them go, 14.4 (20.5). Measured in dark mode, where the text is the same white either way. In light mode it goes from black to white, and the first time it still has to be laid out.
- Ordenar y buscar entre 3.000, sin diferencia clara: unos 18 ms del hilo principal.

## 3. La memoria, y de cuántas en cuántas

La primera versión (`57c7b9cb`) usaba la lista perezosa de SwiftUI, que no suelta lo que ya ha montado: recorrida entera, con 6.000 canciones, llegaba a 409 MB. La página de antes llegaba a 214. Con los dibujos que se reutilizan:

| | 6.000 canciones, cuatro pasadas | 50.000, una |
| --- | --- | --- |
| Recorrida hasta el final | 145–160 MB | 207 MB |
| Diez segundos quieta | 124–128 MB | 178 MB |
| De vuelta en Inicio | 81–89 MB | 135 MB, y 121 a los veinte segundos |

Medido con el Mac compartido y leyendo la app su propia huella, sin `Scripts/memoria.sh` (usa `footprint`, `vmmap` y `heap`). En exclusiva salió mejor: 134 y 100 MB con 6.000.

**Con 50.000 canciones los datos ya no son unos pocos MB**: entre 35 y 55 más que con 6.000, alrededor de 1 KB por canción, contando también las copias del origen inventado del banco. Los dibujos puestos son los mismos. Si alguien tiene una biblioteca así, lo siguiente sería adelgazar `TrackRow`, no la tabla.

El tamaño del bloque y el margen, con 6.000 canciones, una pasada de cada uno y el Mac en exclusiva. Las filas son las que hay puestas a la vez, aproximadas:

| Margen por lado / avance | Filas | Volver a abrirla | Impulso: perdidos, bajar / volver | 25.000 pt/s: perdidos y vuelta más larga, bajar | Recorrida entera / en reposo |
| --- | --- | --- | --- | --- | --- |
| **8 filas / de 4 en 4** | 56 | 82 ms | 0 % / 0 % | 0,4 %, 13 ms | **132 / 98 MB** |
| 32 / de 4 en 4 | 100 | 130 ms | 0 % / 0 % | 0 %, 8 ms | 164 / 119 MB |
| 32 / de 32 en 32 | 130 | 142 ms | 2,8 % / 2,0 % | 27 %, 22 ms | 171 / 133 MB |
| 128 / de 4 en 4 | 300 | 269 ms | 0 % / 0 % | 37 %, 31 ms | 235 / 206 MB |
| 128 / de 128 en 128 | 420 | 362 ms | 1,7 % / 0,9 % | 57 %, 97 ms | 317 / 262 MB |

**Avanzar a saltos grandes cuesta un parón en cada salto** (65 ms con bloques de 128 filas, con impulso normal): todo el bloque se dibuja en el mismo fotograma. De cuatro en cuatro el trabajo sale repartido solo. Y 300 filas puestas tampoco ayudan: se tarda más en abrir y se ocupa más, sin ganar fluidez. Después de esta tabla, al abrir se ponen solo los que se ven y los de los lados justo después.

A 25.000 pt/s no hay huecos en blanco: 0 filas vacías en 20 capturas de la ventana en plena marcha (`PRESTO_SELFTEST_ONLY=songs`).

**La pausa de 404 ms que vio el dueño en la página de antes no ha salido nunca en el banco**: su causa sigue sin saberse.

## 4. Por qué no `Table`

La página entera con `Table` (ocho columnas, filas de 24 puntos, sin carátulas; menú, arrastre y «…» en la tabla o en la fila señalada) contra la de antes (filas de 46 puntos con carátula), en la misma compilación. 3.000 canciones, una pasada, con el Mac para ella sola.

| | La de antes | `Table` | `Table` sin menú, arrastre, ratón ni teclado |
| --- | --- | --- | --- |
| Volver a abrirla: contenido | 73 ms | **301 ms** | 264 ms |
| Despacio: fotogramas perdidos | 0 % | **13,8 %** | 14,6 % |
| Con impulso, bajar: perdidos / vuelta más larga | 1,9 % / 16 ms | **22,7 % / 100 ms** | 23,5 % / 124 ms |
| Con impulso, volver | 3,4 % / 16 ms | **24,7 % / 115 ms** | 23,9 % / 108 ms |
| A 25.000 pt/s, bajar | 90 % / 165 ms | **98 % / 518 ms** | 98 % / 715 ms |
| A 25.000 pt/s, volver | 90 % / 102 ms | **96 % / 440 ms** | 97 % / 857 ms |

Quitarle todo lo que no es texto no la arregla: lo caro es la propia `Table`. Para estas cifras el gesto se mandó sin fases, también en la página de antes: con ellas, la tabla solo atendía el primer evento de los sintéticos. Con fases, la de antes da lo mismo (92 % a 25.000 pt/s, vuelta más larga 98 ms) y con 10.000 canciones también (92 %, 155 ms).

### Las otras maneras

Un prototipo aparte, fuera del repositorio, con las mismas ocho columnas, 3.000 filas de 24 puntos y lo mínimo en cada celda. Se mide en **millones de instrucciones de la app por fila nueva**, que dependen mucho menos de lo ocupado que esté el Mac (lo estaba, así que los milisegundos salen inflados y solo valen para comparar).

| | Abrir | Impulso (42 pt por paso) | 25.000 pt/s (208 pt por paso), bajar / volver |
| --- | --- | --- | --- |
| `Table` de SwiftUI | 163 ms, 982 M | 76,7 M | 177 M / 26,3 M |
| `NSTableView` (AppKit) | 81 ms, 501 M | 17,0 M | 7,9 M / 7,9 M |
| Lista perezosa de SwiftUI, un texto por columna | 53 ms, 251 M | 14,9 M | 12,2 M / 12,1 M |
| **Lista perezosa de SwiftUI, cada fila un solo dibujo (`Canvas`)** | **45 ms, 154 M** | **6,9 M** | **6,2 M / 6,2 M** |

La lista perezosa con un texto por columna se probó también en el banco, dentro de la app y sin botones ni menús: pierde el 0,3 % de los fotogramas con impulso (1,9–3,4 % la de antes) y se vuelve a abrir en 50 ms. A 25.000 pt/s queda como la de antes (89–90 %): pasan el doble de filas.

## 5. Lo aprendido de `Table`, por si vuelve

- El estilo de borde a borde de Música es `.bordered(alternatesRowBackgrounds: true)`, con filas de 24 puntos. `.inset` las redondea.
- `contentMargins(.bottom)` no le hace nada: el hueco de la cápsula se deja con `safeAreaPadding(.bottom)`.
- `TableColumnCustomization` guarda también los anchos.
