# Fase 8: «Obtener información»

Rama `trabajo/fase-8-info-cancion`, desde `9c86002`. Música enseña los datos de una canción con ⌘I; Presto no tenía nada parecido. Ahora sí, de solo lectura.

## Qué hace

- **De qué:** una canción, un vídeo musical, un álbum o una playlist. De un artista, una emisora o una tarjeta que lleva a una lista no hay información, y la orden no sale.
- **Desde dónde:** el clic derecho y el «…» de cualquier fila o tarjeta, y el menú Canción de la barra de menús, con ⌘I. Va siempre la última, separada, con el símbolo `info.circle`.
- **⌘I** informa de la canción elegida. Sin ninguna elegida, del álbum o la playlist que se ve. Si tampoco hay, sale apagada.
- **El panel** es una hoja de la ventana: carátula, título, los datos por grupos, el enlace y «Copiar enlace». Se cierra con su botón, con Intro o con Escape.
- Se abre en el acto con lo que ya sabe la fila y se completa cuando se ha leído lo guardado. Si entretanto se cierra o se pide otra cosa, esa respuesta ya no vale.
- Al cambiar de cuenta se cierra: lo que dice de la biblioteca es de la anterior.

Lo que no se sabe no sale: ni la fila, ni el grupo, ni un «desconocido».

## De dónde sale cada dato

**No hay ni una petición nueva a Apple**, y ninguna existente pide más campos. `InfoMapper` lee la biblioteca local y las páginas ya guardadas en la caché; las pruebas comprueban que el servidor de mentira no recibe nada.

| Dato | Canción | Álbum | Playlist | De dónde |
| --- | --- | --- | --- | --- |
| Título, artista, carátula, explícito | sí | sí | título, autor y carátula | La fila o la tarjeta |
| Álbum, duración | sí | duración | duración, con su página delante | La fila, la página o la biblioteca |
| Pista y disco | sí | — | — | La biblioteca o la página guardada de su álbum |
| «3 **de 12**» | con la página del álbum guardada | — | — | Las canciones de **su disco** en esa página |
| Canciones | — | sí | sí | La página, la biblioteca o el catálogo guardado |
| Género | sí | sí | — | La biblioteca; si no, la página guardada |
| Publicación | la suya si está en la biblioteca; si no, la del álbum, en «Edición» | sí | — | Igual |
| Sello, copyright | sí | sí | — | La página guardada del álbum |
| UPC, calidad de audio | — | sí | — | La página guardada del álbum |
| Fecha de adición | — | sí | sí | La biblioteca |
| Última modificación | — | — | sí | La biblioteca o la página guardada |
| En tu biblioteca, favorito | sí | sí | sí | El menú de la biblioteca |
| Enlace | sí | sí | sí | El mismo de «Compartir» |

El UPC y la calidad de audio ya llegaban con la página de cada álbum, pero no se decodificaban: se han añadido a `Album`.

### Lo que se ha evitado decir mal

- **«3 de 12» con el total del álbum.** La numeración empieza en cada disco, así que se cuentan las canciones del suyo. Y `trackCount` de un álbum de la biblioteca solo cuenta las que hay en ella (en `me-library-album-detail.json` dice 2, y el mismo álbum en el catálogo, 10): de ahí no se toma.
- **La fecha del álbum como si fuera la de la canción.** Pudo salir antes como sencillo. Va en el grupo «Edición», y solo si de la canción no se sabe la suya.
- **El género de una recopilación** no se le pone a sus canciones.
- **Una duración total a la que le faltan canciones:** no se da.
- **Los totales de una página a medio cargar.** Una playlist larga llega página a página, y sin red se queda en lo guardado. `DetailHeader.hasAllTracks` dice si la lista está entera; si no lo está, ni se cuenta ni se suma, y el número de canciones sale de la página guardada, que trae el de Apple. El panel no se rehace si el resto llega con él abierto: al volver a abrirlo ya sale la duración.
- **«Apta»:** sin la marca de explícito no se sabe si lo es o si nadie la ha clasificado. Solo se dice «Explícito».
- **La calidad del álbum como si fuera la de la canción:** en la canción no sale.

### Lo que pedía el encargo y no se puede sin una llamada nueva

- **Compositor e ISRC.** `Song` sabe decodificarlos, pero ninguna página los pide: `FieldSet.cards` no los incluye y las canciones de la biblioteca no los traen (están en `catalog-song.json`, no en `me-library-songs.json`). La única respuesta que los guarda es la que usa la letra para buscar en el catálogo una canción de la biblioteca de la que no se sabe el número, casi ninguna: no merecía un camino aparte.
- **Calidad de audio de una canción:** por lo mismo.
- **Fecha en que se añadió una canción.** Apple no la da: las respuestas de la biblioteca solo la llevan en álbumes y playlists. De las canciones se guarda su orden, no la fecha.

**Propuesta:** al abrir el panel, pedir la canción entera (`APIRequest.catalogSong`, ya escrita y sin usar). Una petición, solo al usar la orden, y daría compositor, ISRC, calidad y fecha propia. El panel ya admite que lleguen después. Los **créditos** completos (músicos, producción) van en otra dirección que no se ha investigado.

## Componentes

La interfaz, toda SwiftUI del sistema: `.sheet`, `Form` agrupado, `LabeledContent`, texto con `textSelection` y `ToolbarItem(placement: .confirmationAction)`. Lo único propio de la vista es la altura inicial de la hoja: una hoja no pregunta cuánto mide el contenido de un formulario, así que se calcula a partir del número de filas, con un tope de 600 puntos para que quepa en una pantalla de 800. Con la barra del botón, la hoja mide como mucho 665 puntos al 100 % y 680 al 200 % (medido en las capturas). Si no cabe, se desplaza.

**AppKit:** solo `NSPasteboard`, en `InfoModel`, para «Copiar enlace». SwiftUI no tiene cómo escribir en el portapapeles desde un botón cualquiera, y es lo mismo que ya hace el «Copiar enlace» de `MenuCommand.swift`.

Sin usar no cuesta nada: la hoja se crea al abrirla, y hasta entonces solo hay un modelo vacío.

## Accesibilidad

- VoiceOver lee cada dato como una sola cosa, con su nombre y su valor, y como texto. Los títulos de grupo y el de arriba son cabeceras; la carátula, decorativa, está oculta.
- Al copiar el enlace se anuncia «Enlace copiado».
- El texto sigue el tamaño propio de la app. La hoja se ensancha la mitad que él (460, 575 y 690 puntos al 100, 150 y 200 %) y los valores largos pasan a otra línea.
- Colores del sistema: visto en claro y en oscuro.

## Pruebas

- `PrestoUITests/InfoTests.swift`: qué campos salen con qué datos, el panel de verdad, la orden en los menús, su ⌘I en el menú Canción y que la ventana lleva la hoja (en una ventana de prueba que se la queda sin enseñarla).
- `AppCoreTests/InfoTests.swift`: qué añaden la biblioteca y las páginas guardadas, sin red.
- `MusicAPITests/PageDecodingTests.swift`: el UPC, con sus ceros de delante, y la calidad de audio.
- Autotest: `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=info swift run -c release UIPreview`.
- Capturas: `PRESTO_SNAPSHOT=/ruta.png PRESTO_ROUTE=album:3 PRESTO_INFO=track:2 swift run UIPreview`; con `PRESTO_INFO=page`, del álbum; con `PRESTO_INFO_ONLY=1`, solo la hoja.

## Sin comprobar

- **Con la cuenta real.** Todo se ha visto con datos inventados.
- **Las teclas de verdad** (⌘I, Intro y Escape): exigen poner la ventana delante. Está comprobado que la orden está en la barra de menús con ⌘I y qué hace.
- **VoiceOver hablando:** se ha leído el árbol de accesibilidad, no se ha oído.
- Si se cambia el tamaño del texto con el panel abierto, el halo de foco del botón se queda con la medida anterior hasta que se vuelve a dibujar. Abriéndolo ya con ese tamaño no pasa.

## Cómo deshacerlo

Es una pieza suelta. Basta con quitar `InfoMenuItem` de `MenuCommand.swift` y `InfoSheet` de `LibraryMenu.swift`; lo demás (`PrestoUI/Info/`, `InfoMapper.swift` y `completeInfo`) deja de usarse.
