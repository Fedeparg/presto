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

## Pruebas

97 pruebas en `MusicAPI` (50 de la fase 1 y 47 nuevas): decodificación de 23 respuestas reales de catálogo con valores concretos, dirección y clave de caché de cada petición, paginación con parámetros conservados, tolerancia a elementos desconocidos y respuesta 304.

Las respuestas de ejemplo que dependen de la cuenta («Ver todo» de Inicio, emisoras escuchadas, emisora personal) son **inventadas** con la misma forma: el repositorio no lleva datos personales. A las de Novedades y Radio se les quitaron las direcciones de vídeo con clave de acceso.

## Sin comprobar

- Ninguna petición nueva se ha lanzado aún contra Apple desde este código: en curso.
- Si las páginas de catálogo funcionan sin el token de la cuenta.
- El 304 real.

## Pendiente

- Recetas y traducción a pantallas (en curso).
- Interfaz de búsqueda y cabecera de artista.
- Reproducir emisoras desde sus tarjetas.
