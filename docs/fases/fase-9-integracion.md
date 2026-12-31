# Fase 9 — Integración de las doce ramas

Rama `trabajo/fase-9-integracion`, desde `3db0822` (`trabajo/fase-8-cierre`). Junta todo lo que quedaba suelto antes de publicar la 0.1. Cada rama tiene su documento; aquí está lo que ha pasado **al juntarlas**.

| Orden | Rama | Hasta | Fusión | Archivos con choques |
| --- | --- | --- | --- | --- |
| 1 | [`fase-8-dieta-reposo`](fase-8-dieta-reposo.md) | `dd3ef6a` | `8bc41d8` | 0 |
| 2 | [`fase-7-primera-ejecucion`](fase-7-primera-ejecucion.md) | `f838567` | `e05608d` | 1 |
| 3 | [`fase-8-atajos-menus`](fase-8-atajos-menus.md) | `c847cf1` | `2a7e538` | 3 |
| 4 | [`fase-8-caratulas-playlists`](fase-8-caratulas-playlists.md) | `136f934` | `4e957e4` | 0 |
| 5 | [`fase-7-seguridad-binario`](fase-7-seguridad-binario.md) | `6a1d19c` | `0a315c1` | 1 |
| 6 | [`fase-8-fundido`](fase-8-fundido.md) | `f0c0510` | `f235335` | 4 |
| 7 | [`fase-8-seleccion-multiple`](fase-8-seleccion-multiple.md) | `5dc2736` | `c8a102c` | 6 |
| 8 | [`fase-8-info-cancion`](fase-8-info-cancion.md) | `3f69b9a` | `64256ab` | 4 |
| 9 | [`fase-9-motor`](fase-9-motor.md) | `8900092` | `5320d3a` | 4 |
| 10 | [`fase-9-datos`](fase-9-datos.md) | `b0e9815` | `d408084` | 12 |
| 11 | [`fase-9-red`](fase-9-red.md) | `450ac50` | `55ddf65` | 15 |
| 12 | [`fase-9-letra`](fase-9-letra.md) | `c4bcb33` | `95d38a7` | 10 |

En los textos y en `L10n.swift` casi todos los choques eran bloques añadidos en el mismo sitio: valen los de todas. No hay claves repetidas y las dos lenguas tienen las mismas.

## Donde había dos soluciones queda una

| Qué | Las dos | Queda |
| --- | --- | --- |
| Navegar con la letra a pantalla completa | Atajos: se apagan los menús que cambian de página. Letra: ir a una página la cierra | **La de letra.** Vale para todo lo que navega, y ⌘L también la cierra. Solo se apagan Recargar y «Playlist a partir de la selección», que actúan sobre lo que no se ve |
| Una playlist que Apple no sabe dar | Primera ejecución: se apunta en la base que falta. Datos: se vuelve a pedir cada vez más tarde | **Las dos, repartidas:** la base recuerda que falta (`noteUnreadableTracks`) y `PlaylistFailures` decide cuándo se insiste. Vale para cualquier fallo, no solo el 404, y al reabrir la app |
| Guardar lo que contesta Apple a una edición | Selección múltiple: por tandas y fuera del hilo principal. Datos: si la base no se deja escribir, se repite | **Tandas que se repiten.** Lo no guardado vuelve a la espera (`LibraryEditor.deliver`) |
| De qué cuenta es una respuesta que llega tarde a una edición | Selección múltiple: se compara la época de la base. Datos: los números del diario no se reinician al cambiar de cuenta | **Los números.** `settleEdits` ya no recibe la época |
| Comprobar la cuenta una vez aunque la pidan varios | Datos: `checkAccount`. Red: `verifyAccount` | **La de red,** que además distingue el fallo de una pregunta hecha antes de cambiar de cuenta |
| La emisora de una canción | Motor y red, cada uno su petición | **`songStation(catalogID:)`,** de red. La usa la reproducción automática |
| «Abrir Música» y «Abrir Ajustes del Sistema» | Primera ejecución y red, con claves y direcciones propias | **Las de red** (`PageErrorFix.address`) |
| Qué es cada identificador | Funciones sueltas y `MusicID` | **`MusicID`,** también en la selección y en «Obtener información» |
| La lista que se ve | Atajos y selección múltiple, cada uno la suya | **La de selección** (`shownList`) |

Dos nombres parecidos que **no** son lo mismo y se quedan: `hasAllTracks` dice si el total de la cabecera es de verdad, y puede ser falso con la página entera (un álbum del que solo hay una parte en la biblioteca); `isPartial` dice que la página está a medio llegar.

## Lo que git no marcaba

Compilaba, o casi, pero las ramas no se conocían:

| Qué pasaba | Cómo queda | Prueba |
| --- | --- | --- |
| Al saltar cerca del final, el motor quita la canción preparada sin contar con el **fundido**, que adelanta su entrada | El margen incluye el fundido, y se calcula en un solo sitio (`isPreparationRisky`) | `seekingKeepsClearOfTheOverlap` |
| Al arrastrar la barra **dentro del solape del fundido**, si el sistema cambiaba enseguida de canción se quedaba la anterior en pantalla y a los 12 s salía un error | El margen en el que el motor no comprueba que suena también incluye el fundido | `seekingIntoTheOverlap` |
| Al **cambiar de cuenta**, «Obtener información» seguía abierta con lo de la anterior | Se cierra con lo demás | `anotherAccountClosesTheInfoPanel` |
| La **reproducción automática** tomaba por última la última canción de una lista a medio llegar | Espera a que llegue el resto | `autoplayWaitsForTheRest` |
| ⌘L y «Playlist a partir de la selección» contaban con **una sola canción elegida** | ⌘L deja elegida solo la que suena; la playlist lleva todas | `irALaCanciónActualDejaElegidaSoloEsa`, `conVariasElegidasLaPlaylistLasLlevaTodas` |
| ⌘I con **varias elegidas** informaba del álbum | No informa de nada, y en el menú sale apagada | En las de `Info` |
| Una favorita aceptada se perdía si Apple **rechazaba la orden anterior** de la misma tanda | Se conserva | `unaFavoritaAceptadaSobreviveALaRechazadaDeAntes` |
| **Dos pruebas podían abrir la biblioteca de verdad** en la variante de publicación, donde `PRESTO_DATA_DIR` no existe, y una escribe en ella | La carpeta se da al crear la app (`AppEnvironment.init(folder:)`), arreglo aparte: `8a55e5d` | `noTestOpensTheRealData` |

## Choque a choque

Donde pone «los dos», cada rama añadía lo suyo y no se estorban.

- **2, primera ejecución.** Autotest: su parte va delante de la del gasto en reposo, que tiene que ser la última.
- **3, atajos.** Textos y `L10n`: los dos.
- **5, seguridad.** `AppEnvironment.init`: el parámetro de las pruebas de carátulas y la condición de la publicación.
- **6, fundido.** `AppEnvironment.init` admite las piezas de las dos ramas, y las pruebas las nombran: con un cierre suelto al final, Swift no sabe de cuál es. `SettingsModel`: el fundido y, detrás, la primera ejecución. Textos: los dos.
- **7, selección múltiple.** `TrackRowView`: llevar a la vista (⌘L) y las teclas de la lista. Tabla de AppKit, autotest y textos: los dos.
- **8, información.** Autotest y textos: los dos.
- **9, motor.** `PlayerEngine`: la cola nueva pide el fundido antes de dársela al sistema y lleva la posición de partida. `AppEnvironment`: reproducción automática y renovación de carátulas. Las pruebas del fundido pasan al reloj de mentira.
- **10, datos.** Lo de la tabla de arriba y, además:
  - Lo que se añade a la cola guarda su turno (motor) y pide la página entera (datos).
  - Una lista aleatoria a medias que no llega acaba como una tarjeta que falla.
  - Los avisos guardados de la caché se borran sin rastro y fuera del hilo principal.
- **11, red.** Lo de la tabla y, además:
  - Pedir una sincronización junta las seguidas (red) y sabe esperar (datos).
  - Cuando Apple no acepta la cuenta se olvida también la primera lectura en pausa.
  - Una página de la biblioteca que falta se busca en el catálogo (datos) y, si falla, ofrece su botón (red).
- **12, letra.**
  - `LyricsRepository`: se pide con la traducción, y no se guarda si mientras llega se cambia de cuenta.
  - `PlayerCoordinator`: que no haya letra manda sobre el catálogo, con la posición leída del motor.
  - Escape cierra por orden la letra a pantalla completa, lo escrito en Buscar, los paneles y la selección.
  - `CoversToolbar` (el aviso de la primera lectura se quita con la letra delante) convive con los controles de la letra en la barra de título.

De `3db0822` siguen enteros el bucle de diseño de la cola (`6772f76`), los relojes de `Sources/Metrics` (`4f9e374`) y los ayudantes de prueba que lanzan errores (`timedLyrics`, `lyricPart`): comprobado línea a línea.

## Verificación

El 31-12-2026, en segundo plano, con datos inventados. No se ha abierto la app real, ni reproducido música, ni usado ninguna cuenta.

| Qué | Resultado |
| --- | --- |
| `swift test`, dos veces en `3ecea83` | 1.848 pruebas, todas pasan las dos |
| Lo mismo con `PRESTO_PUBLICA` | 1.845, todas pasan |
| `Scripts/build.sh Release` y `Release --publica` | Compilan sin avisos de Swift. La de publicar no lleva ni una cadena `PRESTO_` (la de desarrollo, 31) y pasa `comprueba-publicacion.sh` |
| Autotest completo en Release, en `270d6fd` | 670 de 670 |
| Tras `3ecea83`, que solo cambia anotaciones: partes `lyrics-full` y `mini` | Todo bien |
| Tras `31a27da` y `fb86cf7` (el solape del fundido y el panel de información): `swift test` y `Scripts/build.sh Release` | 1.852 pruebas, todas pasan. Compila sin avisos de Swift. No se ha repetido el autotest ni la variante de publicar |

Las dos primeras pasadas del autotest dieron los **mismos tres fallos, que a solas no salían**. Eran de la prueba, no de la app, y están arreglados en `270d6fd`:

- **«Cada tecla enseña la biblioteca enseguida»**, el fallo conocido desde la fase 8: se medía después de las páginas, con el árbol de accesibilidad ya puesto. Con él cada tecla tarda 20 ms; sin él, 11. Ahora se mide antes, y en la pasada entera salen 14,4 (el tope es 16, así que sigue justo).
- **El menú de una playlist en la barra lateral:** una parte anterior dejaba la barra bajada del todo.
- **Lo que se ofrece al escribir en Buscar:** quedaban los resultados de la selección múltiple con el mismo texto.

## Pendiente

- **Fusionar `fase-7-publicacion`.** Los cuatro cambios que pide (`Makefile`, `release.sh`, `README` y `COMPILAR.md` con `--publica`) están en [fase-7-seguridad-binario.md](fase-7-seguridad-binario.md#al-fusionar-con-fase-7-publicacion). Mientras falten, `DistributionScriptTests` falla allí a propósito.
- **La app real y la cuenta: hecho el 31-12-2026, sin sonido** ([fase-9-prueba-real.md](fase-9-prueba-real.md)). Lo que quedaba era esto; siguen pendientes el 1 y el 3, y oír el 2. Lo que hay que mirar está en el «Sin comprobar» de cada documento. Lo primero:
  1. El diálogo de permiso en un Mac limpio ([primera ejecución](fase-7-primera-ejecucion.md)).
  2. El fundido con sonido, y una lista de cuatro canciones o más que avance sola ([fundido](fase-8-fundido.md)).
  3. La reproducción automática con una emisora de verdad ([motor](fase-9-motor.md)).
  4. Una canción con traducción ([letra](fase-9-letra.md)): esa petición nunca se ha enviado a Apple.
  5. Editar varias canciones a la vez ([selección múltiple](fase-8-seleccion-multiple.md)).
