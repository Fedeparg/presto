# Fase 3: biblioteca local

Rama: `fase-3-biblioteca`. Empezada el 30-12-2026.

## Objetivo

Que la biblioteca (álbumes, canciones, artistas, playlists) se abra al instante y funcione sin esperar a Apple: guardada en SQLite, sincronizada en segundo plano, con búsqueda mientras se escribe.

## De dónde se saca la biblioteca: tres vías medidas

Se midieron las tres formas de leer la biblioteca, con Música cerrada y solo lectura:

| | API web de Apple Music | MusicKit local (`MusicLibraryRequest`) | `ITLibrary` |
| --- | --- | --- | --- |
| Lectura completa | 16,6 s y 45 peticiones (más 11 s y 79 peticiones para las pistas de las playlists) | 1,1–1,5 s | 0,5–0,7 s |
| Memoria que añade a la app | 8 MB | **35 MB que no se liberan** (copia de la biblioteca dentro del proceso) | 19–33 MB |
| Identificadores para reproducir y enlazar | todos | faltan los de álbum y playlist | ninguno |
| Carátulas | dirección web | dirección interna `musicKit://` | bytes |

**Decisión: la API web, guardada en SQLite.** Las vías locales son mucho más rápidas, pero no caben en el tope de memoria (la app tiene unos 60 MB para todo) y les faltan identificadores. La lentitud de la API se paga una sola vez, en segundo plano; después todo se lee del disco.

- **Dato curioso de la investigación:** MusicKit local devuelve casi el doble de canciones que la API. Las de diferencia no tienen fecha de añadido: están solo dentro de playlists, no en «Canciones».
- **Cómo deshacerlo:** la sincronización está detrás de un protocolo de red de un solo método y la lectura detrás de `LibraryStore`. Un proceso auxiliar que lea la biblioteca local y se cierre (medido: 0,5–4 s y 41–57 MB mientras vive) podría rellenar las mismas tablas.

## Decisiones y por qué

### El orden alfabético se calcula al guardar

Cada título, artista y álbum se guarda también como clave de orden: sin mayúsculas, sin acentos, sin signos, sin el artículo inicial («The Beatles» va en la B, «Los Planetas» en la P), con la ñ detrás de la n y los números por su valor.

- **Por qué:** ordenar pasa a ser recorrer un índice de SQLite, sin comparar textos al leer. Unas 3.000 canciones ordenadas salen en 6 ms.

### Búsqueda con el índice de texto de SQLite (FTS5)

Cuatro índices (canciones, álbumes, artistas, playlists), por prefijo, sin distinguir acentos ni mayúsculas.

- **Medido:** 0,3–0,6 ms por búsqueda con 1, 3 u 8 letras.
- **Descartado:** el índice de prefijos precalculado tardaba lo mismo y subía el fichero de 3,6 a 4,5 MB.

### Carátulas compartidas

Unas 3.000 canciones usan unas 800 carátulas distintas; se guardan una vez en su tabla.

### Sincronización

- **Lectura inicial:** páginas de 100 (con 101 Apple responde con error), cuatro peticiones a la vez, guardando cada página al llegar para que la pantalla se vaya llenando. Unas 125 peticiones.
- **Reanudable:** el punto por el que va cada lista se guarda en la misma transacción que los datos.
- **Comprobar cambios:** una petición por lista pidiendo solo lo más reciente; se compara el total y el primer identificador. Sin cambios son 4 peticiones.
- **Borrados con cuidado:** solo se borra con un listado completo y coherente. Un error a mitad no borra nada.
- **No se usa el «no ha cambiado» (304) de Apple:** la investigación vio que la primera petición condicional de cada proceso responde como si hubiera cambiado.
- **Cambio de cuenta:** la biblioteca guardada lleva un identificador de cuenta; si cambia, se vacía.

## Mediciones

Release, fichero real en disco, biblioteca inventada del tamaño de la real (unas 3.000 canciones, 800 álbumes, 400 artistas y varias decenas de playlists con miles de pistas):

| Lectura | Mediana | Antes (decodificar la respuesta guardada) |
| --- | --- | --- |
| Primeras 100 canciones | 0,30 ms | |
| Las canciones (unas 3.000) por título | 6,4 ms | 65 ms |
| Los álbumes (unos 800) | 2,5 ms | 32–34 ms |
| Los artistas (unos 400) | 0,25 ms | 93–112 ms |
| Pistas de un álbum | 0,02 ms | 1,5–2,5 ms |
| Playlist de 500 canciones | 1,7 ms | |
| Barra lateral | 0,14 ms | |
| Buscar (1, 3 y 8 letras) | 0,34 / 0,47 / 0,55 ms | |

| Escritura y tamaño | |
| --- | --- |
| Guardar una página de 100 canciones nuevas | 10 ms |
| Guardar toda la lectura inicial (sin contar la red) | 0,6 s |
| Fichero de la base de datos | 3,6 MB |
| Las canciones (unas 3.000) en memoria | 2,4 MB |

Con 2,4 MB no compensa leer por ventanas: se pintan las 100 primeras y el resto se lee fuera del hilo principal.

## Dentro de la app y contra la cuenta real

### Cómo funciona

- **Arranque:** la sincronización empieza después de pintar el primer contenido (o a los 30 s si no llega). Se repite cada 5 minutos y se cancela al salir.
- **Primer fotograma de cada pantalla:** lectura síncrona de SQLite. Álbumes y Canciones pintan las 100 primeras filas y el resto se lee fuera del hilo principal.
- **Primer arranque, con la base vacía:** cada pantalla sale de la API, como en la fase 1, hasta que su lista está completa; entonces cambia a SQLite. No se enseñan listas a medias porque, en orden alfabético, irían saltando.
- **Playlist:** se pinta la guardada y se comprueba en segundo plano, como mucho cada 30 s.
- **Cuenta:** `/v1/me/account` no trae ningún identificador. Se usa el de la emisora personal (viene en las recomendaciones) y solo se guarda su SHA-256. Si la cuenta es otra, se vacían la biblioteca y las respuestas guardadas de `/v1/me/`.

### Mediciones con la app real (Release, pantalla bloqueada)

| Sincronización | Resultado |
| --- | --- |
| Lectura inicial | 35–37 s, 125 peticiones |
| Comprobación sin cambios | 2,6–2,9 s, 4 peticiones |
| Reanudar tras matar la app a mitad | continúa donde iba y acaba con los totales correctos |
| Contenido leído | Todos los álbumes, canciones, artistas, playlists y pistas de playlist: coincide con el total que da la API |

| Lectura en el hilo principal al abrir | Caché de respuestas (fase 1) | SQLite |
| --- | --- | --- |
| Añadido recientemente | 9,7 ms | 4,3–6,0 ms |
| Álbumes | 28 ms | 3,5–4,0 ms |
| Canciones | 81 ms | 3,8–4,1 ms |
| Artistas | 110 ms | 1,4–2,2 ms |
| Álbum | 3,3 ms | 1,7–2,6 ms |

| Navegación (medición final, con la dieta de memoria de la fase 1) | Fase 1 | Fase 3 |
| --- | --- | --- |
| Primera visita a una sección | 109 ms | 84 ms |
| Sección ya visitada | 71 ms | 75 ms |
| Abrir un álbum | 77 ms | 89 ms |
| Memoria tras navegar | 45 MB | 44 MB |
| Memoria tras navegar, con la lectura inicial recién hecha | no aplica | 45 MB |

**La lectura ya no es el problema.** Leer cuesta de 2 a 8 ms y pintar el resto hasta los 75–90 ms. Bajar «sección ya visitada» de 50 ms es trabajo de pintado (fase 6), no de datos. La diferencia en «abrir un álbum» entra en el ruido de esta noche (mínimo 31 ms, máximo 96 en las tandas del agente).

### Lo que la API real no hacía como se suponía

- **Artistas:** `include=catalog` arrastraba todos sus álbumes. Con `omit[resource:artists]=relationships` la petición baja de 282 KB y 955 ms a 71 KB y 421 ms.
- **Playlists:** quién las firma solo viene del catálogo; se pide junto con las pistas.
- **Álbumes:** las reseñas (las tiene uno de cada cinco) y algunas fechas también vienen solo del catálogo.
- **Canciones de playlist que no están en la biblioteca:** llevan `a.` más su número de catálogo (más de la mitad de las canciones distintas de las playlists), con `isLibrary` puesto en sus parámetros de reproducción. Comprobado con una consulta de formas y recuentos sobre una base recién sincronizada. El reproductor las habría pedido al catálogo como `a.123`, que no existe: ahora `PlayableMapper` las pide por su número (el camino ya probado de las canciones de catálogo) y la fila se sigue marcando como «sonando». **Sin probar con sonido real:** reproducir una de esas canciones cambiaría el historial de escucha.

### Cambios visibles frente a la fase 1

- **Orden alfabético:** la API no ignora «The» y SQLite sí. Afecta a varias decenas de álbumes, más de cien canciones y algunos artistas. Es la decisión tomada arriba, pero la lista se reordena una vez, al pasar de API a SQLite en el primer arranque. **Pendiente de que lo valide el usuario.**
- **Álbumes:** ahora salen la marca «E» y el fondo teñido.
- **Algún álbum** no tiene canciones bajo su identificador y sigue saliendo de la API.

### Cómo deshacerlo

`LibraryRouteLoader` decide si una pantalla sale de SQLite. Sin él, todo vuelve a salir de la caché de respuestas como en la fase 1; los commits de `AppCore` de esta fase se pueden revertir sin tocar `Store` ni `LibrarySync`.

## Pruebas

88 pruebas nuevas (293 en la rama): cada consulta y cada orden con acentos, mayúsculas, artículos, duplicados y campos vacíos; búsqueda; escritura por lotes; cambio de cuenta; migración desde la versión anterior. La sincronización se prueba contra un Apple Music de mentira del tamaño real: lectura inicial, lectura interrumpida y reanudada, altas, bajas, playlist modificada, errores a mitad, cancelación y dos sincronizaciones a la vez.

Con la integración en la app son 322 en la rama: 82 en `AppCore`, 45 en `LibrarySync` (con un Apple Music de mentira compartido entre los dos) y 91 en `Store`.

## Sin comprobar

Todo lo siguiente tiene pruebas con el Apple Music de mentira, pero no se ha visto contra la cuenta real:

- Altas, bajas y playlists editadas: exigen modificar la biblioteca, y eso necesita permiso del usuario.
- Que la fecha de modificación de una playlist cambie al editar sus canciones (de eso depende detectarlas en segundo plano).
- Cambio de cuenta. Además, si una cuenta no tiene emisora personal, el cambio no se detectaría.
- Carpetas de playlists y playlists vacías (la cuenta no tiene).
- Arranque sin red con la app real.
- Salida normal de la app a mitad de la lectura inicial (solo se probó matándola).
- El orden de la barra lateral coincide con el de la API; no se ha comparado con Música.
- Un título corregido por Apple solo se ve con una sincronización completa.

## Pendiente

- Vista de resultados para la búsqueda en la biblioteca: `LivePageSource.searchLibrary` ya devuelve canciones, álbumes, artistas y playlists; falta la interfaz (se hace con la búsqueda del catálogo, fase 4).
- El esquema se cambió editando la migración `v2-library`, que no está publicada. Una base creada con la versión anterior de esa migración hay que borrarla.
- En el primer arranque, durante la lectura inicial, se vio un pico de 114 MB (sin música sonando). Falta medirlo con la dieta de memoria.
