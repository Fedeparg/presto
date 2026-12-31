# Fase 9 — Acciones que faltaban en los menús

Rama `trabajo/fase-9-acciones`, sobre `556b929`. Todo está probado con datos y servidores de mentira. **No se ha hecho ninguna petición real, ni se ha abierto la app, ni ha sonado nada.** Las formas de las llamadas son las de [../API-SIN-DOCUMENTAR.md](../API-SIN-DOCUMENTAR.md).

## 1. Qué hay ahora

| Qué | Dónde se ve | Código |
| --- | --- | --- |
| «Sugerir menos» y deshacerlo, solo en canciones del catálogo | Menús de una canción y de varias elegidas | `LibraryEditor+SuggestLess`, `FavoriteFeed`, `LibraryLocalChange.suggestLess` |
| Añadir un vídeo musical a la biblioteca y quitarlo | Menú del vídeo, en su tarjeta y en una lista | `LibraryVideos` |
| «Crear emisora» de una canción o de un artista | Fila, barra, minirreproductor, buscador, tarjeta y cabecera del artista, que ahora tiene «…» | `PageSource.createStation`, `ArtistMoreButton` |
| Créditos y compositor | «Obtener información» | `InfoCredits`, `LivePageSource.credits(of:)` |
| VoiceOver oye qué han hecho las órdenes | Biblioteca, playlists, cola y «Copiar enlace» | `LibraryNotice`, `QueueSpeech` |
| Con VoiceOver, las filas y tarjetas ofrecen todo su menú | Acciones de la fila | `MenuActions` |

### Sugerir menos

- La valoración -1 que Apple devuelve junto a las favoritas se tiraba. Ahora se guarda, y el menú ofrece ponerla o deshacerla según lo que haya.
- **No puede estar a la vez que un favorito.** Al poner uno se quita antes el otro, con dos órdenes seguidas. Si Apple rechaza la primera, la segunda no se envía, se deshacen las dos y se avisa una vez.
- **Si acepta la primera y rechaza la segunda, se repone lo que quitó la primera** y se avisa una vez. Si tampoco se puede reponer, el aviso dice que puede haberse perdido. A un 5xx no se sabe si la hizo: se deshace antes de reponer. Si detrás hay otra orden del usuario sobre la misma canción, no se repone nada.
- Se guarda en la tabla de favoritos con un tipo propio (`song.less`): no hace falta migrar la base de datos.

### Vídeos

Su página se pide a Apple cada vez y no está en la base local. Lo que se añade o se quita se apunta en memoria y se aplica encima de esa página: se ve en el acto, se deshace si Apple lo rechaza y se sigue aplicando 10 minutos tras aceptarlo, porque sus listas tardan en enterarse. Es el mismo plazo que ya usan las canciones.

**Si está en la biblioteca** lo dicen su tarjeta (en «Vídeos musicales» y en «Fijados» trae el `i.…`), la página de los vídeos o la base local. Un `i.…` en una fila no basta: también lo llevan las pistas de una playlist. Si hace falta esa página y no se ha cargado nunca, el menú la pide; mientras llega, el de una pista de playlist no ofrece ni añadir ni quitar, y el de uno del catálogo ofrece añadir.

Se quita con el identificador que tiene en la biblioteca. Si se acaba de añadir, con el que ha dado Apple, aunque al pulsar aún no se supiera.

Al quitar uno que ya no está, Apple contesta 500 y no 404. Entonces se pregunta por él: si no existe, se da por quitado.

### Avisos en el minirreproductor

Su «…» da órdenes con la ventana principal cerrada, que es la que enseñaba los avisos. Ahora los sigue también él, debajo de los controles, y la ventana crece mientras duran. Con la principal a la vista los enseña ella; tapada o minimizada, se ven aquí y los dice ella a VoiceOver; cerrada, las dos cosas aquí.

### Créditos

- Se piden al abrir el panel de una canción del catálogo, aparte de los demás datos, que siguen sin preguntar nada a Apple. Se guardan un día, y sin red valen los guardados.
- Mientras llegan se ve su silueta. Un 404 y una lista vacía dicen «Apple Music no tiene los créditos de esta canción». Otro fallo dice cuál y ofrece «Reintentar».
- Los nombres no enlazan: su identificador no está comprobado como el de un artista.
- El compositor sale de la página guardada del álbum o de la playlist. Si no hay ninguna guardada, no se enseña.

## 2. Accesibilidad

- Lo que depende de Apple se dice cuando lo acepta, no al pulsar. Lo mismo de varias canciones se dice una vez.
- Lo que se añade a una cola vacía y empieza a sonar no se anuncia: ya se oye.
- El «+» del último lanzamiento es el mismo botón antes y después de pulsarlo. Antes lo sustituía una imagen.
- Preguntar todo el menú por cada fila cuesta una lectura de la biblioteca. **Solo se hace con VoiceOver encendido**; sin él, las filas ofrecen lo de antes.
- «Añadir a una playlist» abre una hoja para elegirla, porque una acción no puede tener submenú.
- La silueta de los créditos no se lee: se dice «Créditos, cargando».

## 3. Decisiones por validar

1. Quitar el favorito al sugerir menos, y al revés, con dos órdenes. Si la segunda falla, reponer lo quitado son una o dos órdenes más.
2. El minirreproductor solo ofrece lo que se hace sin preguntar ni abrir una página: emisora, biblioteca, favorito, sugerir menos y, desde la [integración](fase-9-integracion-2.md#tras-la-verificación), fijar y desfijar.
3. En los vídeos no se ofrecen favoritos: no se ha comprobado que Apple los admita.
4. Los créditos van justo tras los datos y antes de «Biblioteca». Más abajo no se veían al abrir la hoja.
5. Los textos nuevos, en el bloque «Fase 9: acciones de los menús» de cada `Localizable.strings`.

## 4. Lo que no era como decía la revisión

- **accesibilidad 32:** ya estaba arreglado. La repetición es un `Picker`, también en el minirreproductor.
- **accesibilidad 2:** la acción de elegir una fila ya existía. Faltaban las demás.
- **[fase-9-datos.md](fase-9-datos.md), estados 7:** decía que quitar un vídeo no hacía nada. Era cierto entonces; ya no.

## 5. Sin comprobar

- Nada de esto con una cuenta. En particular, «Sugerir menos» sobre una canción favorita, y una canción sin créditos.
- Que la emisora suene.
- VoiceOver de verdad. Las pruebas leen los textos y las acciones que recibe, pero nadie lo ha oído: el sistema podría cortar un aviso al mover el cursor.
- La hoja de elegir playlist se ha pintado y pulsado suelta, no abierta desde VoiceOver.
- La primera vez que se abre el menú de un vídeo sin haber cargado nunca su página, aún no se sabe si está en la biblioteca: la segunda ya sí.
- Si Apple cambia el identificador de un vídeo al volver a añadirlo. Presto usa el que dé.
- Pulsar las órdenes del «…» del minirreproductor con la principal cerrada: el autotest manda el aviso y mira que se vea, pero no abre el menú.
- Canciones, álbumes y playlists: el 500 al quitar algo que ya no está sigue saliendo como «no se ha confirmado».

## 6. Pruebas y capturas

`swift test` entero, dos veces, 1.895 pruebas:

- La primera, sin fallos.
- La segunda, tras cambiar de sitio los créditos y con el Mac muy cargado, dejó 6 pruebas de `AppCoreTests` en rojo. Las demás pasaron.
- `AppCoreTests` se repitió tres veces, con una carga media de entre 52 y 67: 4 fallos, 1 fallo y ninguno (632 de 632).

Ninguna de las que fallaron es de esta rama. Tres repitieron el fallo (`seAnunciaCuandoAppleContesta`, `loMarcadoEntreDosPeticionesNoSePregunta` y `aNewKeystrokeCancelsThePreviousOne`) dependen de lo que tarda una respuesta simulada; las dos primeras, de esperas reales de 0,2 y 0,3 s. Conviene pasarlas a un reloj de mentira.

Del autotest, sin fallos: `info`, `pages`, `menu`, `selection`, `mini`, `sidebar` y `search`. `player` se pasó siete veces: falló en las dos primeras, en comprobaciones distintas (la cola y la fila marcada), y pasó en las cinco siguientes. Parece cosa de la carga, pero **no se ha comparado con la rama de partida**: la causa no está confirmada.

**Tras arreglar lo que encontró la verificación** (8 pruebas más, 1.903): una pasada con un fallo, `unVídeoGuardadoSeQuitaComoVídeo`, que era de verdad y se arregló, y otra sin fallos. Del autotest en Release, sin fallos: `mini`, con el aviso en los dos tamaños, `menu` y `selection`.

Captura de los créditos: `PRESTO_SNAPSHOT=/ruta.png PRESTO_ROUTE=album:3 PRESTO_INFO=track:2`. Con `PRESTO_CREDITS=loading`, `empty` u `offline` se ven los demás estados, y con `PRESTO_INFO_SCROLL=400`, lo que no cabe.

## 7. Cómo deshacerlo

Un commit por punto. Si se revierten varios, del último al primero: las acciones de VoiceOver usan los avisos y las órdenes de los anteriores.
