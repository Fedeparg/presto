# Fase 10 — La página Canciones, como la de Música

Rama `trabajo/fase-10-tabla-canciones`, sobre `e5cf2b02`. **La tabla no está puesta: la página se ve como antes.** El encargo era hacerla con `Table` de SwiftUI y, si no daba la talla, parar y decirlo con cifras. No la da. Falta decidir con qué se hace.

Todo con `UIPreview` en Release, canciones inventadas, la ventana aparcada y detrás, y a 120 Hz. No se ha abierto la app real ni ha sonado nada.

## 1. `Table` va peor que la lista de ahora

La página entera con `Table` (ocho columnas, filas de 24 puntos, sin carátulas; menú, arrastre y «…» en la tabla o en la fila señalada) contra la de ahora (filas de 46 puntos con carátula), en la misma compilación. 3.000 canciones, una pasada, con el Mac para ella sola.

| | La de ahora | `Table` | `Table` sin menú, arrastre, ratón ni teclado |
| --- | --- | --- | --- |
| Volver a abrirla: contenido | 73 ms | **301 ms** | 264 ms |
| Despacio: fotogramas perdidos | 0 % | **13,8 %** | 14,6 % |
| Con impulso, bajar: perdidos / vuelta más larga | 1,9 % / 16 ms | **22,7 % / 100 ms** | 23,5 % / 124 ms |
| Con impulso, volver | 3,4 % / 16 ms | **24,7 % / 115 ms** | 23,9 % / 108 ms |
| A 25.000 pt/s, bajar | 90 % / 165 ms | **98 % / 518 ms** | 98 % / 715 ms |
| A 25.000 pt/s, volver | 90 % / 102 ms | **96 % / 440 ms** | 97 % / 857 ms |

Quitarle todo lo que no es texto no la arregla: lo caro es la propia `Table`. Para estas cifras el gesto se mandó sin fases, también en la página de ahora: con ellas, la tabla solo atendía el primer evento de los sintéticos. Con fases, la de ahora da lo mismo (92 % a 25.000 pt/s, vuelta más larga 98 ms) y con 10.000 canciones también (92 %, 155 ms).

Esto reproduce en el banco vueltas de 65–165 ms en la página de 3.000. **La pausa de 404 ms que vio el dueño no ha salido**, así que su causa sigue sin saberse.

## 2. Con qué se podría hacer

Un prototipo aparte, fuera del repositorio, con las mismas ocho columnas, 3.000 filas de 24 puntos y lo mínimo en cada celda. Se mide en **millones de instrucciones de la app por fila nueva**, que dependen mucho menos de lo ocupado que esté el Mac (lo estaba, así que los milisegundos salen inflados y solo valen para comparar).

| | Abrir | Impulso (42 pt por paso) | 25.000 pt/s (208 pt por paso), bajar / volver |
| --- | --- | --- | --- |
| `Table` de SwiftUI | 163 ms, 982 M | 76,7 M | 177 M / 26,3 M |
| `NSTableView` (AppKit) | 81 ms, 501 M | 17,0 M | 7,9 M / 7,9 M |
| Lista perezosa de SwiftUI, un texto por columna | 53 ms, 251 M | 14,9 M | 12,2 M / 12,1 M |
| **Lista perezosa de SwiftUI, cada fila un solo dibujo (`Canvas`)** | **45 ms, 154 M** | **6,9 M** | **6,2 M / 6,2 M** |

La lista perezosa con un texto por columna se probó también en el banco, dentro de la app y sin botones ni menús: pierde el 0,3 % de los fotogramas con impulso (1,9–3,4 % la de ahora) y se vuelve a abrir en 50 ms. A 25.000 pt/s queda como la de ahora (89–90 %): pasan el doble de filas.

**Propuesta: la lista perezosa con cada fila en un solo dibujo.** Es SwiftUI, sin excepciones, y en el prototipo sale algo más barata que AppKit. Lo que `Table` daba hecho habría que escribirlo: la cabecera fija con anchos que se cambian y se recuerdan. La selección, el teclado, el menú, el arrastre y VoiceOver ya los tienen las listas de Presto. No está medido con la fila completa dentro de la app, y a 25.000 pt/s ninguna de las cuatro llega a un fotograma cada 8,3 ms.

## 3. Lo que sí queda hecho

- **Ordenar Canciones por género y por favorita**, en el menú de orden. Las favoritas empiezan por las marcadas; los empates se quedan por título. Para ordenar por favorita se pregunta a Apple por las canciones de las que aún no se sabe.
- **Las reproducciones**, listas para su columna y su orden, pero sin nadie que las pida todavía: se leen de una vez y en segundo plano de la biblioteca del Mac (`MusicLibraryRequest<Song>`), con el permiso que Presto ya tiene, se casan por identificador o por título, artista y álbum, y se guardan. **Sin probar con una biblioteca de verdad**: al ponerlas, mirar en el registro `library.plays`, que dice cuántas se han casado.
- **La columna de la nube, fuera**: Presto no sabe qué canciones están descargadas (`docs/DESCARGAS.md`).

## 4. Lo aprendido de `Table`, por si vuelve

- El estilo de borde a borde de Música es `.bordered(alternatesRowBackgrounds: true)`, con filas de 24 puntos. `.inset` las redondea.
- `contentMargins(.bottom)` no le hace nada: el hueco de la cápsula se deja con `safeAreaPadding(.bottom)`.
- `TableColumnCustomization` guarda también los anchos.
