# Fase 8: integración

Rama `trabajo/fase-8-integracion`, desde `fase-8-interfaz` (`952d9a5`). Junta nueve ramas que se hicieron a la vez y el icono. Cada una tiene su documento; aquí solo está lo que ha pasado al unirlas.

## Qué se ha fusionado

| Pieza | Rama | Hasta | Fusiones |
| --- | --- | --- | --- |
| [Auditoría](fase-8-auditoria.md) | `trabajo/fase-8-auditoria` | `4f8baac` | `b559bb5`, `298ca40`, `0b2532f` |
| [Reproductor y cola](fase-8-reproductor.md) | `trabajo/fase-8-reproductor` | `6019752` | `11149e7`, `d02fd9a`, `c715048` |
| [Canciones, álbum y artista](fase-8-paginas.md) | `trabajo/fase-8-paginas` | `8449b8d` | `8390c8b` |
| [Barra lateral](fase-8-barra-lateral.md) | `trabajo/fase-8-barra-lateral` | `f53ff82` | `62f92bf`, `bd9fe96` |
| [Carátulas animadas](fase-8-caratulas-animadas.md) | `trabajo/fase-8-caratulas` | `70a0419` | `5b2f6ac`, `de9b4ed`, `fd9ef41`, `68881a2` |
| [Lo destacado del artista y el menú de las canciones](fase-8-artista.md) | `trabajo/fase-8-artista` | `7a1e61e`, y sus fusiones de ensayo `1793a0e` | `875a27f` |
| Ámbito de la búsqueda y ⇧⌘0 (en la [auditoría](fase-8-auditoria.md)) | `trabajo/fase-8-busqueda-ambito` | `35f3a6c` | `9fc5bb3`, `5fc767f` |
| [La letra](fase-8-letra-relleno.md) | `trabajo/fase-8-letra-relleno` | `26f8136` | `1b95382`, `23b3216` |
| [Videoclips](fase-8-videoclips.md) | `trabajo/fase-8-videoclips` | `329db80` | `0ce9781` |
| [Minirreproductor](fase-8-minirreproductor.md) | `trabajo/fase-8-minirreproductor` | `956b8d6` | `a8d31a8` |
| [Icono](../../design/icono/README.md) | `diseno/icono` | `e8276c1` | `a602b10` |
| Bloqueo al acabarse una canción; [descargas](../DESCARGAS.md) (solo la investigación) | `fase-8-interfaz` | `92f4290` | `56dd128`, `7d2d8cd` |

## Cómo se han resuelto los choques

Cada rama manda en su zona. Donde dos pedían cosas distintas:

| Dónde | Qué pedía cada una | Qué ha quedado |
| --- | --- | --- |
| Cola y letra | Auditoría: columna lateral del sistema. Reproductor: panel propio y barra que se aparta | La columna del sistema con la cola del reproductor dentro. La barra va sobre toda la ventana y no se mueve; desde la [fase 9](fase-9-reproductor.md) se centra en la página |
| Posición a pantalla completa | Auditoría: `Slider`. Reproductor: línea propia que no salta si cambia la canción | El `Slider` con la regla del reproductor (`PlaybackScrub`) |
| Carátula del álbum en VoiceOver | Páginas: oculta. Carátulas: «Carátula de X» | «Carátula de X», con vídeo o sin él |
| Cabecera del artista | Páginas: estrella y botón de reproducir. Carátulas: vídeo y fondo oscurecido | Todo. El fondo oscurecido cubre también los botones |
| Artista sin foto | Base: página de estantes. Páginas: cabecera sin foto | La de páginas |
| Tarjetas | Auditoría: crecen con el texto. Barra lateral: apaisadas en los videoclips. Carátulas: las mezclas se mueven | Las tres cosas; el vídeo usa la forma de su tarjeta |
| Animaciones | Auditoría y páginas traían cada una su `Motion.swift` | Uno solo, el de la auditoría, con el cambio de símbolo de páginas |
| Clic en la carátula de la barra | Letra: pantalla completa. Mini: el minirreproductor | Primero, el minirreproductor. Desde la fase 10, [«Ahora suena»](fase-10-ahora-suena.md): lo ha pedido el dueño |
| La columna debajo de la pantalla completa | Letra: sigue abierta. Búsqueda: no cerrarla si se sale deprisa. Aquí: un segundo estado | Lo de la letra. Con la columna quieta, lo demás sobra |
| Menú de una canción | Auditoría, páginas, cola, barra y artista tenían el suyo | Uno solo, el de la rama del artista |
| Menú Controles | Cada rama añadía órdenes | Once órdenes, y las de la canción seleccionada en su propio menú, «Canción» |
| Videoclips y cola | Un vídeo no cabe en la cola de canciones | Se abren en su ventana. Al reproducir una lista, la cola se los salta |
| Arrastrar la posición en el minirreproductor | Traía el `SliderScrub` antiguo | El mismo `PlaybackScrub` que la barra: no salta si ya suena otra canción |
| Repintados al abrir un panel | Auditoría: tope holgado. Letra: ninguno | Ninguno: al abrir la cola, la letra o la pantalla completa la página no se evalúa |
| Doble clic en la cola | Páginas proponía `DoubleTapDetector` para los gestos de la cola antigua | No hace falta: la cola es una `List` y el doble clic es el del sistema, con el plazo del usuario |

## Fallos que solo salían al juntarlas

| Fallo | Causa | Arreglo |
| --- | --- | --- |
| Cerrar y abrir la cola en menos de 0,3 s la cerraba sola, o dejaba la columna abierta y vacía | `.inspector` escribe en su `Binding` al acabar cada animación | `PanelPresentation`, con pruebas |
| Reabrir una cola de 2.000 recorrida hasta el final paraba la app 6 s y gastaba 1 GB | La `List` saltaba al principio mientras se abría la columna y el sistema medía todas las filas | La cola vuelve al principio al cerrarse. Comprobación nueva en el autotest: menos de un segundo; tarda unos 50 ms |
| Abrir la letra a pantalla completa recolocaba toda la página de debajo | La columna se cerraba y la página se ensanchaba | La columna se queda. Hasta ver la letra, de 117 a 75 ms |
| Al cambiar de cuenta quedarían las estrellas de la anterior | Favoritos es de páginas y el olvido de la cuenta, de la barra lateral | `FavoriteFeed.reset()` tras vaciar la biblioteca, con prueba |

| Al abrir la cola o la letra, un álbum se evaluaba más de veinte veces | Las páginas leían el ancho exacto, que cambia en cada fotograma | `\.pageBreakpoints`: solo avisa al cruzar un corte. Ahora, cero |
| Los títulos de las estanterías no coincidían con las tarjetas | El margen, puesto dos veces | `4d364a3`. Lo trajo una fusión de ensayo; ninguna rama lo tenía |
| La carátula de la barra no respondía durante la carga | El velo de carga, que es una vista de AppKit, se quedaba los clics | `LoadingVeil` ya no los recibe. El fallo era anterior; lo descubrió el clic que abre el minirreproductor |
| Cambiar el volumen fallaba en una prueba | Videoclips y reproductor lo ponían cada uno por su lado | Una sola función |

Lo de la letra a pantalla completa viene de la rama de la auditoría. No se veía porque el autotest no contaba los repintados en Release hasta `952d9a5`.

## Tamaño del texto

La cola, la barra del reproductor, las tarjetas y la barra lateral crecen ya hasta el 200 %, como las páginas y la letra. La cola se ensancha como la letra. Las listas dejan debajo el alto real de la barra (`@PlayerClearance`).

Los iconos de la barra lateral y de la cápsula no crecen: la lista del sistema les guarda una columna fija y taparían el nombre, y en la cápsula no caben a 760 puntos. Al 100 %, la barra lateral sigue el tamaño elegido en Ajustes del Sistema.

Tampoco siguen el texto, o no del todo:

- **La estrella de una fila** crece hasta una vez y media. Su hueco es el margen de la fila, que no crece: más grande pisaría el número o la carátula. Vista al 200 % en un álbum y en una playlist.
- **El botón de reproducir de una tarjeta y las flechas de una estantería** no crecen. Van sobre la carátula, que tampoco crece, y no acompañan a ningún texto. Solo salen con el ratón encima: no se han visto al 200 %.
- **El símbolo de una carátula que falta** va a la medida de la carátula.

La flecha junto al título de una estantería sí lo sigue.

## Pegamento

- Orden «Favorito» en el menú Controles, para la canción seleccionada. Sin atajo, como en Música.
- En el autotest, Álbumes y Canciones son ahora las filas 8 y 9 de la barra lateral. La barra del reproductor tiene diez botones: AirPlay se oculta y «…» es un menú.
- `SidebarElement` es el lector de accesibilidad de la barra lateral: el de páginas se llamaba igual.
- La posición que lee VoiceOver en la barra ya se calculaba con la hora del repintado: no hacía falta tocarla. La «x» de cada fila de la cola tampoco existe: se quita con el menú, Suprimir o deslizando.
- El autotest de carátulas espera a que el árbol de accesibilidad esté montado antes de comparar.

Comprobaciones que ya no están, y por qué: las de arrastrar y quitar en la cola antigua (las sustituyó el reproductor al pasar a `List`), la del artista sin foto (páginas).

### El autotest

- **Una app a pantalla completa delante dejaba la ventana en otro espacio**, y macOS no la pintaba: 44 fallos sin relación con el código. Aparcado, `UIPreview` es ahora una app accesoria desde antes de crear la ventana, y así nace en el espacio que se ve. Si aun así no está, acaba enseguida con un solo mensaje y código 2.
- Que otra ventana tape la suya ya no cuenta, si está aparcado: lo simulan las propias comprobaciones.
- Saber si una página se ha pintado ya no depende de un registro con tope, que en la pasada entera se llenaba.
- Los clics de la letra fijan el texto al 100 % por su cuenta.

## Excepciones de AppKit en la interfaz

| Dónde | Para qué |
| --- | --- |
| `Support/WindowVisibility.swift` | Saber si la ventana se ve, para no trabajar tapada |
| `Support/DoubleTap.swift` | El plazo del doble clic elegido por el usuario, la hora del clic y las teclas que lleva (⌘ y ⇧, para elegir varias canciones) |
| `Support/ListFocus.swift` (`onSelectAll`) | El nombre de la orden «Seleccionar todo» del menú Edición: SwiftUI no tiene otro |
| `Support/SelectionInk.swift` | Los colores de lo elegido en una lista, con el teclado en ella o sin él: SwiftUI solo los da dentro de `List`. Desde la [fase 9](fase-9-paginas.md). Y el de las filas alternas de Canciones, que solo da dentro de `List` y `Table` |
| `Pages/SongsPage.swift` (`SongPlace`) | Saber qué fila de Canciones se aprieta antes de que el clic llegue a la ventana. Desde la [fase 10](fase-10-tabla-canciones.md) |
| `Support/DockMenu.swift` y `PrestoAppDelegate.applicationDockMenu` | El menú del icono en el Dock: SwiftUI no tiene con qué ponerlo |
| `Support/TextSize.swift` (`TextSizeAlternateKey`) | ⇧⌘0 en cualquier distribución de teclado |
| `Components/MenuCommand.swift` e `Info/InfoModel.swift` | «Copiar enlace»: el portapapeles |
| `Search/SearchPage.swift` (`ScopeSegments`) | El selector de dónde se busca a la medida del texto: el `Picker` segmentado de SwiftUI no crece |
| `Player/PlayerCommands.swift` | Órdenes que ceden ante un campo de texto |
| `Player/EqualizerIcon.swift` | Animar el ecualizador en Core Animation, sin repintar. Recibe un `Color` y lo convierte para la capa |
| `Artwork/AnimatedArtwork.swift` y `ArtworkPipeline.swift` | La capa de vídeo y las imágenes ya decodificadas |
| `Artwork/ArtworkView.swift` y `Lyrics/ArtworkBackdrop.swift` | `NSImage`: es lo que entrega Nuke en macOS. La primera la pinta y la segunda saca de ella los colores del fondo |
| `Lyrics/TitlebarControls.swift` | Los controles de la letra a pantalla completa junto a los semáforos: accesorios de la barra de título. Desde la [fase 9](fase-9-letra.md) |
| `Lyrics/Covered.swift` (`CoveredFocus`) | Quitar el foco del teclado a lo que tapa la letra a pantalla completa, y devolverlo al cerrarla. Desde la fase 9 |
| `Video/VideoSurface.swift`, `VideoPlayerModel.swift` | Colocar en la ventana la vista web del vídeo, que crea el módulo `VideoEngine` |
| `MiniPlayer/WindowLevelSetter.swift` | Mantener el minirreproductor delante |
| `MiniPlayer/FullScreenButton.swift` | Que el botón verde del minirreproductor abra el reproductor a pantalla completa. Desde la [fase 10](fase-10-mini.md) |
| `Components/MarqueeText.swift` (`MarqueeGlide`) | Mover un título que no cabe en Core Animation, sin que la app calcule cada fotograma. Desde la fase 10 |
| `Support/SystemAppearance.swift` | Si el sistema está en claro o en oscuro, aunque la ventana del minirreproductor diga otra cosa. Desde la fase 10 |
| `MiniPlayer/TitleBarReader.swift` | Lo que mide la barra de título, para que el contenido llegue hasta arriba. Desde la fase 10 |
| `MiniPlayer/MiniPlayerView.swift` (`TabReader`) | Saber si el foco ha llegado con el tabulador. Desde la [fase 9](fase-9-reproductor.md) |
| `Navigation/SidebarFoldsInPlace.swift` | Que la ventana no crezca al volver la barra lateral. Desde la fase 9 |
| `Snapshot/WindowSnapshot.swift` | Las capturas |
| `AppCore/PrestoScene.swift` (`PrestoAppDelegate`) | El delegado de la app: capturas y mediciones, cerrar la última ventana y volver a abrirla. `App/PrestoApp.swift` solo lo conecta |
| `AppCore/Player/AppPresence.swift` (fase 9) | Saber si se ve alguna ventana y cuándo despierta el Mac, para corregir la posición. No dibuja nada; el motivo, en [fase-9-motor.md](fase-9-motor.md#appkit) |
| `AppCore/Measure/*` | Herramientas de medida: buscan la ventana, la minimizan y cambian de app. No corren en el uso normal |

## Verificación

El 30-12-2026, en macOS 27.3, todo en segundo plano y sin reproducir música.

| Qué | Resultado |
| --- | --- |
| `swift test` | 1179 pruebas, todas pasan |
| Autotest completo en Release, dos pasadas | 474 bien y 1 fallo; 473 bien y 2 fallos |
| `Scripts/build.sh Release` | Compila y firma |
| La app real, abierta con `open -g`, con datos vacíos y la edición apagada | 8 de 8 veces con ventana a la vista, sin quitar el foco y sin cierres inesperados |
| Capturas de `UIPreview`: Inicio, álbum, artista, canciones, cola y letra | Vistas a 1326 × 826 y 760 × 480. También a 900 con panel, y al 150 y 200 % |

Los fallos del autotest dependen del momento:

- **«Cada tecla enseña la biblioteca enseguida (mediana bajo 16 ms)»**, en las dos: 18,7 y 18,3 ms. A solas, 17,5, 12,1 y 10,6 ms: pasa dos de tres. Son cinco teclas y un tope muy justo; hay que medirlo con el Mac tranquilo.
- **«Playlist: la duración no se mueve»**, en una: compara píxel a píxel dos capturas. A solas, tres de tres bien. No se sabe qué cambió.

La app sin ventana que se vio una vez no ha vuelto a salir. Con `UIPreview` se ha comprobado una causa posible: otra app a pantalla completa. Con la app real no se ha probado.

## Arreglos tras la verificación independiente

Rama `trabajo/fase-8-arreglos-verificacion-2`, desde `b83ceab`. Los del vídeo, el minirreproductor, la letra y la caché de imágenes van en `trabajo/fase-8-arreglos-verificacion`. Cada arreglo tiene una prueba que falla sin él, menos los colores, que se han comparado con capturas de antes y después en claro y en oscuro.

| Qué pasaba | Cómo queda | Commit |
| --- | --- | --- |
| Al cerrar la sesión, Buscar seguía con lo escrito y lo encontrado por la cuenta anterior | Se vacía con lo demás | `e510da1` |
| Las estanterías volvían al principio al regresar a una página | Un solo desplazamiento horizontal, `HorizontalScroller`, que recuerda dónde estaba | `70a0688` |
| La edición quedaba encendida al medir vídeos y carátulas animadas | `PRESTO_VIDEO_CHECK` y `PRESTO_MOTION_CHECK` la apagan. Una prueba busca en el código los modos que falten | `cb53bcf` |
| La misma sección tenía dos nombres | «Añadido recientemente» y «Vídeos musicales» en toda la interfaz | `eee8bb8` |
| No se sabía si un álbum o una playlist eran favoritos | Se pregunta a Apple por los que se ven, como con las canciones | `5e5ef8a` |
| La cabecera de un álbum y de una playlist no tenía estrella ni menú | Los tiene, junto a «Reproducir» | `e7f756a` |
| El botón de añadir el último lanzamiento no se enteraba de lo hecho en su menú | Mira la biblioteca cada vez que cambia | `9ca1d07` |
| VoiceOver decía que algo era favorito antes de que Apple lo aceptara | Lo dice al aceptarlo; si falla, sale el aviso de siempre | `a1daceb` |
| Sin menú contextual: artistas, vídeos, Buscar mientras se escribe, fijados y, sin edición, las playlists de la barra lateral | El de siempre, con las órdenes que ya había. Lo que no pregunta nada es además una acción de VoiceOver | `97b70ba` |
| Colores de AppKit donde SwiftUI tiene los suyos | `.windowBackground` y `Color.accentColor` | `d3bc7ed` |
| La migración a la v4 solo se probaba desde una base sin biblioteca | Prueba desde la v3 con datos | `0fb9170` |
| Al 200 %, la estrella de una fila se quedaba en 10 puntos | Crece hasta una vez y media: ver «Tamaño del texto» | `36919c9` |
| «Añadido recientemente» salía cortado en la barra lateral | La columna mide 238 puntos, y 260 con los iconos grandes del sistema: cabe marcada y con las barras de desplazamiento siempre a la vista. Desde la fase 10 mide 208, como la de Música, y el final se corta. A 760 quedan 522 para la página, y 252 con la cola abierta | `728dc77` |
| Un vídeo de una lista se editaba como si fuera una canción | Va a las playlists como vídeo. Añadirlo a la biblioteca, quitarlo y marcarlo ni se ofrecen ni se envían | `d11e3fa` |
| Un diálogo de edición abierto seguía ahí al cambiar de cuenta | Se cierra y se descarta lo escrito | `520e4dd` |

`swift test`: 1215 pruebas, todas pasan. El autotest entero, en segundo plano y en Release, pasa salvo tres cosas:

- «Cada tecla enseña la biblioteca enseguida»: 24,1 ms de mediana, con el Mac en bajo consumo y muy cargado. Es la medida justa de antes y no se ha repetido en calma.
- La línea de progreso de la letra: otra ventana tapaba la de la prueba. Repetida la parte `lyrics`, 53 de 53.
- Las carátulas animadas: en bajo consumo no se mueven, a propósito, y la parte `motion` no lo tiene en cuenta. Repetida sin bajo consumo, 53 de 53.

No se han probado los clics ni los atajos que exigen la app delante.

**Sin comprobar con la cuenta:** los favoritos de álbumes, playlists y artistas. La petición es la de las canciones con otro tipo, y está probada con respuestas inventadas. Tampoco se han oído con VoiceOver los anuncios ni las acciones nuevas.

**No se ofrece:** añadir un vídeo a la biblioteca ni marcarlo, porque no se ha probado cómo lo pide Apple; compartir un artista desde su tarjeta, porque la orden no sabe su dirección; y ningún menú en los términos sugeridos al buscar, que no son nada que se pueda reproducir ni guardar.

## Cierre

Rama `trabajo/fase-8-cierre`. Junta lo que faltaba y arregla lo que solo se veía con todo dentro.

| Pieza | Rama | Hasta | Fusión |
| --- | --- | --- | --- |
| [Ajustes](fase-8-ajustes.md) | `trabajo/fase-8-ajustes` | `d7678bc` | `b24323b` |
| Arreglos del vídeo, el minirreproductor, la letra y la cola | `trabajo/fase-8-arreglos-verificacion` | `4487eb0` y `897c55f` | `b39b5a6`, `3f841a0` |
| [Remates](#remates-tras-la-verificación-de-ejecución) | `trabajo/fase-8-remates` | `1f10386` | `ed8d45b`, sin choques |

### Cómo se han resuelto los choques

| Dónde | Qué pedía cada una | Qué ha quedado |
| --- | --- | --- |
| Tokens de la cuenta | Ajustes: su sesión por debajo. Barra lateral: vigilar los cambios | Las dos cosas, una encima de otra: cerrar la sesión en Ajustes va por el mismo camino que cuando la cierra el sistema |
| Menú de las playlists de la barra lateral | Ajustes: que no se ponga ni se quite al apagar la edición. Los arreglos: que salga también sin edición | El de los arreglos, que ya cumple lo otro |
| Esquina de la barra de herramientas | Los arreglos: la «×» de la letra a pantalla completa. Aquí: el botón de rendimiento, solo si se pide | La «×» con la letra; si no, el botón o su hueco. Siempre hay un elemento, que mantiene el alto de la barra |
| Bajo consumo en las pruebas | Cada rama tenía su forma de fijarlo | Solo `MotionSettings.lowPowerOverride` |
| Montar vistas en las pruebas | Dos clases `Mounted` | Una, que apaga la accesibilidad del proceso cuando ya no la usa nadie |

### Qué se ha arreglado

| Qué pasaba | Cómo queda | Commit |
| --- | --- | --- |
| Ajustes cambiaba entre dos editores de la biblioteca y volvía a montar la página | Un solo `LibraryEditor`, que mira el interruptor en cada orden. Los menús y las estrellas se enteran solos | `cc3bdd3` |
| **Con la cola abierta y la pantalla apagada, la app se cerraba** al quedar una canción pendiente | El hueco bajo la última fila ya no cuenta para el alto mínimo del panel ([detalle](#cierre-inesperado-con-la-cola-abierta)) | `6772f76` |
| Al cerrar la sesión, la cola y la letra se quedaban abiertas y vacías, y los menús no dejaban cerrarlas | Se cierran. Si la música sigue, no se tocan. Lo abierto siempre se puede cerrar desde el menú | `f17ec1d` |
| Lo mismo en el minirreproductor, esté o no abierta la ventana principal | Su panel también se cierra. El aviso le llega por `PlayerBarModel.accountForgotten()` | `f9ce79d` |
| La pregunta de cerrar sesión no decía que la música se para y que se borran las imágenes | Lo dice, en los dos idiomas | `9c86002` |
| La foto del artista salía oscurecida entera y con un corte arriba | Solo se oscurece detrás del nombre | `713294f` |
| El icono de la fila elegida de la barra lateral no se veía con el foco en ella | Blanco sobre el color de énfasis | `89eb930` |
| La cola se quedaba en su título, sin seguir a la canción, si cambiaba dos veces casi a la vez | Mira cuatro veces en 1,2 s si se ha quedado ahí y repite el salto | `da48b65`, `8afa82d` |
| El botón del panel de rendimiento salía siempre | Solo con `PRESTO_DEBUG_PANEL=1`. ⇧⌘D sigue en Visualización | `99e416a` |
| Comentarios, pruebas y el plan llevaban los recuentos exactos de una biblioteca real | Órdenes de magnitud y cifras inventadas | `342b021` |

Cerrar e iniciar sesión tiene una prueba de extremo a extremo (`SidebarPrivacyTests`): desde Ajustes, con una canción sonando, un vídeo, historial, un diálogo a medias y la cola, la letra o la pantalla completa abiertas. Todo queda vacío o cerrado, y al volver a entrar vuelve la biblioteca y se puede reproducir. Con una sesión de mentira.

### Cierre inesperado con la cola abierta

- **Qué pasaba:** `NSGenericException`, «more Update Constraints in Window passes than there are views in the window».
- **Causa:** para dejar lo siguiente arriba, la lista de la cola pone debajo un hueco que sale de su propio alto. Ese hueco contaba para el alto mínimo de la columna. Con una canción pendiente, el mínimo pasaba en un par de puntos de lo que hay en la ventana: la columna crecía, el hueco con ella, y así más de 1.700 veces.
- **Cuándo:** con la cola abierta, o cerrada hace menos de 60 segundos, que es lo que tarda en soltarse. No hace falta tocar nada: basta con que suene el disco hasta su penúltima canción. Es la misma vista que lleva la app real, aunque ahí no se ha probado.
- **Solo se ha visto con la pantalla apagada y la sesión bloqueada.** Con la pantalla encendida, el autotest hace lo mismo sin cerrarse. No se sabe por qué ahí el bucle se detiene.
- **Protección:** `theRoomBelowDoesNotMakeThePanelTaller` mide el alto mínimo del panel. Sin el arreglo da entre 576 y 776 puntos.

### Verificación

- **`swift test`: 1.303 pruebas en `ed8d45b`**, con los remates dentro. Una pasada, todas bien.
- **Con la pantalla apagada**, la parte `player` del autotest llega al final sin cerrarse. Antes se cerraba siempre. Lo que ahí depende de la accesibilidad falla, porque el sistema no da las ventanas.
- **Autotest en Release**, en `5efc193`: hasta que se apagó la pantalla, 402 comprobaciones bien y un fallo, el conocido de Buscar (20 ms por tecla; el tope es 16). Incluye el reproductor, la cola, las páginas, la letra y el vídeo.
- **Sin una pasada válida en la punta: el texto al 150 y al 200 % en ventanas de 760, y el minirreproductor.** La pantalla se apagó a mitad, y así el sistema no da las ventanas a la accesibilidad. En `9c86002`, antes de la segunda fusión, pasaban. Los últimos arreglos (`8afa82d`, `6772f76` y `f9ce79d`) no se han visto con la pantalla encendida, y tampoco los remates junto con lo demás.
- **La app firmada no se ha abierto**, ni se ha usado una cuenta real.
- **Autotest pendiente de pantalla encendida**, dos pasadas de unos 12 minutos. Desde `Packages/PrestoKit`:

  ```sh
  swift build -c release --product UIPreview
  cp -f .build/out/Products/Release/UIPreview .build/out/Products/Release/UIPreviewCierre
  for i in 1 2; do PRESTO_SELFTEST=1 .build/out/Products/Release/UIPreviewCierre > /tmp/autotest-$i.log 2>&1; echo "código $?"; done
  ```

## Pendiente

Resuelto en la [fase 9](fase-9-integracion.md):

- Con una tarjeta cargando, el botón de pausa ya para la carga ([motor](fase-9-motor.md)).
- La letra a pantalla completa se cierra con un botón junto a los semáforos, y el autotest lo pulsa con el ratón ([letra](fase-9-letra.md)).
- Las carátulas de playlists subidas por el usuario se renuevan al caducar y se guardan reducidas ([carátulas](fase-8-caratulas-playlists.md)). Sin probar con la cuenta.

Sin resolver:

- **Descargas.** Falta la prueba que exige reiniciar el Mac: [DESCARGAS.md](../DESCARGAS.md).
- **`PRESTO_SELFTEST_FRONT=1` con el ejecutable suelto** no pone la app delante, y lo que lo necesita se salta diciendo «Todo correcto». Hay que convertir ese salto en un fallo, y hacer esas pasadas desde un `.app` abierto con `open`.
- **El autotest comparte preferencias y sitio** con cualquier otra copia que se llame igual: dos a la vez se estorban. Aquí se ha lanzado con otro nombre de ejecutable. Debería usar siempre un dominio propio y desechable, y una posición que no coincida.
- **Tamaño del texto.** El panel de rendimiento no lo sigue.
- **Reabrir la columna mientras se cierra** espera a que el sistema acabe, unos 0,3 s.
- **La app real** con música y videoclips: no se probó en esta rama. Después, sí: [fase-9-prueba-real.md](fase-9-prueba-real.md).

### Para la ronda de optimización

Sin medir en esta rama, porque el Mac estaba cargado. De la rama de la letra, en millones de instrucciones por segundo:

- Cualquier animación viva en la ventana completa cuesta unos 165, frente a 45–56 en una vista mínima. De la diferencia, unos 60 son la `List` de la barra lateral (una lista cualquiera de 14 textos cuesta lo mismo), entre 15 y 50 la página y unos 18 la cápsula.
- `compositingGroup` no cambia nada. `drawingGroup` baja las instrucciones pero dobla los milisegundos.

Lo demás que hay que medir está en el documento de cada rama.

## Remates tras la verificación de ejecución

Rama `trabajo/fase-8-remates`, desde `342b021`. Con esto quedan cerrados, de «Pendiente», las tarjetas a 760 × 480 y `PlayerBarOverlay.trailingInset`.

| Qué pasaba | Cómo queda | Commit |
| --- | --- | --- |
| A 760 × 480 con la cola abierta, las tarjetas de recomendaciones se aplastaban y el texto caía sobre la carátula | Tienen un ancho mínimo que crece con el texto. Si no caben dos, hay una columna, y el texto se queda debajo. Las de imagen vertical lo siguen llevando encima, como en Música | `20046ab` |
| Al 200 %, el selector del buscador seguía a 13 puntos y el texto de ayuda se cortaba a media letra | El control del sistema con la letra pedida, o un menú si no caben los dos nombres. El texto de ayuda lo pinta la página y acaba en puntos suspensivos | `b3e6a49`, `6518ade` |
| Parecía que la cuenta tapaba la última fila de la barra lateral | No la tapaba. Lo vigilan una prueba y el autotest | `7c2fee2` |
| `PlayerBarOverlay.trailingInset` siempre valía cero | Fuera, con su prueba | `ca699e0` |
| El doble clic que reproduce, el selector de dónde se busca, Escape en la letra a pantalla completa y el avance del relleno solo los miraba el autotest | Una prueba de cada uno en `RequestedBehaviorTests` | `0c081a9` |
| Una medida que empezaba en un hilo y acababa en otro con la misma dirección podía cerrar la app: restaba dos relojes que no eran del mismo hilo | El hilo se reconoce por su número, que no se repite, y si el reloj de llegada va por detrás no hay dato. Repasado el resto de `Sources/Metrics` | `4f9e374` |

### Pruebas que dependían de lo cargado que estuviera el Mac

- **La lista que llega tarde de la cuenta anterior** ya no llega «a los 0,3 s»: la prueba retiene la respuesta y la suelta con la nueva en pantalla (`Gate`, en `AppCoreTests/Support.swift`).
- **Las esperas de `AppCoreTests`** cuentan vueltas y no segundos. Cada una pasa por la cola menos urgente, porque la sincronización va con poca prioridad.
- **Las lecturas de la biblioteca** se vigilan por sus consultas y sus instrucciones de SQLite, que salen siempre iguales. El tope de 60 ms solo se mira con `PRESTO_MEASURE=1`.
- **El relleno de la letra** falla sin tumbar el proceso.
- **Las pruebas que miran un elemento por su posición** en lo que devuelve la app comprueban antes cuántos hay. Si faltan, falla esa prueba y las demás siguen.
- **Las capturas que compara el autotest** se repiten si el sistema las da a menos resolución.
- **«Cada tecla enseña la biblioteca enseguida»** mantiene sus 16 ms. Al lado se mide un trabajo fijo, y si el exceso se explica por lo despacio que va el Mac sale «sin comprobar».

Lo que sale «sin comprobar» no cuenta como fallo ni como acierto: el autotest dice al final cuántas hay, y hay que repetir la pasada.

### Visto y sin arreglar

- ~~Otras esperas de cinco segundos en `VideoCoordinatorTests` y `LivePagePlaybackTests`, y la espera fija de `theLatePinsPageOfThePreviousAccountIsNotSaved`.~~ Resuelto en la [fase 9](fase-9-integracion.md): reloj de mentira, compuertas y, donde queda un plazo de verdad, más holgado.
- **A 760 con la cola abierta y al 200 %**, los títulos se parten a media palabra: «Busc-ar», «Recomenda-ciones».
- **Con la pantalla bloqueada**, la parte `pages` del autotest falla en cuatro comprobaciones, igual que antes de esta rama: el sistema no avanza las animaciones.
