# Fase 4: catálogo

Rama: `fase-4-catalogo`. Empezada el 30-12-2026.

## Objetivo

Las secciones que no son la biblioteca: Novedades, Radio, páginas de artista, búsqueda, «Ver todo» y el pie de las páginas de álbum y playlist.

## Qué se investigó antes de programar

241 peticiones de solo lectura contra la API, sin ningún rechazo por exceso de peticiones. El informe completo está fuera del repositorio (lleva identificadores de la cuenta en sus registros); aquí va lo que condiciona el diseño.

### Reglas generales

- **Pedir solo los campos que se pintan** (`fields[tipo]=…`) es lo que más ahorra: más o menos la mitad en Novedades, Inicio y búsqueda.
- **`omit[resource]=autos`** quita relaciones que nadie pide en artista, álbum y búsqueda. **En las páginas editoriales deja la respuesta vacía**: ahí no se usa.
- **El enlace a la página siguiente pierde parámetros.** Apple conserva el idioma y la posición, pero no los campos, el tamaño de página ni la plataforma. El cliente los repone.
- **Revalidar es barato en catálogo:** con `ETag` e `If-None-Match`, «no ha cambiado» tarda unos 25 ms. En Inicio y en las letras ahorra bytes pero no tiempo.
- **Sin indicar idioma, los textos salen en el de la tienda**, no en el del sistema.

### Por sección

| Sección | Petición | Tamaño por la red |
| --- | --- | --- |
| Novedades | `editorial/{tienda}/groupings?name=music` | 49–68 KB |
| Radio | la misma con `name=radio&tabs=subscriber` | 35 KB |
| «Ver todo» editorial | `editorial/{tienda}/rooms/{id}` y sus `/contents` | 15 KB + 3 KB por página |
| «Ver todo» de Inicio | `me/recommendations/{id}/view/see-all?name=listen-now` | 6–14 KB |
| Artista | `catalog/{tienda}/artists/{id}?views=…` | 10 KB |
| Sugerencias de búsqueda | `search/suggestions` | 1,4 KB |
| Resultados de búsqueda | `search?with=topResults` | 5 KB |
| Álbum con pie | `albums/{id}?views=…` | 18,5 KB |

Trampas que no están en la documentación de Apple:

- **Novedades no es `name=new`** (da error): es `name=music`.
- **«Ver todo» de Inicio sin `name=listen-now` responde bien pero con los mismos 12 elementos**; con él llegan 40. Ese parámetro obliga a mandar la zona horaria.
- **Los identificadores de las filas de Inicio caducan**: hay que usar los de la última respuesta.
- **Una emisora puede ser tres cosas** (emisión en directo, episodio o cola de canciones) y se distingue por tres campos distintos.
- **Las carátulas de las playlists necesitan su código de recorte**: con el de los álbumes salen como una franja.

## Decisiones y por qué

### Novedades y Radio con los campos mínimos

El cliente pide la lista de campos mínima en vez de la petición «recomendada».

- **Por qué (medido en la investigación):** Radio baja de 73 a 35 KB y Novedades de 68 a 49 KB.
- **A cambio:** las tarjetas no traen enlace web, ni fecha de lanzamiento, ni si la canción tiene letra.
- **Cómo deshacerlo:** la lista está en `FieldSet.tiles`, en `Endpoints.swift`.

### El decodificador ya no lanza un error por cada parte ausente

Al decodificar un recurso, comprobar si tiene atributos, relaciones o vistas se hacía intentándolo y capturando el error.

- **Por qué (medido en Release):** Novedades pasa de 7,4 a 4,1 ms y una categoría de búsqueda de 14,5 a 3,0 ms. Beneficia a todas las respuestas, también a las de la fase 1.

### Peticiones condicionales en el cliente

`MusicAPIClient.data(for:ifNoneMatch:)` distingue «no ha cambiado» de «respuesta nueva con su marca».

- **Estado:** escrito y probado con servidor de mentira. Falta usarlo en la revalidación de páginas y comprobarlo contra Apple.

### Las estanterías desconocidas se conservan

`EditorialKind` tiene un caso `unknown`. Una clase de estantería nueva de Apple no rompe la página; la pantalla se la salta.

### El tipo de «Ver todo» va dentro del identificador

`Route.shelf(id:title:)` no cambia. El identificador lleva un prefijo que dice de dónde sale la lista: `home:`, `room:`, `artist:VISTA:ID`, `album:…`, `playlist:…`, `search:TEXTO`… (`ShelfSource.swift`).

- **Por qué:** la interfaz no necesita saber nada nuevo; una lista de «Ver todo» es una página más. Si todo son canciones se pinta como lista; si no, como rejilla.

### Radio junta tres peticiones

La página editorial, las emisoras escuchadas y la emisora personal se piden a la vez. Si fallan las dos de la cuenta, la página sale igual.

- **Decisión propia, no copiada:** la web de Apple no enseña la emisora personal en Radio. Aquí va la primera de una fila «Tus emisoras», delante de las escuchadas.

### Sin `ETag` en la revalidación de páginas

Se midió contra Apple dejando 75 segundos entre peticiones: el «no ha cambiado» tarda lo mismo que la respuesta entera (Novedades 0,6–1,2 s frente a 0,9 s; artista 0,23–0,30 s frente a 0,36–0,41 s). Los 25 ms de la investigación salían de la caché de 60 segundos de Apple, donde todo tarda 20 ms.

- **Por qué no:** solo ahorra bytes (35–50 KB), no tiempo, y complica la caché. El cliente ya sabe hacerlo si algún día compensa.

### Plazos de frescura

Novedades y artista, 1 hora; Radio, 10 minutos (cambia por los episodios y por lo recién escuchado); categorías de búsqueda, 24 horas; resultados de búsqueda, 15 minutos. Dentro del plazo no se toca la red.

- **Cómo deshacerlo:** son constantes en `Recipes.swift`.

### Búsqueda: solo los datos

`SearchSource` da sugerencias mientras se escribe (espera 80 ms y cancela la petición anterior), y los resultados se abren como una página más. Falta la interfaz: campo, lista de sugerencias y teclado.

## Mediciones

Decodificación en Release, mediana de 31 repeticiones, con respuestas reales completas:

| Respuesta | JSON | Decodificar |
| --- | --- | --- |
| Novedades | 218–281 KB | 3,8–4,1 ms |
| Radio | 190 KB | 3,1 ms |
| Categoría de búsqueda | 181 KB | 3,0 ms |
| Álbum con pie | 65 KB | 0,77 ms |
| Artista | 45 KB | 0,70 ms |
| Resultados de búsqueda | 30 KB | 0,52 ms |

Contra Apple, en vivo (tienda de España, sin token de la cuenta):

| Respuesta | Tiempo | JSON |
| --- | --- | --- |
| Novedades | 396 ms | 222 KB |
| Radio | 335 ms | 190 KB |
| Artista | 333 ms | 45 KB |
| Álbum con pie | 334 ms | 65 KB |
| Playlist / con 250 canciones | 193 / 437 ms | 24 / 175 KB |
| Sugerencias / resultados de búsqueda | 185 / 261 ms | 5 / 30 KB |

Primer fotograma desde la caché (Release: leer del disco, descomprimir, decodificar y traducir a lo que se pinta):

| Página | Mediana |
| --- | --- |
| Novedades | 4,1–4,5 ms |
| Radio | 3,5–3,8 ms |
| Artista | 0,8–0,9 ms |
| Álbum con pie | 0,9–1,1 ms |
| Resultados de búsqueda | 0,7–0,8 ms |

Dos mejoras que salieron de medir: los datos de idioma del sistema se cargan en segundo plano un segundo después de arrancar (la primera fecha costaba unos 7 ms), y las etiquetas HTML solo se quitan si las hay.

## Pruebas

97 pruebas en `MusicAPI` (50 de la fase 1 y 47 nuevas): decodificación de 23 respuestas reales de catálogo con valores concretos, dirección y clave de caché de cada petición, paginación con parámetros conservados, tolerancia a elementos desconocidos y respuesta 304.

Las respuestas de ejemplo que dependen de la cuenta («Ver todo» de Inicio, emisoras escuchadas, emisora personal) son **inventadas** con la misma forma: el repositorio no lleva datos personales. A las de Novedades y Radio se les quitaron las direcciones de vídeo con clave de acceso.

300 pruebas en total en esta rama, 48 nuevas de `AppCore`: contenido de cada página con valores concretos, lectura desde caché completa y parcial, paginación, estanterías desconocidas y artista de biblioteca resuelto a catálogo. Seis pruebas en vivo (`PRESTO_LIVE_TESTS=1`) comprueban el catálogo público contra Apple, sin cuenta.

Comprobado además con la app real y la cuenta, viendo capturas: Novedades, Radio (con la emisora personal y las escuchadas), categorías de búsqueda y una página de artista.

## Junto a las fases 2 y 3

La rama incorpora ya el reproductor y la biblioteca local. Lo que hubo que decidir al juntarlas:

- **Artista de la biblioteca:** la fase 3 enseña sus álbumes de la biblioteca (desde SQLite, al instante) y esta fase lo llevaba a su página del catálogo. Se queda lo primero: en la sección Biblioteca se espera ver lo que uno tiene. `ArtistRecipe` conserva el camino al catálogo para enlazarlo desde esa página. **Decisión fácil de cambiar:** es un `case` en `Recipes.recipe(for:)`.
- **Tarjetas de canción y de emisora:** no tienen página, así que pulsarlas las reproduce (`MediaCard.playsOnClick`). Una canción suelta suena ella sola, sin cola.

| Medición con las fases 1 a 4 juntas (30-12-2026, pantalla bloqueada) | Resultado |
| --- | --- |
| Arranque con caché, Inicio pintado | 461 ms |
| Primera visita a una sección | 82 ms |
| Sección ya visitada | 77 ms |
| Abrir un álbum | 87 ms |
| Memoria tras navegar | 45 MB |
| Pruebas | 595 en verde |

## Sin comprobar

- «Ver todo» de una fila de Inicio: solo con datos inventados.
- Reproducir de verdad una emisora o una tarjeta de canción: solo con el reproductor de mentira (hacerlo cambia el historial de escucha).
- La página de evento y la de vídeos musicales no han pasado por su receta.
- Otras tiendas distintas de España.

## Lo que le falta a la interfaz

1. Fila de canciones en columnas de tres o cuatro líneas.
2. Tarjeta destacada apaisada con su antetítulo, y tarjeta de emisora «en directo».
3. Vídeos en 16:9.
4. Esqueleto de lista para «Ver todo» de canciones.

## Interfaz de la búsqueda y cabecera de artista

Hecha en la rama `trabajo/fase-4-busqueda`.

### Decisiones y por qué

- **Todo pasa en la página Buscar.** El campo va arriba y debajo se ven las categorías, lo encontrado mientras se escribe o los resultados. El buscador vive en la ventana (`SearchModel`), así que al volver atrás está todo como se dejó.
- **Mientras se escribe, dos columnas** (hasta la fase 8, que añade el selector de ámbito: [fase-8-auditoria.md](fase-8-auditoria.md), apartado 15)**:** sugerencias a la izquierda y biblioteca a la derecha. Las sugerencias llegan después; en una sola columna empujarían lo que ya se ve.
- **Los resultados de la biblioteca se calculan en la propia pulsación** (SQLite, sin esperas). Las sugerencias las pide `LiveSearchSource`, que espera 80 ms y cancela la petición anterior; el modelo descarta además cualquier respuesta de un texto que ya no está.
- **Las canciones de la biblioteca encontradas son una página** (`library-search:TEXTO`, `LibraryPage`): sirve de cola al reproducir una y de «Ver todo», sin órdenes nuevas en `PageSource`. En el catálogo, la cola es la fila de canciones de los resultados.
- **Las filas de «mientras se escribe» se identifican por posición** y la vista está montada desde el principio: crear filas nuevas en cada letra costaba varias veces más que cambiarlas.
- **Foto del artista:** recortada por el servidor y con tope de 1.600 píxeles de ancho (a 2× pasaría de 7 MB decodificada). Sin foto, la página queda como antes.

### Mediciones (UIPreview, Release, pantalla bloqueada, con otra prueba corriendo a la vez)

| Qué | Antes | Después |
| --- | --- | --- |
| Memoria en reposo, en Inicio | 49 MB | 49 MB |
| Scroll, rejilla de 800 (mediana / p95) | 2,4–2,5 / 9,2–9,4 ms | 2,4–2,5 / 9,3 ms |
| Scroll, lista de 3.000 (mediana / p95) | 3,9 / 5,6 ms | 3,8 / 5,4–5,6 ms |
| Tecla → biblioteca pintada (mediana) | | 12–15 ms |
| La primera letra de una búsqueda | | 20–43 ms |
| Memoria: Buscar / escribiendo / resultados / artista | | 53 / 57 / 64 / 71 MB |

**La primera letra no cumple los 16 ms:** es la que crea las filas. Las siguientes, sí.

### Sin comprobar

- La app real con la cuenta: ni la búsqueda ni la foto del artista se han visto con datos de Apple.
- Teclado y ratón de verdad, el cristal y el modo claro (todo con eventos simulados y en oscuro).

### Comprobado en la app real (por el orquestador, tras fusionar)

- 628 pruebas en verde y la app compilada con Xcode (`Scripts/build.sh Release`).
- Capturas con datos de Apple, solo con peticiones de lectura y un término genérico: la página Buscar, los resultados de «beatles» (mejores resultados, artistas, canciones) y la página del artista con su foto y el nombre encima. Se ven como se espera.
- Medición con la búsqueda dentro (30-12-2026 04:10, pantalla bloqueada): arranque 437 ms, primera visita 84 ms, sección ya visitada 77 ms, abrir álbum 84 ms, 46 MB tras navegar. Sin regresión frente a la anterior (461 ms, 82, 77, 87, 45 MB).

**Sigue sin comprobar:** escribir en el campo con el teclado de verdad en la app real (solo en la interfaz de prueba), ⌘F desde el menú, el modo claro y el cristal. La primera letra de una búsqueda tarda entre 20 y 43 ms en pintarse en la interfaz de prueba, por encima del objetivo de 16 ms; las siguientes, entre 12 y 15.
