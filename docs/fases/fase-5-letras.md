# Fase 5: edición y letras

Rama: `fase-5-letras`. Empezada el 30-12-2026. La primera parte es el módulo de letras; la interfaz está en `trabajo/fase-5-letras-ui` (ver «La interfaz»). La edición de la biblioteca sigue pendiente.

## Objetivo

Letras estáticas, sincronizadas por línea y sincronizadas por palabra, como en el cliente oficial. Y las operaciones de edición: añadir a la biblioteca, favoritos y playlists.

## Qué se sabe de la API (investigado, solo lectura)

- Una sola ruta basta: `/v1/catalog/{tienda}/songs/{id}/syllable-lyrics`. Si la canción no tiene tiempos por palabra, devuelve la versión por línea o la estática. Pesa 4–6 KB y tarda unos 250 ms.
- Funciona con las mismas cabeceras que el resto de la app, sin nada especial.
- Las canciones de la biblioteca hay que pedirlas por su identificador de catálogo. Sin letra, responde 404.
- De 16 canciones probadas, 5 tenían letra por palabra y 11 por línea.
- El formato es TTML (XML) con **cuatro formatos de tiempo distintos**, a veces mezclados en un mismo fichero: `9.147`, `1:25.193`, `5.293s` y `00:00:03.412`.
- Con `extend=ttmlLocalizations` llegan traducción y pronunciación.

## Decisiones y por qué

### Módulo propio, solo con Foundation

`Lyrics` no depende de nada del proyecto: recibe bytes y devuelve un modelo.

- **Por qué:** se prueba solo y se puede conectar tanto a la interfaz como al reproductor sin arrastrar dependencias.

### Modelo compacto

Todo el texto de la letra vive en un único bloque UTF-8; cada línea ocupa 48 bytes y cada sílaba 16, con los tiempos en milisegundos como enteros.

- **Por qué (medido):** una letra de 80 líneas y 688 sílabas ocupa 20,8 KB; con una cadena de texto por sílaba serían 48 KB. Con traducción y pronunciación, 46 KB frente a 96 KB.

### Tiempos con aritmética entera

El analizador de tiempos no pasa por números decimales en coma flotante.

- **Por qué:** un redondeo de un milisegundo desordena sílabas contiguas.

### `XMLParser` del sistema

- **Por qué (medido):** analizar una letra por palabra cuesta 2 ms y 5 ms con traducción. Un analizador propio no compensaría mantenerlo.
- **Seguridad:** se rechaza cualquier `<!DOCTYPE` y no se resuelven entidades externas.

### La interfaz no pregunta 60 veces por segundo

`lyrics.moment(at:)` devuelve qué líneas y qué sílaba están activas y **cuándo es el próximo cambio**. La interfaz programa un único aviso para ese instante.

- **Por qué:** un temporizador por fotograma gasta batería y CPU aunque no cambie nada. La consulta cuesta 23–58 ns y no reserva memoria.
- **Pausas instrumentales:** `gap` dice que hay un hueco y cuánto dura, para enseñar los puntos de espera como hace Música.

### Tolerante con lo inesperado

Una línea con tiempos rotos se descarta y se cuenta; atributos desconocidos se ignoran; un TTML sin tiempos da letra estática. Solo falla con XML ilegible.

## Mediciones

En Release, mediana de 101 repeticiones:

| Letra | Analizar | Consulta de posición |
| --- | --- | --- |
| La mayor de las de prueba (5 KB) | 0,25 ms | 23–26 ns |
| 80 líneas por palabra (41 KB) | 2,3 ms | 58 ns |
| 80 líneas con traducción y pronunciación (102 KB) | 5,0 ms | 58 ns |

Comprobado además contra 32 letras reales completas (fuera del repositorio, sin copiar texto): 0 líneas descartadas; la mayor, de 79 KB, se analiza en 3,7 ms.

## Pruebas

42 pruebas: los cuatro formatos de tiempo y entradas rotas, cada respuesta de ejemplo con valores concretos, espacios entre palabras y sílabas, XML truncado, y un recorrido milisegundo a milisegundo que comprueba que el «próximo cambio» nunca se salta un cambio real.

Las respuestas de ejemplo son reales en estructura y tiempos, pero **el texto está sustituido por palabras de relleno**: las letras tienen derechos de autor y este repositorio se publicará.

## La interfaz

- **Datos:** `AppCore/Lyrics`. Se pide `syllable-lyrics` y, si responde 404, `lyrics`. El cuerpo se guarda en la caché de respuestas: 90 días la letra, 7 días la falta de letra. Una canción de biblioteca usa el número de catálogo de la base local y, si no está, `/v1/me/library/songs/{id}/catalog`.
- **Solo trabaja a la vista:** `showLyrics`/`hideLyrics` de `PlayerBarActions`. Cerrada, ni peticiones ni modelo en memoria.
- **Sin temporizador fijo:** `LyricsFollower` duerme hasta `nextChange`. En pausa y con la ventana tapada no despierta.
- **Scroll a mano:** la rueda y el trackpad detienen el seguimiento 4 segundos.
- **Trampa:** en un margen de contenido (`contentMargins`) de un `ScrollView`, AppKit no entrega los clics. El hueco de abajo de la letra va como relleno.
- **Trampa:** un degradado de malla (`MeshGradient`) a pantalla completa costaba 22 MB; el fondo usa uno lineal.
- **Cifras** (UIPreview, Release, pantalla bloqueada): abrir en caché 18–38 ms; procesador con la letra a la vista 15–45 ms por segundo según en qué núcleo caiga (barra sola: 1–6), oculta 0,1, en pausa 0–1; el panel añade unos 2 MB y la pantalla completa unos 3, que se sueltan al cerrar.

## Comprobado contra la API real

Solo lectura, sin guardar el texto de ninguna letra. `Scripts/playback-check.sh --lyrics` abre el panel con la canción más reciente del historial sonando (Mac silenciado); `PRESTO_PLAYBACK_LYRICS=only` pide la letra de las cinco últimas sin reproducir nada.

### El fallo que solo se veía con la API de verdad

La primera prueba real dio «sin letra» en las cinco canciones, y las cinco tenían `hasLyrics`. Dos canciones de control que en la fase 0 habían devuelto letra tampoco: `404 No related resources found for syllable-lyrics`.

- **Causa:** el cliente solo mandaba el token de usuario en las rutas `/v1/me/…`. La letra está en una ruta de catálogo, pero va con la suscripción, y sin ese token Apple responde 404, exactamente igual que cuando una canción no tiene letra.
- **Por qué no lo vieron las pruebas:** trabajan con respuestas grabadas y con un servidor de mentira, que no comprueban cabeceras. La prueba de la fase 0 mandaba el token en todas las peticiones, así que allí funcionaba.
- **Arreglo:** `APIRequest.requiresUserToken` incluye las rutas `/lyrics` y `/syllable-lyrics`, con su prueba.
- **Efecto secundario:** mi primer intento guardó un «sin letra» falso en la caché de la app real (dura 7 días). Lo borré a mano; era la única entrada.

### Cifras con letras reales

| | |
| --- | --- |
| Canciones con letra, de las 5 últimas del historial | 5 de 5 (4 por línea, 1 por palabra) |
| Tamaño de la respuesta | 2,4–9,9 KB por línea; 21,7 KB por palabra (control) |
| Pedir y analizar una letra | 246–272 ms |
| Abrir el panel sin caché, canción sonando | 394 ms hasta la letra pintada |
| Abrir el panel con la letra en caché | letra disponible en 4 ms; **pintada en 129 ms** |
| Memoria con la canción sonando y el panel abierto | 111 MB (app 43–44 + audio 67–68) |

Los 129 ms son la primera apertura del panel en la sesión, con 61 líneas y la pantalla bloqueada. En la interfaz de prueba, las aperturas repetidas tardan 18–45 ms. No se ha separado cuánto es «primera vez» y cuánto es la letra.

Medición de la app con todo (`30-12 05:07`): arranque 438 ms, primera visita 79 ms, sección ya visitada 81 ms, álbum 88 ms, 46 MB. Sin cambios respecto a antes de las letras.

## Sin comprobar

- **Que la letra vaya a tiempo con el sonido.** Con el Mac silenciado no se puede juzgar; es lo primero que hay que mirar con la pantalla encendida.
- **La pantalla completa sobre la barra lateral.** En las capturas la barra lateral sale encima y tapa parte de la carátula. La captura dibuja la barra lateral aparte y al final, así que puede ser cosa suya, pero no se ha visto la ventana compuesta de verdad.
- **Una canción de biblioteca sin número de catálogo en la base local** (el paso por `/v1/me/library/songs/{id}/catalog`) y una letra estática: no salió ninguna en la muestra.
- **Posible fallo en la cola:** el mismo problema de los clics en el margen de contenido podría afectar a la franja inferior de 96 puntos del panel de la cola (`QueueScroller`). Queda casi toda bajo la barra del reproductor; sin verificar.
- Letras de derecha a izquierda (árabe, hebreo): solo una prueba inventada.
- Qué lado de la pantalla usa Apple para cada voz cuando hay más de dos cantantes.
- Si en audio espacial la letra va desplazada (el TTML trae un desfase aparte que se ignora).
- Lo visual, con la pantalla desbloqueada: el cristal, las animaciones del scroll, la rueda y el trackpad, y la pantalla completa sobre la barra lateral.

## Pendiente

- **Probar la edición de la biblioteca.** Está hecha y apagada (ver abajo). **Bloqueo:** probarla modifica la cuenta real, así que necesita permiso expreso.
- **Procesador con la letra a la vista:** 15–45 ms por segundo en la interfaz de prueba, frente a 1–6 con solo la barra. Es el resaltado por sílabas; sin él medí 7. Falta medirlo con las animaciones de scroll, que con la pantalla bloqueada no avanzan.
- **Desactivar el botón de letra** cuando la canción no tiene (`hasLyrics` ya llega con la canción).
- Lo que falta respecto al cliente oficial: relleno progresivo de la sílaba, desenfoque de las líneas lejanas, traducción y pronunciación, y en la pantalla completa volumen, salida de audio y el conmutador letra/cola.

## Edición de la biblioteca

Rama de trabajo: `trabajo/fase-5-edicion`, fusionada aquí. El 30-12-2026, con permiso del usuario, se probó entera contra la cuenta real (rama `trabajo/fase-5-edicion-real`): ver «Comprobado contra la cuenta real», más abajo.

### El interruptor

**Desde el 30-12-2026 la edición viene encendida** (lo pidió el usuario tras la prueba contra su cuenta, para que funcionen la estrella de favoritos y los menús). `PRESTO_ALLOW_LIBRARY_WRITES=0` la apaga.

En los modos en que la app se maneja sola (`PRESTO_SNAPSHOT`, `PRESTO_MEASURE`, `PRESTO_PLAYBACK_CHECK`, `PRESTO_EDIT_CHECK`, `PRESTO_PROFILE`) viene apagada y solo la enciende un `PRESTO_ALLOW_LIBRARY_WRITES=1` expreso: en una captura o una medición nadie ha pedido cambiar nada en la cuenta.

Apagada:

- no aparece ningún menú de edición;
- `LibraryEditor` no cambia la base local ni envía nada;
- y, por si lo anterior fallara, `MusicAPIClient` se crea con `allowsWrites: false` y lanza `LibraryWritesDisabled` antes de tocar la red.

Hay pruebas de las dos barreras (apagado, ninguna petición que no sea GET y la base intacta) y de cuándo viene encendida.

**Para deshacerlo:** volver a apagarla por defecto es cambiar `LibraryEditor.writesAllowed`; quitar la función entera es `git revert -m 1` de la fusión.

### Cómo funciona una orden

1. El cambio se aplica a SQLite en el acto, así que la pantalla lo enseña en el mismo fotograma.
2. Se envía la petición.
3. Si falla, se deshace el cambio local y sale un aviso arriba de la ventana.

Las escrituras solo se repiten ante un 401, 403 o 429, que es cuando se sabe que Apple no las ha aplicado. Ante un 5xx o un corte no se insiste: se podría crear o añadir algo dos veces.

Una sincronización que llegue con una orden a medias no la deshace: los cambios sin confirmar, o confirmados hace menos de 10 minutos, se vuelven a aplicar encima de lo que escribe la sincronización, en la misma transacción. Ese diario vive en memoria; si la app se cierra con una orden a medias, manda lo que diga Apple.

### Peticiones

| Orden | Método y ruta | En la documentación pública | Contra la API real |
| --- | --- | --- | --- |
| Añadir a la biblioteca | `POST /v1/me/library?ids[songs\|albums\|playlists]=…` | Sí | 200, devuelve el identificador |
| Quitar de la biblioteca | `DELETE /v1/me/library/{tipo}/{id}` | No | 204 |
| Favorita y quitarla | `POST` / `DELETE /v1/me/favorites?ids[tipo]=…` | No | 202 / 204 |
| Crear playlist | `POST /v1/me/library/playlists` | Sí | 201, privada |
| Renombrar playlist | `PATCH /v1/me/library/playlists/{id}` | No | 204 |
| Borrar playlist | `DELETE /v1/me/library/playlists/{id}` | No | 204 |
| Añadir canciones a una playlist | `POST /v1/me/library/playlists/{id}/tracks` | Sí | 200 |
| Quitar una pista | `DELETE …/playlists/{id}/tracks?ids[library-songs]={id}&mode=all` | No | 204 |
| Reordenar (sin interfaz aún) | `PUT /v1/me/library/playlists/{id}/tracks` con la lista entera | No | 204 |

Las no documentadas salen de lo que hace la web de Apple Music (ver `spikes/api-recon`, fuera del repositorio).

### Lo que tarda el cambio local

Biblioteca inventada del tamaño de la real (unas 3.000 canciones), base en disco, Release, hilo principal:

| Orden | ms |
| --- | --- |
| Favorita | 0,16–0,18 |
| Renombrar playlist | 0,22–0,25 |
| Quitar canción | 0,32–0,36 |
| Añadir canción | 0,70–0,80 |
| Crear playlist | 0,73–0,80 |
| Añadir álbum (12 canciones) | 1,6–1,7 |
| Borrar playlist (2.853 pistas) | 2,0–2,1 |
| Quitar canción releyendo la página de unas 3.000 abierta | 4,3–4,9 |

Todo cabe de sobra en un fotograma (16 ms). No incluye el pintado de SwiftUI.

### Decisiones que conviene validar

- Una canción repetida en una playlist no se deja quitar, porque `mode=all` parece llevarse todas las copias.
- «Añadir a una playlist» en una tarjeta de álbum solo aparece si el álbum está en la biblioteca.
- La cabecera de la página de álbum o de playlist no tiene menú de edición.
- Migración `v3-library-editing` (tabla de favoritas e índices por identificador de catálogo): se aplica aunque la edición esté apagada.

### Sin comprobar

- **Nada a la vista:** menús, submenú, diálogos y aviso compilan y tienen pruebas de lógica, pero no se han pintado.
- **Favoritas:** la sincronización no las trae, así que solo se conocen las marcadas desde Presto. Se pueden leer: `GET /v1/me/ratings/songs?ids=…` da valor 1 a las favoritas.
- **Favoritas de álbumes y playlists**, y la edición sobre **vídeos musicales**: sin probar contra Apple.
- **Vídeos musicales:** se envían como canciones; probablemente fallen y se deshagan.

### Comprobado contra la cuenta real (30-12-2026)

`Scripts/edit-check.sh --contra-mi-cuenta` lanza la app firmada con `PRESTO_EDIT_CHECK` (código en `AppCore/Measure/EditCheck.swift`). Las órdenes salen por el mismo camino que los menús (`LivePageSource.editLibrary`), con una carpeta de datos temporal para no tocar la base de la app.

**Cómo se asegura de no dejar rastro**

1. Antes de escribir, apunta los identificadores de todas las canciones, álbumes y playlists de la cuenta.
2. Solo prueba con cosas que no estaban: dos playlists «Prueba Presto …» y una canción, un álbum y una playlist de la lista de éxitos, tras preguntar a Apple que no están en la biblioteca.
3. Nunca quita nada que estuviera en la lista del paso 1.
4. Al acabar vuelve a leer la cuenta, la compara y borra lo que sobre y sea de la prueba.
5. Deja un `.state.json` con lo tocado: `--limpiar` repite solo los pasos 4 y 5. `--ensayo` solo lee.

**Resultado: 21 de 23 pasos bien, y los dos «fallos» son de la comprobación, no de la orden.** Tiempos en milisegundos, Release, biblioteca de unas 3.000 canciones:

| Paso | Cambio local | Apple contesta | Una lectura ya lo ve |
| --- | --- | --- | --- |
| Crear playlist vacía | 6,2 | 437 | 377 |
| Renombrarla | 2,2 | 424 | 299 |
| Añadirle una canción de la biblioteca | 4,4 | 442 | 835 |
| Añadirle otra por su número de catálogo | 4,0 | 581 | 407 |
| Añadirle una que no está en la biblioteca | 5,3 | 528 | 403 |
| Reordenar (petición suelta) | — | 321 | 405 |
| Quitar una pista desde su fila | 2,0 | 337 | 407 |
| Añadir una repetida | 2,4 | 557 | 393 |
| Borrar la playlist | 4,1 | 688 | ver abajo |
| Crear playlist con una canción dentro | 5,0 | 498 | 529 |
| Añadir una canción a la biblioteca | 2,8 | 581 | 398 |
| Marcarla favorita / desmarcarla | 2,5 / 1,3 | 509 / 490 | 216 / 225 |
| Quitarla de la biblioteca | 1,7 | 338 | 256 |
| Añadir un álbum de 23 canciones | 12,3 | 624 | 5.388 |
| Quitarlo | 19,9 | 514 | 549 |
| Añadir una playlist del catálogo | 6,1 | 450 | 354 |
| Quitarla | 20,5 | 350 | 275 |

La pantalla cambia con el cambio local (1 a 20 ms); la red, entre 0,3 y 0,7 s, va por detrás y no se espera. **Quitar un álbum o una playlist del catálogo tarda 20 ms en local: más de un fotograma (16 ms).** Con la biblioteca inventada salían 2 ms; aquí había una sincronización escribiendo a la vez. Pendiente de medir por separado.

**Lo que se ha aprendido de Apple**

- **Todas las peticiones no documentadas funcionan** tal como las hace la web (tabla de arriba).
- **Las playlists nuevas nacen privadas** (`isPublic: false`, `hasCatalog: false`) y cada cambio mueve `lastModifiedDate`, que es de lo que depende la sincronización.
- **Dos copias de la misma canción en una playlist comparten identificador**, y quitar con `mode=all` se lleva las dos. La decisión de no dejar quitar una canción repetida era correcta: el aviso sale y no se envía nada.
- **Reordenar funciona** con un `PUT` de la lista entera. Falta la interfaz (arrastrar filas).
- **Añadir a una playlist una canción que no está en la biblioteca la mete en la biblioteca**: Apple le da un identificador `i.…` y pasa a responder en `/v1/catalog/…/songs/{id}/library`. Al quitarla de la playlist se queda. Presto hoy la guarda como «solo en playlist»: hay que corregirlo, o la sincronización lo arreglará más tarde con un salto en pantalla. Probablemente depende del ajuste «Añadir canciones de las playlists» de la cuenta; sin comprobar con el ajuste apagado.
- **Una playlist borrada sigue respondiendo por su identificador** (`GET /v1/me/library/playlists/{id}`) más de 15 s, aunque ya no sale en la lista. Por eso «fallan» los dos pasos de borrar: la comprobación preguntaba por el identificador.
- **Añadir un álbum tarda 5,4 s en verse** en `/library`, frente a 0,4 s de una canción.
- **Quitar la última canción de un álbum puede dejar el álbum vacío en la lista** (`trackCount: 0`, sin artista), y `DELETE` sobre ese álbum responde 204 sin hacer nada. Pasó con una de las dos canciones de prueba. Se arregló devolviéndole la canción y quitando después canción y álbum. Presto pintaría ese álbum vacío: hay que ocultar los álbumes sin canciones.
- **Marcar una favorita cambia la fecha de la playlist «Favourite Songs»**, que no es editable. Al desmarcarla la canción sale, pero la fecha no vuelve atrás.
- **Pedir la lista de canciones con `fields[library-songs]=playParams` esconde las que no se pueden reproducir** (alrededor del 1 %). Sin `fields` salen todas.

**Cómo quedó la cuenta**

Igual que antes en canciones, álbumes y playlists, identificador por identificador, comprobado dos veces con minutos de diferencia. Hizo falta una limpieza a mano para el álbum vacío. Lo único que no se puede deshacer es la fecha de cambio de la playlist de favoritas, que pasó a ser la del día de la prueba.

**Para deshacerlo:** `git revert -m 1` de la fusión de `trabajo/fase-5-edicion-real` quita la prueba y el script; la edición no cambia.


