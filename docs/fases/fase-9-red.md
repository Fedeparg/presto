# Fase 9 — Red y estados de error

Rama `trabajo/fase-9-red`, sobre `3db0822`. Todo está probado con un servidor de mentira y con datos inventados. **No se ha hecho ninguna petición real, ni se ha abierto la app, ni se ha tocado ninguna cuenta.** Las formas de las llamadas nuevas salen del cliente web y de las sondas de `trabajo/fase-9-sondas` (`docs/API-SIN-DOCUMENTAR.md` de esa rama).

---

## 1. Qué fallaba y qué hace ahora

| Qué pasaba | Qué hace ahora | Dónde |
| --- | --- | --- |
| Un 403 que no se iba encadenaba peticiones sin pausa: token nuevo → «¿ha cambiado la cuenta?» → otro 403 | El token renovado se comparte entre lo que falla a la vez. Si Apple también lo rechaza, no se pide otro en 10 minutos. Comprobar la cuenta es una sola petición aunque la pidan varios | `UserTokenRenewal`, `AccountIdentity`, `LibraryService.verifyAccount` |
| Al pasar el sistema a una cuenta que Apple no acepta, seguía en pantalla la biblioteca de la anterior | Se olvida como al cerrar la sesión (apartado 2) | `AccountIdentity` |
| Un 429 solo frenaba a la petición que lo recibía | Frena a todas las del cliente hasta la hora que diga Apple, con una hora de tope | `RateLimitGate` |
| Recorrer la barra lateral con el ratón lanzaba una precarga por fila | Cuatro a la vez como mucho. Abrir una página no espera turno | `LivePageSource`, `RouteLoader` |
| Con el token de la web rechazado, cada petición descargaba otra vez la portada y el script | Se prueba con los demás tokens del mismo script. Tras un fallo se esperan 5 minutos, o 30 segundos si falla el servidor; sin red no se espera | `Tokens` |
| La tienda y el idioma solo se miraban al olvidar una cuenta | Se miran en la primera vuelta de sincronización de cada arranque, y en la siguiente si no hubo respuesta | `APIAccess`, `LivePageSource` |
| Al reintentar un vídeo solo se renovaba el token de usuario | Una petición mínima renueva antes el de la app, si hace falta | `APIAccess+Video` |
| En una lista larga, un elemento ilegible descolocaba las páginas siguientes | Se piden donde dice Apple, no contando lo que se ha podido leer | `PageRecipe` |
| «Reproducir a continuación» y «Añadir a la cola» tomaban por entera una lista guardada a medias | Esperan al resto | `RouteLoader` |
| El error de una carga ya sustituida podía salir encima de la nueva | Se descarta | `RouteLoader` |
| ⌘R en las sugerencias del buscador no volvía a preguntar | Pregunta | `SearchSource` |
| Tres frases de error decían otra cosa: sin red salía «no ha respondido como se esperaba», y un 403 de la cuenta mandaba a dar un permiso ya dado | Cada caso tiene su frase. Con la sesión cerrada en Presto, o sin el permiso del sistema, hay un botón que abre esos ajustes | `ErrorText`, `PageErrorView` |

Encontrado de paso:

- **El nombre de la cuenta** podía no salir al volver a iniciar sesión: se leía del disco sin avisar a la vista.
- **Una carpeta de playlists vacía** dejaba en error la primera carga de la barra lateral: Apple contesta 404 con el código `40403`. La sincronización tenía el mismo fallo; eso lo arregla `trabajo/fase-9-datos`.
- Se han borrado tres peticiones que no usaba nadie: `recentlyPlayed`, `libraryAlbumTracks` y `catalogPlaylistTracks`.

## 2. Decisiones por validar

1. **Qué se olvida con un 403.** Si Apple habla de la suscripción, se olvida lo guardado, como al cerrar la sesión. Con otro 403 solo se olvida si el sistema ha cambiado de cuenta con la app abierta. En cualquier otro caso se conserva: un fallo pasajero de Apple no debe vaciar la biblioteca.
2. **Diez minutos** entre dos renovaciones del token de usuario. Si alguien arregla su cuenta en ese rato, Presto puede tardar eso en enterarse. Cerrar la sesión en Presto y volver a iniciarla pregunta sin esperar.
3. **Cuatro precargas** a la vez.
4. **Los textos nuevos** y los botones «Abrir los ajustes de Presto» y «Abrir Ajustes del Sistema».

## 3. Llamadas nuevas, sin conectar a la interfaz

Las escrituras pasan por `MusicAPIClient.send`, que no envía nada si las escrituras están apagadas.

| Para qué | En Swift | Petición |
| --- | --- | --- |
| Emisora de canción o de artista | `songStation`, `artistStation`; si fallan, `seededStation` | `GET …/songs/{id}/station`, `GET …/artists/{id}/station`; `GET …/stations/ra.{id}` |
| Créditos | `songCredits` → `CreditGroup` | `GET …/songs/{id}/credits` |
| Sugerir menos, y deshacerlo | `suggestLess`, `removeRating` | `PUT` y `DELETE /v1/me/ratings/{tipo}/{id}` |
| Vídeos en la biblioteca | `LibraryItemType.musicVideos` en añadir, quitar y favoritos | Las de siempre, con `music-videos` |
| Fijar y desfijar | `pin`, `unpin` | `POST` y `DELETE /v1/me/library/pins/{id}` |
| Mover un fijado | `libraryPinPositions` y `movePin(id:after:)` | `GET …/pins?meta=libraryPin` y `POST …/pins/{id}?after=` |
| Crear una carpeta | `createPlaylistFolder` | `POST /v1/me/library/playlist-folders` |
| Crear una playlist en una carpeta | `createPlaylist(inFolder:)` | `POST /v1/me/library/playlists` con `parent` |
| Mover una playlist de carpeta | `movePlaylist(id:toFolder:)` | `PUT /v1/me/library/playlists/{id}/parent` |

Lo que hay que saber al conectarlas:

- **`after` quiere el sitio del fijado anterior, no su identificador.** Con el identificador, Apple contesta 500. Por eso `movePin` recibe un `LibraryPinPosition`.
- **`PinLimitReached`** sale cuando Apple contesta `40000` al fijar algo nuevo. En otras peticiones ese código significa que están mal hechas, y ahí sigue siendo un error normal. El rechazo por tope **no se ha visto en real**: es lo que mira el cliente web.
- **Los créditos van sin token de usuario.** Apple contesta lo mismo con él y sin él, así que no se manda. No se ha visto ninguna canción sin créditos: hay que tratar igual un 404 y una lista vacía.
- **Sugerir menos** solo se ha comprobado con canciones que no eran favoritas.
- **Los cambios de carpeta** tardan de 2 a 17 segundos en verse. La interfaz tendrá que enseñarlos antes y protegerlos de la sincronización.
- **Renombrar y borrar carpetas** queda fuera a propósito: no se sabe qué pasa con lo que hay dentro al borrar una.

## 4. Sin comprobar

- Un 403 o un 429 de verdad, y que el sistema dé un token distinto al renovarlo.
- Que los botones de la página de error abran los ajustes que dicen. Cómo se ve la página sí se ha mirado, con datos inventados: `PRESTO_ROUTE=album:error-settings` en `UIPreview`.
- Las llamadas nuevas desde Presto. Las sondas enviaron las mismas rutas y cuerpos, pero con su propio código.
- Marcar como favorito un vídeo.

## 5. Lo que se queda como estaba

- **Sin red no se recalcula el idioma.** Daría por inservible todo lo guardado justo cuando no se puede volver a descargar.
- **Una prueba inestable que ya lo era en `3db0822`:** `theFavoritesPlaylistIsFoundAsSoonAsItIsCreated` falla una o dos veces de cada 50. Si la descarga de la barra lateral anterior no ha acabado, `SidebarFeed.refresh(force:)` no hace nada.
