# Fase 10 — Búsquedas recientes y resultados mientras se escribe

Rama `trabajo/fase-10-busqueda`. Dos cosas que Música hace en Buscar y Presto no.

## Resumen

| | Antes | Ahora |
|---|---|---|
| Sin escribir nada | Las categorías | Encima, «Búsquedas recientes» con «Borrar» |
| Al escribir | La página se cambiaba por una lista | Un panel de cristal cuelga del campo y la página sigue debajo |
| Esc | Soltaba lo elegido y luego borraba el texto | Cierra el panel y luego borra el texto |
| Clic en una canción encontrada | Sonaba | La elige; suena con dos clics, con Intro o con el botón de su carátula |

## Búsquedas recientes

- **Cuenta lo que se abre o se pone**, desde el panel, desde los resultados o desde uno de sus «Ver todo». No cuentan el
  texto escrito ni los sitios a los que se llega con un menú («Ir al artista»).
- La última, primero y sin repetir. Se recuerdan 20 de Apple Music y 20 de la biblioteca, cada selector con las suyas.
- **No sale del Mac.** No se ha encontrado ninguna lista de Apple documentada, y el texto de Música al borrarla dice que es
  el historial «de este dispositivo». Va en la base de Presto (`search.recents`), se guarda fuera del hilo principal y de
  una en una, y se borra al cerrar la sesión o cambiar de cuenta.
- **Está desde el primer fotograma.** Se lee de memoria. Mientras no hay categorías, la fila se pinta encima de la silueta,
  que le deja el hueco exacto: al llegar, nada se mueve (`theRowDoesNotWaitNorMove`).
- Una canción lleva a su álbum. Si no se sabe cuál es, se pregunta a Apple como en «Ir al álbum».
- Las medidas y los textos son los de Música: ficha de 218 × 70, imagen de 42, separación de 16.

## El panel

- Hasta tres textos y siete resultados, de las mismas peticiones de antes. De la biblioteca, cuatro canciones y dos de cada
  otro tipo.
- **La página no cambia hasta que se busca.** `SearchModel` guarda los resultados aparte de lo que se escribe, así que
  siguen debajo con sus teclas y su selección. Ninguna vista de la página se vuelve a evaluar con una letra
  (`itHangsFromTheFieldOverThePageAndThePageStays`).
- **El alto se calcula, no se mide**, y llega como mucho hasta la cápsula; si hay más, se desplaza.
- Las filas se identifican por su posición y solo se evalúan si cambia lo que enseñan.
- «No hay resultados» se queda hasta la respuesta siguiente, para que no parpadee con cada letra.
- El cristal es `floatingGlass`, con lo que «Reducir transparencia» lo hace opaco. Es una vista de la página, no una
  ventana.
- Un clic fuera lo cierra. En la página no hace nada más; en la barra lateral o en la cápsula, también lo que toque. Hace
  falta mirar los clics de la ventana (`SearchClicks`): una vista que los recogiera taparía el desplazamiento de debajo.
- VoiceOver dice cuántas hay 0,7 segundos después de la última respuesta y lee cada fila entera.

## Lo que cuesta

En el banco (`PRESTO_SELFTEST_ONLY=search-cost`, compilación optimizada). Antes es `a3e06e4b`, que ya lleva las búsquedas
recientes pero no el panel. Mediana de cada una de las dos pasadas, alternadas, en milisegundos del hilo principal:

| La vuelta más larga | Sin el panel | Con el panel |
|---|---|---|
| Abrir Buscar | 80 y 92 | 90 y 100 |
| Abrir Buscar con ocho recientes | 103 y 101 | 97 y 101 |
| Primera letra, catálogo | 35 y 24 | 32 y 31 |
| Cada letra, catálogo, sin esperar a las sugerencias | 15 y 12 | 13 y 13 |
| Cada letra, catálogo, con sugerencias nuevas | 21 y 15 | 17 y 19 |
| Primera letra, biblioteca | 63 y 42 | 43 y 35 |
| Cada letra, biblioteca | 29 y 20 | 26 y 23 |

- Entre una pasada y otra de la misma versión hay tanto como entre versiones. En otras cuatro parejas, sin el Mac libre, una
  letra con sugerencias nuevas costó de 1 a 3 ms más que antes en tres, y menos en la otra. Con ellas un fotograma de 60 Hz (16,7 ms) se puede perder, como ya pasaba a ratos.
- **Lo caro del panel era rehacer la vista de cada imagen** (`.id(artwork)`): unos 5 ms y 10 millones de instrucciones por
  letra. Ahora la vista se queda y suelta ella la imagen anterior (`ArtworkView.isReused`). Quitando uno a uno el menú, el
  ratón y el cristal no se ganaba casi nada.
- **La fila de recientes añade unos 50 millones de instrucciones a abrir Buscar**, sobre 400-450, y hasta 20 ms según la
  pasada. Son las cinco o seis fichas que se ven: más o menos la mitad es pintarlas y la otra mitad, el botón, el foco, el
  menú y la ayuda. No hay una pieza suelta que quitar. Se podría montar esa mitad después del primer fotograma, como las filas
  dibujadas de las rejillas; ahorraría unos 25 millones antes de pintarse, a cambio de más trabajo en total.
- Una letra tardó 182 ms en una de las pasadas. En ninguna letra de esa serie trabajó el hilo principal más de 37 ms: el resto
  fue espera. En esas otras cuatro pasadas no se ha repetido: la peor fue de 64 ms.

## Lo que no se ha podido saber de Música

- Si los recientes de la biblioteca son otros: aquí cada selector tiene los suyos.
- Cuántos recuerda.
- Qué hace un clic en una canción del panel: se ha puesto lo de las listas de Presto.
- Si al volver de un álbum el panel sigue abierto: aquí vuelve cerrado, y lo abren la flecha abajo, un clic en el campo o
  escribir.
