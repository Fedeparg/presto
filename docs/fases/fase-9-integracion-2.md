# Fase 9 — Integración de las cinco ramas de acabado

Rama `trabajo/fase-9-integracion`, desde `556b929`, donde acabó la [integración de las doce](fase-9-integracion.md). Cada rama tiene su documento; aquí está lo que ha pasado **al juntarlas**.

| Orden | Rama | Hasta | Fusión | Archivos con choques |
| --- | --- | --- | --- | --- |
| 1 | [`fase-9-barra-lateral`](fase-9-barra.md) | `7248415` | `1c1b428` | 0 |
| 2 | [`fase-9-acciones`](fase-9-acciones.md) | `88edb06` | `1af40ab` | 15 |
| 3 | [`fase-9-portada`](fase-9-portada.md) | `bf5cfc4` | `a9b93f7` | 8 |
| 4 | [`fase-9-calidad`](fase-9-calidad.md) | `014972e` | `94b1f75` | 2 |
| 5 | [`fase-9-textos`](fase-9-textos.md) | `50c2b6f` | `a0a5edb` | 6 |

Textos, la última: así se repasa con sus palabras lo que añaden las otras cuatro.

## Donde había dos soluciones queda una

| Qué | Las dos | Queda |
| --- | --- | --- |
| Borrar de la biblioteca algo que ya no está, a lo que Apple contesta 500 | Barra: se pregunta si sigue estando, para cualquier tipo. Acciones: lo mismo, solo con videoclips y con su propia petición | **La de la barra** (`deleteFromLibrary`, `libraryPresence`), también para los videoclips |
| La emisora de un artista | Portada: «Reproducir la emisora del artista». Acciones: «Crear emisora», para todo lo que la tiene | **«Crear emisora».** Salían las dos en el mismo menú y hacían lo mismo |
| No preguntar dos veces por lo mismo mientras se baja la biblioteca | Barra y calidad, cada una con su marca | **Una** (`askAgainIfDownloading`), que repite salvo que lo que ya se tiene sea definitivo |
| De qué clase es la dirección de un artista | Acciones y portada: dos ramas del mismo `switch`, y la segunda no se alcanzaba nunca | **Una,** con dirección y emisora |
| «Trasladar» y «Mover» a una carpeta | Barra usaba las dos | **«Trasladar»,** en el menú y en los errores |

## Lo que git no marcaba

| Qué pasaba | Cómo queda | Prueba |
| --- | --- | --- |
| Un **videoclip fijado** (acciones) no se podía desfijar desde la barra lateral ni desde su ficha del catálogo (barra) | El menú sabe cuál es en la biblioteca | `desfijarUnoDesdeElCatálogo` |
| Al quitarlo de la biblioteca, su **fila seguía en la barra** | Se va al momento, y vuelve si Apple lo rechaza | `quitarUnoFijadoDesdeLaBarraLateral` |
| Con **VoiceOver**, lo que se hace arrastrando (barra) salía dos veces: una por su lado y otra con el menú entero (acciones) | Una vez. Las carpetas de un submenú salen como una acción cada una | `conVoiceOverNadaSaleDosVeces` |
| Fijar y organizar carpetas **no se decía al confirmarse**, y lo demás ya sí | Se dice | `loQueSeOrganizaSeDiceAlConfirmarse` |
| El menú de un artista perdía **«Compartir»** | Sale | `unArtistaTieneDirección` |
| En **Artistas a dos columnas** (portada), los menús (acciones) ofrecían ir al artista que ya se ve a la derecha | No se ofrece: los menús miran lo que se ve (`shownRoute`) | `theMenusKnowWhoIsShown` |
| La playlist de Favoritas se **pedía otra vez** ya encontrada | No se pide | `theFavoritesPlaylistIsNotAskedForTwiceOnceFound` |
| «12 álbumes» llevaba `%d` (portada) y las cifras llegan ya escritas (textos): **habría salido un número cualquiera** | `%@`, y no puede volver a haber un `%d` | `losHuecosYLasComillasSonLosDeSiempre` |
| Lo añadido por las otras ramas no usaba **las palabras** de la de textos | «Fijar videoclip», «Quitada de la cola», «Cola borrada», «Reproduciendo …», “Deleted from Library”, comillas « » | La misma, `eliminarSeDiceIgualDePrincipioAFin` y `loMismoNoSeTraduceDeDosManeras` |

Los menús y el arrastre de las páginas nuevas salen de las mismas piezas que en las demás (`LibraryCardMenu`, `TrackRowView`): no hacía falta nada.

No hay claves repetidas, y los dos idiomas tienen las mismas: 81 en `AppCore` y 307 en `PrestoUI`.

## Choque a choque

Donde pone «los dos», cada rama añadía lo suyo y no se estorban.

- **2, acciones.**
  - `LibraryEditor`: una sola entrada (`enqueue`) con lo de las dos: qué hace falta antes, qué crea y qué cambia (barra); qué se dice, cuándo y cómo se deshace (acciones). El borrado, el de la tabla.
  - `LibraryEditor+Targets`, `LibraryEditJournal`: los dos.
  - `RouteLoader`: los videoclips de la biblioteca (acciones) y lo que se ha quitado y no debe verse (barra).
  - `LivePageSource`: los dos. El menú de la barra lateral y el de la página son el mismo.
  - `MenuCommand`, `SelectionMenu`, `LibraryEditing`: los dos, con cada grupo en su sitio del menú.
  - `PreviewLibrary`, textos, `L10n` e índice: los dos.
- **3, portada.** `ArtistActions`: el botón «…» de portada, con el menú de acciones. Textos, `L10n`, guía rápida e índice: los dos.
- **4, calidad.** `SidebarDetail`: lo de la tabla. Autotest: la lista de partes es la de calidad (un `enum`), con `drag` y `artists` añadidas; las listas de la página se buscan con la regla de portada, porque ahora puede haber dos columnas.
- **5, textos.** Textos, datos inventados e índice: los dos. `CatalogPageTests`: los títulos de textos y el estilo de estante de portada. `MountedMenuTests`: los dos.

## Lo que esperaba a la fusión

- **27 de la revisión de calidad.** La cola que se pinta y su modo de repetir son ahora `QueueDisplay` y `NowPlaying.RepeatDisplay`. `PlaybackQueue` y `RepeatMode` son solo los del motor.
- **11.** Seguía en pie: simular el ratón encima, quitar las animaciones o dar la ventana por visible eran variables también en la app que se reparte. Ahí son constantes, y `comprueba-publicacion.sh` lo mira.
- **12.** Ya no lo estaba: ni la lectura de la ventana con `dlsym` ni `PRESTO_FLAT_GLASS` llegan a esa compilación (mirado en el ejecutable).
- **Pruebas que fallaban solo con el Mac cargado.** Contaban con que una respuesta tardara dos décimas; ahora la respuesta espera a que la prueba la suelte (`4a0706f`). De paso, tres avisos del compilador.

## Verificación

El 31-12-2026, en segundo plano, con datos inventados. No se ha abierto la app real, ni reproducido música, ni usado ninguna cuenta.

| Qué | Resultado |
| --- | --- |
| `swift test` entero, en `a05ca7f` y en `b644e19` | 2.054 pruebas, todas pasan las dos veces |
| `Scripts/build.sh Release` y `Release --publica`, en `a05ca7f` | Compilan sin avisos de Swift. La de publicar pasa `comprueba-publicacion.sh`. Lo de después solo cambia el autotest |
| Autotest completo en Release, en `b644e19` | 706 comprobaciones, ningún fallo. Dos sin comprobar, porque piden la app delante: los atajos y clics de la barra lateral, y elegir órdenes del menú |
| Capturas de 16 páginas y paneles, en claro y en oscuro | Miradas las 32: nada roto |

El autotest completo ha salido entero **a la séptima**. Estos fallos eran de la prueba y están arreglados:

- **La parte de Artistas dejaba la ventana 52 puntos más baja,** y las siguientes medían donde no era (`e71a53a`). Era la causa de casi todos los de las dos primeras pasadas.
- **El paso de VoiceOver** en la línea de progreso se daba por fijo, y con una canción larga es mayor (`e71a53a`).
- **La cola se medía a medio abrir** (`4dd4b5e`).
- **El ratón de mentira no se notaba.** Mientras alguien teclea en otra app, el sistema esconde el puntero y SwiftUI no atiende a ningún ratón. Ahora se espera a que vuelva (`3a926e3`; el mensaje del commit anterior a ese da otra causa, que no era).
- **Con el dueño en otro escritorio,** el sistema no deja leer la ventana del vídeo (`b644e19`).

Dos salieron una vez y entonces no se tocaron:

- **«Cada tecla enseña la biblioteca enseguida»:** 20,9 ms en una pasada; en las otras seis y en cuatro a solas, menos de 16. Arreglado [después](#tras-la-verificación).
- **«Y quietas y en pausa no se evalúa nada»:** en la pasada en que la letra se quedó abierta por lo del ratón. Parece arrastre de aquello, sin confirmar.

## Tras la verificación

Otro agente repasó la fusión y encontró tres cosas. Las tres eran ciertas:

- **«Ir al álbum» sacaba del artista elegido** (`358cc19`). En Artistas a dos columnas, con una canción cuyo álbum hay que preguntar a Apple, si se elegía otro artista antes de la respuesta se abría igualmente el álbum del anterior. Ahora se queda donde está. Se compara el artista elegido, no la página que se ve: esa cambia también al abrir un panel que deja una sola columna. Prueba: `whoeverChoosesAnotherArtistIsNotTakenAway`.
- **El minirreproductor no ofrecía «Fijar canción»** ni «Desfijar canción» (`f243626`), y cumplen su regla: no preguntan nada ni llevan a otra página. Queda [por validar](fase-9-acciones.md#3-decisiones-por-validar). Prueba: `elMinirreproductorTieneÓrdenesParaLaCanción`.
- **«Cada tecla enseña la biblioteca enseguida» fallaba sin motivo** (`a77e39c`).
  - **No es de la fusión.** Alternando tres pasadas de `556b929` y tres de la rama, la mediana es la misma (de 10,0 a 11,1 ms), y cada palabra cuesta lo mismo: de 461 a 466 millones de instrucciones en la base y de 463 a 472 aquí.
  - Lo que sobra lo pone el Mac: hay palabras enteras a 200 ms por letra con las mismas instrucciones.
  - Ahora de cada letra vale su mejor vez, y aparte se vigilan las instrucciones, que no dependen de la carga. El tope sigue en 16 ms. Con las medidas guardadas de las quince pasadas anteriores, catorce habrían pasado con las tres primeras palabras; la otra habría seguido hasta nueve.
  - Con mucha carga, una espera de 10 ms metida a propósito salió «sin comprobar» y no como fallo.

| Qué, en `a77e39c` | Resultado |
| --- | --- |
| `swift test` entero | 2.055 pruebas, todas pasan |
| Autotest completo en Release | 707 comprobaciones, ningún fallo. Sin comprobar, las dos de antes |
| `Scripts/build.sh Release` | Compila sin avisos de Swift. La de publicar no se ha repetido |

Midiendo salieron dos fallos más de la parte `search`, una vez cada uno. Dependen de esperas fijas y no se han tocado:

- «teclear seguido pide sugerencias una sola vez», con una compilación a la vez;
- «sin resultados mientras se escribe, en Apple Music».

## Pendiente

- **Al fusionar `fase-9-paginas` y `fase-9-reproductor`,** que no entran aquí:
  - **Arrastrar y reordenar en una lista ordenada o filtrada.** `places(of:)` y `shownList` tienen que contar sobre la lista que se ve, no sobre la que llegó. Reordenar una playlist solo tiene sentido en su propio orden y sin filtro.
  - **La cápsula con Artistas a dos columnas.** El sitio que mide es el de toda la página, no el de la columna derecha: hay que mirarla con la ventana estrecha y con la cola abierta.
  - `SelectedTrack.swift`: la página de la que se leen las canciones es `shownArtist ?? page(for: entry)`, y sobre ella, lo que se ve. `PageListing.swift`: `.libraryArtist` va con los que no tienen lista que ordenar.
  - Los nombres nuevos: `QueueDisplay` y `RepeatDisplay`, y nada de `%d` en los textos.
- **La app real y la cuenta: nada de esto se ha probado con ellas.** Lo primero que mirar es lo que escribe: fijar, desfijar y trasladar carpetas ([barra](fase-9-barra.md)), y «Deshacer» y quitar videoclips ([acciones](fase-9-acciones.md)).
