# Fase 10 — Inicio trae lo mismo que Música (los datos)

Rama `trabajo/fase-10-portada-datos`, sobre `2614b9e`. Aquí está qué se pide y qué llega a cada tarjeta. Cómo se dibuja la tarjeta grande es de `trabajo/fase-10-tarjetas`.

## 1. Qué pasaba

Presto pedía `GET /v1/me/recommendations` sin más. Apple contesta entonces una portada antigua: 17 filas que empiezan por «Playlists Made for You». La app de Apple pide la misma ruta con `name=listen-now`, `platform` y `timezone`, y recibe 24, empezando por «Top Picks for You». Los tres hacen falta: sin `platform`, o con un valor que no conoce, contesta 400.

La petición completa está en `APIRequest.home` y explicada en [`API-SIN-DOCUMENTAR.md`](../API-SIN-DOCUMENTAR.md#la-portada). Sale de leer el cliente web de Apple y de probar parámetros uno a uno, solo con GET (`Scripts/api-probe.sh --lecturas`). No se ha mirado el tráfico de la app Música: que ella pida lo mismo se deduce de que sus tres primeras filas coinciden.

## 2. Filas, en el orden de Apple

Leído el 31-12-2026 con la cuenta del dueño. Las filas cambian con las horas y con lo que se escucha. «Vista en Música»: comparada con una captura de la app de Apple; de lo que queda más abajo no hay captura, y el orden es el de la respuesta, que es el que usa su cliente web.

| # | Fila | Antes | Ahora | Vista en Música |
| --- | --- | --- | --- | --- |
| 1 | Top Picks for You: emisoras, estados de ánimo, estrenos, directos | No | Sí, grandes, con su motivo | Sí, primera |
| 2 | Recently Played, con «Ver todo» | Sí | Sí | Sí, segunda |
| 3 | New Releases for You, con «Ver todo» | Sí | Sí | Sí, tercera |
| 4 | Concerts | No | Solo con una ciudad o la ubicación ([fase-10-conciertos.md](fase-10-conciertos.md)) | Sin captura |
| 5 | Back in Rotation | No | Sí | Sin captura |
| 6, 8, 12, 14, 15, 17, 19, 20, 22 | Géneros, novedades de un género y décadas | Sí, en otro orden | Sí | Sin captura |
| 7 | Stations for You | Sí | Sí | Sin captura |
| 9 | Find Your Mood: siete emisoras por estado de ánimo | No | Sí | Sin captura |
| 10 | Playlists Made for You | Sí, primera | Sí, grandes, con sus artistas | La tarjeta sí; su posición no |
| 11 | Exclusive DJ Mix: una sola tarjeta, con su imagen vertical | No | Sí | Sin captura |
| 13, 16, 21 | More Like … | Una | Sí | Sin captura |
| 18 | … Fans Like | Sí | Sí | Sin captura |
| 23 | Favourite Artists: emisoras, con «Ver todo» | No | Sí | Sin captura |
| 24 | Replay: Your Top Music | No | Sí, siete playlists; su enlace a la web, no | Sin captura |

La portada antigua traía además dos filas «More from <artista>» que en la nueva no vienen. «Ver todo» de las tres filas que lo tienen contesta con los identificadores nuevos.

El contenido de «Top Picks» y su orden interno varían entre dos peticiones separadas por minutos: en las capturas de las 21:38 y las 22:55 salía un mix personal que a las 23:00 ya no venía.

## 3. Qué dice cada tarjeta

Todo sale de la respuesta. No se compara ningún nombre.

| Qué | De dónde | Regla |
| --- | --- | --- |
| Antetítulo («Made for You», «New Release», «Mood for You»…) | `meta.reason.stringForDisplay` de cada elemento | Solo si la fila lleva `explanation` en `display.decorations`. «Top Picks» lo lleva; «Playlists Made for You» y Replay, no. Antes Presto lo suponía por el tipo |
| Si se escribe el título | `playlistType` e `isChart` | No se escribe en `personal-mix`, `replay` ni en listas de éxitos: van los artistas (`artistNames`). Es la regla del cliente web y coincide con las dos capturas |
| Subtítulo | Notas cortas; si no, curador, artista o proveedor | |
| Imagen vertical | `plainEditorialCard`, `superHeroTall` | La tarjeta que nombra `meta.editorialCard`. Si esa no viene, la primera que haya |
| Título de la fila de un solo elemento | `tagline` de su tarjeta editorial | Esa fila llega sin título |
| En directo | `meta.inflectionPoints`; si no, `airTime` | Solo con `supportsAirTimeUpdates`. Se mira al dibujar, no al recibir |

En `MediaCard` hay dos campos nuevos, los dos con valor por defecto:

- `showsTitle` (`true`). `title` lleva siempre el nombre, para VoiceOver y la ayuda.
- `airing` (`nil`): cuándo se emite. `isLive(at:)` dice si es ahora, para la chapa, e `isOffAir(at:)` si no lo es. Fuera de su hora la tarjeta no sale ni se puede poner.

El **color del antetítulo** no viene en los datos. Medido en las capturas, el punto más claro es amarillento (255, 255, 194) sobre una imagen naranja y gris (182, 166, 167) sobre una casi negra. Eso cuadra con un texto secundario con vibrancia, que toma el color de lo que tiene debajo. Es una deducción: propuesta, usar el estilo secundario del sistema sobre material y no un color calculado.

En «Recently Played», una emisora sin subtítulo dice ahora «Emisora»: con el nombre de un artista debajo de la foto no se distinguía de él.

## 4. Lo que no sale, y por qué

| Qué | Por qué |
| --- | --- |
| **Conciertos** | Sin ubicación, la fila trae solo un enlace a la web para elegirla. **Ya salen**, con una ciudad o la ubicación: [fase-10-conciertos.md](fase-10-conciertos.md) |
| **El directo de vídeo** | La primera tarjeta de «Top Picks» era una emisión de vídeo (`mediaKind: video`). El motor pone emisoras de audio y no consta que pueda con ella: ofrecerla sería un botón que falla |
| **Los directos, si el Mac tiene mal la hora** | Se enseñan y se dejan poner según la hora del Mac: con ella mal puesta salen a destiempo |
| **Lo que no llevaría a ningún sitio** | Enlaces sin nombre, videoclips que no se pueden ver o subidos por el artista, emisoras sin parámetros para sonar |
| **La tarjeta «Replay» del año** | Abre `replay.music.apple.com` en el navegador. Las playlists de Replay sí salen |
| **Mixes con amigos** | No ha llegado ninguno, y no se pide `with=friendsMix`: la forma de esa respuesta no se ha visto |
| **Álbumes de la biblioteca en «Recently Played»** | La app pide `with=library`. Aquí llegan los mismos discos como álbumes de catálogo, igual que antes, y pesa menos |

Un enlace editorial que lleve a una sala, una multisala, una página o las listas sí se pinta y se abre con la página que ya existía.

## 5. Arranque

Cinco lecturas de cada una, alternadas, con la misma app y la misma red:

| | Antes | Ahora |
| --- | --- | --- |
| Filas en la respuesta | 17 | 24 |
| Comprimida | 68,4 KB | 52,0 KB |
| Abierta | 280 KB | 233 KB |
| Tiempo, mediana (de menor a mayor) | 477 ms (404–512) | 462 ms (422–499) |
| Decodificar, la mejor de 15 (compilación de depuración) | 3,9 ms | 4,1 ms |
| Convertir en tarjetas, la mejor de 15 (depuración) | 0,3 ms | 0,4 ms |

Con cinco lecturas, la diferencia de tiempo de red no significa nada: vale como «no empeora». Pesa menos porque se piden solo los campos que se pintan. La reseña de cada álbum era lo que más ocupaba y Inicio no la usa.

- **La caché de antes se sigue abriendo.** La petición nueva tiene otra clave, y sin más la primera vez tras actualizar saldría vacía. `PageRecipe.former` dice cómo se pedía antes: si no hay nada con la nueva, se pinta lo guardado con la vieja y se pide lo nuevo, aunque lo viejo sea reciente. Sin motivos ni artistas, esas tarjetas enseñan su nombre como hasta ahora.
- **El desfase horario no cuenta en la clave de caché** (`RawRequest`). Con el cambio de hora o en un viaje, Inicio habría salido en blanco. Se mira cada vez que se pide, y lo que la 0.1 guardó de «Ver todo» con el desfase en la clave se sigue encontrando.
- **Si Apple rechaza la petición nueva** (un 4xx que no sea de sesión ni de límite), se hace la de la 0.1 en vez de enseñar el error: esos parámetros no están documentados.

## 6. Pruebas

El ejemplo `me-home.json` es inventado, con la forma de la respuesta real. Se prueba la petición exacta, la lectura, qué filas y tarjetas salen, el motivo, el título oculto, el directo antes, durante y después, la imagen vertical, que lo guardado por una versión anterior se pinta y se sustituye, y que la zona horaria no cambia la clave.

`swift test` entero: 2.293 pruebas en verde **con los dos archivos de prueba de `c8e303e`** puestos encima. Ese commit está en `main` y no en esta rama. Sin él fallan aquí dos pruebas que ya fallaban en la base: la del informe de la cola, siempre, y la de la línea de tiempo del vídeo, a veces. En la primera pasada falló además una de carátulas animadas («Avanza, vuelve a empezar…»), con el Mac muy cargado; no ha vuelto a fallar en las dos siguientes.

En la app real, con la cuenta y una carpeta de datos vacía, Inicio abre con «Top Picks for You», «Recently Played» y «New Releases for You», con sus motivos y sus imágenes verticales.

## 7. Sin comprobar

- **Que suene** algo de lo nuevo: las emisoras de estado de ánimo y el mix exclusivo. No se ha reproducido nada.
- **De la cuarta fila de Música hacia abajo**: no hay capturas para comparar.
- En la app real, de la cuarta fila hacia abajo: se ha comprobado con la respuesta real pasada por el mismo código, no en pantalla.
- **La actualización desde la 0.1 con su caché de verdad**: solo en una prueba con datos inventados.
- **El tiempo hasta el primer pintado** no se ha medido con la app abierta. Lo medido es la red, la lectura y la conversión.
- Otra cuenta, otra tienda u otro idioma.
