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

- **Dato curioso de la investigación:** MusicKit local devuelve 5.957 canciones y la API 3.031. Las 2.926 de diferencia no tienen fecha de añadido: están solo dentro de playlists, no en «Canciones».
- **Cómo deshacerlo:** la sincronización está detrás de un protocolo de red de un solo método y la lectura detrás de `LibraryStore`. Un proceso auxiliar que lea la biblioteca local y se cierre (medido: 0,5–4 s y 41–57 MB mientras vive) podría rellenar las mismas tablas.

## Decisiones y por qué

### El orden alfabético se calcula al guardar

Cada título, artista y álbum se guarda también como clave de orden: sin mayúsculas, sin acentos, sin signos, sin el artículo inicial («The Beatles» va en la B, «Los Planetas» en la P), con la ñ detrás de la n y los números por su valor.

- **Por qué:** ordenar pasa a ser recorrer un índice de SQLite, sin comparar textos al leer. Las 3.031 canciones ordenadas salen en 6 ms.

### Búsqueda con el índice de texto de SQLite (FTS5)

Cuatro índices (canciones, álbumes, artistas, playlists), por prefijo, sin distinguir acentos ni mayúsculas.

- **Medido:** 0,3–0,6 ms por búsqueda con 1, 3 u 8 letras.
- **Descartado:** el índice de prefijos precalculado tardaba lo mismo y subía el fichero de 3,6 a 4,5 MB.

### Carátulas compartidas

Las 3.031 canciones usan unas 800 carátulas distintas; se guardan una vez en su tabla.

### Sincronización

- **Lectura inicial:** páginas de 100 (con 101 Apple responde con error), cuatro peticiones a la vez, guardando cada página al llegar para que la pantalla se vaya llenando. Unas 125 peticiones.
- **Reanudable:** el punto por el que va cada lista se guarda en la misma transacción que los datos.
- **Comprobar cambios:** una petición por lista pidiendo solo lo más reciente; se compara el total y el primer identificador. Sin cambios son 4 peticiones.
- **Borrados con cuidado:** solo se borra con un listado completo y coherente. Un error a mitad no borra nada.
- **No se usa el «no ha cambiado» (304) de Apple:** la investigación vio que la primera petición condicional de cada proceso responde como si hubiera cambiado.
- **Cambio de cuenta:** la biblioteca guardada lleva un identificador de cuenta; si cambia, se vacía.

## Mediciones

Release, fichero real en disco, biblioteca inventada del tamaño de la real (3.031 canciones, 780 álbumes, 426 artistas, 30 playlists con 6.715 pistas):

| Lectura | Mediana | Antes (decodificar la respuesta guardada) |
| --- | --- | --- |
| Primeras 100 canciones | 0,30 ms | |
| Las 3.031 canciones por título | 6,4 ms | 65 ms |
| 780 álbumes | 2,5 ms | 32–34 ms |
| 426 artistas | 0,25 ms | 93–112 ms |
| Pistas de un álbum | 0,02 ms | 1,5–2,5 ms |
| Playlist de 500 canciones | 1,7 ms | |
| Barra lateral | 0,14 ms | |
| Buscar (1, 3 y 8 letras) | 0,34 / 0,47 / 0,55 ms | |

| Escritura y tamaño | |
| --- | --- |
| Guardar una página de 100 canciones nuevas | 10 ms |
| Guardar toda la lectura inicial (sin contar la red) | 0,6 s |
| Fichero de la base de datos | 3,6 MB |
| Las 3.031 canciones en memoria | 2,4 MB |

Con 2,4 MB no compensa leer por ventanas: se pintan las 100 primeras y el resto se lee fuera del hilo principal.

## Pruebas

88 pruebas nuevas (293 en la rama): cada consulta y cada orden con acentos, mayúsculas, artículos, duplicados y campos vacíos; búsqueda; escritura por lotes; cambio de cuenta; migración desde la versión anterior. La sincronización se prueba contra un Apple Music de mentira del tamaño real: lectura inicial, lectura interrumpida y reanudada, altas, bajas, playlist modificada, errores a mitad, cancelación y dos sincronizaciones a la vez.

## Sin comprobar

- **Nada se ha probado aún contra la API real ni dentro de la app:** en curso.
- Que la fecha de modificación de una playlist cambie al editar sus canciones. De eso depende detectar en segundo plano las playlists modificadas, y comprobarlo exige modificar la biblioteca.
- La detección de altas y bajas con cambios de verdad en la cuenta.
- Un título corregido por Apple solo se ve con una sincronización completa.

## Pendiente

- Que las pantallas de biblioteca lean de SQLite y arrancar la sincronización con la app (en curso).
