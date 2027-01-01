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

En el banco (`PRESTO_SELFTEST_ONLY=search-cost`, compilación optimizada, el Mac para él solo). Mediana de cada una de las dos
pasadas, en milisegundos del hilo principal. Antes del cambio y después de las dos partes:

| La vuelta más larga | Antes | Ahora |
|---|---|---|
| Abrir Buscar | 86 y 81 | 92 y 88; con ocho recientes, 104 y 94 |
| Primera letra, catálogo | 33 y 29 | 33 y 36 |
| Cada letra, catálogo, sin esperar a las sugerencias | 14 y 13 | 15 y 14 |
| Cada letra, catálogo, con sugerencias nuevas | 17 y 16 | 22 y 19 |
| Primera letra, biblioteca | 45 y 49 | 52 y 52 |
| Cada letra, biblioteca | 18 y 19 | 23 y 23 |

- **Escribir cuesta algo más que antes**: de 1 a 5 ms en cada letra, y hasta 7 en la primera. Con sugerencias nuevas son
  90-95 millones de instrucciones por letra, antes 74-76; en la biblioteca, las mismas. A 60 Hz un fotograma son 16,7 ms, así
  que esas letras pueden perder uno, como ya pasaba en la biblioteca.
- No se ha separado a qué se debe. En el catálogo salen hasta diez filas, antes ocho, y ahora van sobre cristal.
- La página de debajo no cuenta: antes se evaluaba `SearchPage` en cada palabra y ahora no.
- La fila de recientes añade unos 50 millones de instrucciones a abrir Buscar.
- Nada pasa de 150 ms.

## Lo que no se ha podido saber de Música

- Si los recientes de la biblioteca son otros: aquí cada selector tiene los suyos.
- Cuántos recuerda.
- Qué hace un clic en una canción del panel: se ha puesto lo de las listas de Presto.
- Si al volver de un álbum el panel sigue abierto: aquí vuelve cerrado, y lo abren la flecha abajo, un clic en el campo o
  escribir.
