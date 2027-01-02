# Llamadas de Apple Music comprobadas con una cuenta

Lo que contesta Apple a las llamadas que hacen falta para fijar, ordenar playlists en carpetas, sugerir menos,
quitar un vídeo, crear una emisora y ver los créditos. Unas no están documentadas y otras lo están a medias.

Comprobado el 31-12-2026 con una cuenta real (tienda española) y `Scripts/api-probe.sh`, que está en
`AppCore/Measure/APIProbe.swift`. Base: `https://amp-api.music.apple.com`, con los tokens que ya usa Presto.
Puede cambiar sin aviso: si algo deja de ir, se repite la sonda.

- **«Tarda»**: de enviar la petición a tener la respuesta.
- **«Se ve»**: desde la respuesta hasta que una lectura enseña el cambio. Se leía cada medio segundo.
- **DOC**: documentada por Apple. **No doc.**: no documentada.

## Funciona

| Para | Llamada | Cuerpo | Responde | Tarda | Se ve | |
| --- | --- | --- | --- | --- | --- | --- |
| Emisora de una canción | `GET /v1/catalog/{sf}/songs/{id}/station` | | 200, una emisora | 0,2 s | | DOC |
| Emisora de un artista | `GET /v1/catalog/{sf}/artists/{id}/station` | | 200, una emisora | 0,2 s | | DOC |
| Emisora por su id construido | `GET /v1/catalog/{sf}/stations/ra.{id de la canción o del artista}` | | 200 | 0,2 s | | No doc. |
| Artistas de unas canciones | `GET /v1/catalog/{sf}/songs?ids={ids}&include=artists` | | 200 | 0,2 s | | DOC |
| Parecidos y más escuchadas de varios artistas | `GET /v1/catalog/{sf}/artists?ids={ids}&views=similar-artists,top-songs` | | 200 | 0,2–0,3 s | | DOC |
| Créditos | `GET /v1/catalog/{sf}/songs/{id}/credits` | | 200, grupos | 0,2 s | | No doc. |
| Créditos junto a la canción | `GET /v1/catalog/{sf}/songs/{id}?include=credits` | | 200 | 0,2 s | | No doc. |
| Sugerir menos | `PUT /v1/me/ratings/songs/{id}`, también `albums` y `playlists` | `{"type":"rating","attributes":{"value":-1}}` | 200, con la valoración | 0,2 s | 0,2 s | DOC |
| Deshacerlo | `DELETE /v1/me/ratings/songs/{id}`, y lo mismo | | 204 | 0,2 s | 0,2 s | DOC |
| Leer la valoración | `GET /v1/me/ratings/songs?ids={id}` | | 200; sin valoración, `data` vacío | 0,2 s | | DOC |
| Añadir un vídeo | `POST /v1/me/library?ids[music-videos]={id}&representation=ids` | | 200, con su `i.…` | 0,7 s | 0,6 s | DOC |
| Quitar un vídeo | `DELETE /v1/me/library/music-videos/{i.…}` | | 204 | 0,4 s | 0,3 s | No doc. |
| Crear una carpeta | `POST /v1/me/library/playlist-folders` | `{"attributes":{"name":"…"}}` | 201, la carpeta | 0,4 s | 4–6 s | DOC |
| Crear una carpeta dentro de otra | la misma | lo anterior y `"relationships":{"parent":{"data":[{"id":"p.…","type":"library-playlist-folders"}]}}` | 201 | 0,8 s | 4 s | DOC |
| Crear una playlist dentro de una carpeta | `POST /v1/me/library/playlists` | igual, con `parent` | 201, la playlist | 0,4 s | 5 s | DOC |
| Mover una playlist a una carpeta | `PUT /v1/me/library/playlists/{id}/parent` | `{"data":[{"id":"p.…","type":"library-playlist-folders"}]}` | 204 | 0,3 s | 5–7 s | No doc. |
| Mover una carpeta a otra | `PUT /v1/me/library/playlist-folders/{id}/parent` | igual | 204 | 0,4–1,6 s | 2–17 s | No doc. |
| Sacar a la raíz | las dos anteriores | con el id `p.playlistsroot` | 204 | 0,3–1,6 s | 2–8 s | No doc. |
| En qué carpeta está | `GET /v1/me/library/playlists/{id}/parent` | | 200; en la raíz, una carpeta sin nombre | 0,5 s | | No doc. |
| Cambiar el nombre de una carpeta | `PATCH /v1/me/library/playlist-folders/{id}` | `{"attributes":{"name":"…"}}` | 204 | 0,3 s | 0,3 s | No doc. |
| Borrar una carpeta vacía | `DELETE /v1/me/library/playlist-folders/{id}` | | 204 | 0,3 s | 3–5 s | No doc. |
| Leer los fijados con su sitio | `GET /v1/me/library/pins?limit=25&meta=libraryPin` | | 200 | 0,7 s | | No doc. |
| Fijar | `POST /v1/me/library/pins/{id de biblioteca}` | | 202 | 0,3 s | 0,8–1 s | No doc. |
| Llevar un fijado al principio | `POST /v1/me/library/pins/{id}?after=top` | | 202 | 0,3 s | 0,7–1 s | No doc. |
| Ponerlo detrás de otro | `POST /v1/me/library/pins/{id}?after={positionUUID del otro}` | | 202 | 0,4 s | 0,7–0,9 s | No doc. |
| Desfijar | `DELETE /v1/me/library/pins/{id}` | | 204 | 0,3 s | 0,7 s | No doc. |

### How popular each song of an album is

`meta[albums:tracks]=popularity` on `GET /v1/catalog/{sf}/albums/{id}`, undocumented. Tried on 2027-01-02 with public
albums and no user token.

- It arrives in each track, next to its attributes: `relationships.tracks.data[].meta.popularity`, for songs and music
  videos. About 40 bytes per track before compression; no difference in time.
- From 0 to 1, relative to the album: the most played one has 1. In the nine albums looked at, 1 to 5 songs passed 0.7.
- **Apple marks what is above 0.7** (strictly), and only in albums. Both the parameter and the limit are in the code of
  music.apple.com, whose playlists ask for `contributors` in that place instead.
- `/albums/{id}/tracks`, where a long album continues, needs the same parameter again. There, `meta=popularity` and
  `meta[songs]=popularity` are accepted and bring nothing.
- It does not arrive with `meta[playlists:tracks]` in a playlist, `meta[artists:top-songs]` or `meta[songs]` in an
  artist, nor `meta` or `meta[songs]` in a song or in an artist's top songs: 200, without the value.
- Alone, `/albums/{id}/tracks?fields[songs]=name&fields[music-videos]=name&omit[resource]=autos&limit=300` with the
  parameter: about 160 bytes per song before compression and 0.16 to 0.36 s. `limit=300` is accepted; the longest album
  tried, of 184 tracks, came whole.
- Not tried: the library routes (`/v1/me/library/albums/{id}`), which need the user's account.

## No funciona

| Llamada | Responde |
| --- | --- |
| `POST …/pins/{id}?after={id del otro fijado}` | 500, código `50001`, «append pin failed: Missing location reference». Hay que mandar su `positionUUID` |
| `DELETE /v1/me/library/{playlists, playlist-folders, music-videos}/{id que no existe}` | 500, código `50001`, «Unable to delete from library». No es un 404 |
| `GET /v1/catalog/{sf}/stations/{id}/tracks` | 400, código `40008`, «Invalid Path Value» |
| `DELETE /v1/me/library/artists/{id}` | 400, código `40008`, «Delete from library not allowed for resource type 'library-artists'» |

## Lo que hay que saber

**Canciones parecidas a las que suenan** (probado el 1-1-2027 con artistas públicos). Es con lo que sigue la reproducción
automática, en tres lecturas: quién firma las últimas canciones de la cola, sus artistas parecidos y sus más escuchadas, y las
más escuchadas de esos parecidos. Todo es del catálogo: no lleva nada de la cuenta, no cuenta como escuchar y no cambia nada.
- `views` vale también al pedir varios artistas de una vez con `ids`.
- `similar-artists` trae 10 y admite más con `limit[similar-artists]` (pidiendo 25 llegaron 20).
- `top-songs` trae 10 y admite más con `limit[top-songs]`. Ocho artistas con 20 canciones cada uno son 14 kB comprimidos.

**Las canciones de una emisora no se pueden leer sin más.** `GET /v1/catalog/{sf}/stations/{id}/tracks` contesta 400, código
`40008`, «Invalid Path Value». Hay indicios de un `POST /v1/me/stations/next-tracks/{id}`, que **no se ha llamado y no se
usa**: es un POST sobre la cuenta, sin documentar, y no hay forma de saber de antemano si cuenta como escuchar, si cambia las
recomendaciones o si deja la emisora entre lo reciente.

**Emisoras.** El id es siempre `ra.` y el id de la canción o del artista (seis de seis), y no hace falta el token de
usuario. Traen `playParams.stationHash` y `kind` vale `songSeeded` o `artistSeeded`. Pedirla no deja rastro en la
biblioteca.

**Créditos.** `data[]` son tres grupos (`role-categories`) con `kind` (`performer`, `composer-and-lyrics`,
`production-and-engineering`) y `title`. Las personas están en `relationships.credit-artists.data[]`, con `name`,
`roleNames[]` y, a veces, `artwork`. El título ya viene traducido según `l=` y en mayúsculas. **No hace falta el token de
usuario**: contesta lo mismo con él y sin él, al contrario que la letra. Las 150 canciones preguntadas tenían créditos.

**Sugerir menos.** Igual en canciones, álbumes y playlists del catálogo (probado el 1-1-2027): no los mete en la
biblioteca, y de uno en uno y sin valoración, `GET …/ratings/{clase}/{id}` contesta 404.

**Vídeos.** Mientras estuvo, en la cuenta solo cambió la lista de vídeos: ni canciones, ni álbumes, ni artistas. Era un
vídeo sin álbum y de artistas que ya estaban. Al quitarlo, su `i.…` pasa a contestar 404.

**Carpetas.**
- Una carpeta vacía contesta **404** (código `40403`, «No related resources») a `…/children`, no una lista vacía.
- Apple dice `canEdit: false` en las carpetas, pero deja cambiarles el nombre. No sirve para decidir si se ofrece.
- Los cambios de sitio tardan segundos en verse en `…/children`. La pantalla no puede esperar: hay que aplicarlos en
  local y protegerlos de una sincronización que aún no los sepa, como ya se hace con las playlists.
- Borrar la carpeta vacía no toca las playlists que habían salido de ella.

**Lo borrado sigue contestando.** Al pedir por su id una playlist o una carpeta borradas, Apple contesta 200 sin `name` y
con `canEdit` y `canDelete` en `false`, incluso por la ruta del otro tipo. No sale en ninguna lista. Para saber si algo
existe hay que mirar la lista o que tenga nombre, no el código de la respuesta.

**Fijados.**
- Las escrituras contestan **202** y sin cuerpo: hay que volver a pedir la lista.
- Lo recién fijado entra **al final**.
- Sin `meta=libraryPin` no llegan ni `positionUUID` ni `action`. En la cuenta usada, `action` es `drillIn` en todos.
- Al fijar, mover y desfijar uno, los demás conservan su orden, su `positionUUID` y su `action`.

**Borrar algo que ya no está** (otro dispositivo se adelantó) da un 500, el mismo código que un fallo de Apple. Antes de
deshacer el cambio en pantalla conviene mirar si sigue en la lista.

## Sin probar

| Qué | Por qué |
| --- | --- |
| Fijar cuando ya hay 6 | La cuenta usada no estaba llena. Llenarla para ver el rechazo ponía en riesgo los fijados de su dueño. El cliente web espera el código `40000` |
| Fijar álbumes, canciones, artistas y vídeos | Solo se ha fijado una playlist de prueba |
| `PATCH …/pins/{id}?action=play\|shuffle` | Presto ignora esa acción |
| Borrar algo que está fijado | Podía dejar un fijado sin dueño |
| Borrar una carpeta con playlists dentro | Según Apple, en Música se borran también. Presto debería vaciarla antes |
| «Sugerir menos» sobre un favorito | Solo se ha probado en lo que no tenía valoración |
| Quitar un vídeo con álbum, o el único de su artista | Quitar lo último de un álbum puede dejarlo vacío en la lista (`fases/fase-5-letras.md`) |
| Qué contesta una canción sin créditos | No ha salido ninguna en las listas. Según terceros, 404 |
| Que la emisora suene | La sonda no reproduce nada |
| `POST /v1/me/stations/next-tracks/{id}` | No se sabe qué cambia en la cuenta. Ver «Lo que hay que saber» |

## La portada

`GET /v1/me/recommendations`. Sin parámetros contesta una portada antigua. Con estos, la de la app de Apple:

| Parámetro | Valor | Qué se ha visto |
| --- | --- | --- |
| `name` | `listen-now` | Cambia la portada entera |
| `platform` | `desktop` o `web` | Obligatorio con `name`. Los dos dan lo mismo. Sin él, o con `macappstore`, 400 |
| `timezone` | `+01:00` | El desfase del usuario |
| `types` | los que se sepan pintar | Sin `editorial-items` desaparece la fila de conciertos |
| `extend` | `plainEditorialCard,plainEditorialNotes` | Imagen vertical y frases de las tarjetas |
| `extend[playlists]` | `artistNames` | «Fulano, Mengano and more» |
| `extend[stations]` | `airTime,supportsAirTimeUpdates` | Horario de lo que se emite a una hora |
| `meta[stations]` | `inflectionPoints` | El mismo horario, en `meta` |
| `geoHashLocation` | cuatro caracteres exactos | Con `include[concerts]=venues,artists` y `concerts` en `types`, llena la fila de conciertos (20, 1,2 s). Con seis caracteres, 400 |

El motivo de cada tarjeta va en `relationships.contents.data[].meta.reason.stringForDisplay`, y la fila dice si se
enseña con `explanation` en `attributes.display.decorations`. No se han visto cambios al quitar `displayFilter`. Más, en
[`fases/fase-10-portada-datos.md`](fases/fase-10-portada-datos.md).

### Conciertos

- **La fila sola:** la misma ruta con `types=concerts`, `include[concerts]=venues,artists` y `geoHashLocation` contesta solo esa fila
  (`kind: concerts-for-you`, 20 conciertos, unos 5,5 KB, 0,6–1,2 s). Sin conciertos cerca, o sin zona, la fila es
  `MusicConcertsEmptyShelf` y trae un `editorial-items` que lleva a la web.
- **Un concierto** (`concerts`): `name` («Artista @ Sala», o el nombre de la gira), `startISODateTime` y `endISODateTime` en hora universal, `timezone`; nada dice si se ha cancelado; sus relaciones
  `artists` (uno, aunque toquen varios) y `venues` (`name` y `structuredAddress`, con campos que pueden faltar).
- **«Ver todo»** (`…/{id}/view/see-all`) da los mismos 20, y también necesita la zona.
- **La ficha:** `GET /v1/catalog/{tienda}/concerts/{id}` con `extend[concerts]=tickets,eventDataProviders`: `url` de su página, enlaces de
  venta (`tickets[].vendor` y `url`) y de quién son los datos. No lleva la zona ni pide el token de usuario. 0,2 s.

Probado el 1-1-2027 con zonas de Lisboa y Londres.

## Repetir la sonda

```
Scripts/api-probe.sh --ensayo                         # solo lee
Scripts/api-probe.sh --contra-mi-cuenta fijados       # escribe, solo esa parte
Scripts/api-probe.sh --limpiar /ruta/probe.state.json # si se cerró a medias
Scripts/api-probe.sh --lecturas /ruta/lista.json      # solo GET: guarda cada respuesta y mide tiempo y tamaño
```

La lista es `[{"name": "portada", "path": "/v1/me/recommendations", "query": {"name": "listen-now"}}]`. **Las respuestas
son de la cuenta: se guardan junto al informe, fuera del repositorio.**

Solo puede escribir sobre lo que ella misma crea o sobre algo del catálogo que no estaba (`ProbePermit`, con sus
pruebas). Al acabar compara la cuenta con la de antes. Los fixtures con estas formas, con datos inventados, están en
`Tests/MusicAPITests/Fixtures` y se leen en `ProbedShapesTests`.
