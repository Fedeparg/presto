# Fase 8 — Auditoría de la interfaz frente a los estándares de Apple

Rama `trabajo/fase-8-auditoria`, sobre `fase-8-interfaz`. Equipo: macOS 27.3.1, Xcode 27.3; la app pide macOS 26 como mínimo.

**La regla.** SwiftUI es la base única de la interfaz. AppKit solo entra donde SwiftUI no tiene equivalente, como excepción contada y con su motivo; nunca como alternativa de rendimiento pieza a pieza. Si una pantalla no cumple su tope con SwiftUI, se documenta con su medida y decide el usuario.

**Cómo leer este documento.** Cada afirmación lleva su origen cuando no es evidente:

- **[código]**: leído en este repositorio.
- **[captura]**: visto en una captura real de Presto (con el cristal del sistema) junto a una de Música.
- **[Apple]**: leído en la página enlazada.
- **[prueba]**: comprobado con un programa pequeño aparte o con la autoprueba.
- **[supuesto]**: no comprobado.

**Los apartados 1 a 4 describen la app antes de los cambios de esta rama.** Lo que ya se ha migrado está en el 7. No hay cifras de antes y después: el Mac estaba saturado y no valdrían. Lo que hay que medir está en el 9.

## Resumen

La interfaz **ya es SwiftUI casi entera**. No hay `NSHostingView`, `NSTableView`, `NSCollectionView` ni controladores de AppKit [código]. De AppKit quedan tres vistas puente, dos monitores de eventos, el delegado de la app, el tipo `NSImage` de las carátulas, cuatro colores y la herramienta de capturas.

Lo que se aparta de Apple no es tanto el framework como **los componentes**: hay SwiftUI dibujado a mano donde existe un control estándar (campo de búsqueda, botones de cristal, paneles laterales, panel de depuración) y faltan piezas de cualquier app de Mac (Ajustes, mostrar u ocultar la barra lateral, buscar dentro de una página, restaurar dónde se estaba).

**Qué ha cambiado en esta rama:** la cola y la letra están en la columna lateral del sistema, el panel de rendimiento es una ventana auxiliar, los menús tienen los atajos de Música que se podían poner, hay animaciones y se ha quitado AppKit de la letra, la búsqueda y los fondos.

---

## 1. Inventario por framework

Rutas dentro de `Packages/PrestoKit/Sources/`.

### 1.1 AppKit en la interfaz

| Pieza | Dónde | Por qué se puso | Medida que lo respalde | Equivalente en SwiftUI |
| --- | --- | --- | --- | --- |
| `ScrollWheelSensor`: `NSViewRepresentable`, `NSView` y monitor de `.scrollWheel` | `PrestoUI/Lyrics/LyricsColumn.swift:279` | Saber que quien desplaza la letra es el usuario y no la canción | Ninguna; el comentario dice que SwiftUI no lo distingue con la rueda | `onScrollPhaseChange`: `.interacting` es del usuario y `.animating` del código ([ScrollPhase](https://developer.apple.com/documentation/swiftui/scrollphase)). La página no dice qué da una rueda; da `.interacting`, igual que el trackpad [prueba, macOS 27.3]. **Migrado** |
| `WindowVisibilityReader`: `NSViewRepresentable`, `NSView` y aviso de ocultación | `PrestoUI/Support/WindowVisibility.swift:6` | Parar los relojes con la ventana tapada, minimizada o la pantalla bloqueada | Sí, fase 2: 2,0 ms/s a la vista, 0,2 oculta, 0,0 en pausa | `scenePhase`. La [documentación](https://developer.apple.com/documentation/swiftui/scenephase) no habla de ventanas tapadas en macOS. Avisa al minimizar y al ocultar la app, pero **no al taparla del todo** [prueba]. Se queda |
| `NSApp.sendAction(selectAll)` | `PrestoUI/Search/SearchPage.swift:52` | ⌘F selecciona lo que ya hay escrito | No | Soltar y recuperar el foco: el campo selecciona todo al recibirlo [prueba]. **Migrado** |
| `Color(nsColor:)` | `Support/Glass.swift:8` y `:18`, `Artwork/ArtworkView.swift:68`, `Pages/DetailPage.swift:49`, `Pages/ArtistPage.swift:56` | Fondo de ventana y de control | No | `.background`, `.windowBackground`, `.background.secondary` |
| `NSImage` | `Artwork/ArtworkPipeline.swift:95`, `Artwork/ArtworkView.swift:23`, `Lyrics/LyricsFullScreen.swift:74` | Es lo que entrega Nuke en macOS | No | `CGImage` con `Image(decorative:scale:)` |
| `EqualizerIcon`: `NSViewRepresentable`, `NSView` y cuatro `CALayer` | `Player/EqualizerIcon.swift:6` | Que la animación la haga el servidor de ventanas y la app no trabaje en cada fotograma | Hay cifras del conjunto en la fase 2, pero **no una comparación con SwiftUI** | `Image(systemName: "waveform").symbolEffect(.variableColor)` |
| `PlayerKeyGuard`: monitor de `.keyDown` | `Player/PlayerCommands.swift:39` | Que Espacio y ⌘ con flechas lleguen a los campos de texto y no al reproductor | No; es corrección, no rendimiento | Desactivar los atajos con `FocusedValue` cuando hay un campo con el foco. [supuesto] |
| `NSColor` como parámetro | `Components/TrackRowView.swift:176` | Se lo pide `EqualizerIcon` | No | Desaparece con `EqualizerIcon` |
| `PrestoAppDelegate` | `AppCore/PrestoScene.swift:59` | Arranque de medidas, reabrir la ventana con la pantalla bloqueada, guardar al salir, no cerrar la app con la última ventana | No aplica | No lo hay para guardar al salir ni para la política de la última ventana. SwiftUI lo prevé con `NSApplicationDelegateAdaptor` |
| `WindowSnapshot` | `Snapshot/WindowSnapshot.swift` | Capturas de prueba | No aplica | No lo hay: `ImageRenderer` no captura ventanas ni el cristal del sistema |

`AppCore/Measure/` (`MeasureRun`, `PlaybackCheck`, `EditCheck`) también importa AppKit. Son pruebas: no dibujan nada en la app. Lo mismo `UIPreview` y `EngineProbe`.

`Support/AfterCommit.swift` usa `CFRunLoopObserver` (Core Foundation) para saber cuándo se ha pintado. Es la base de todas las medidas y SwiftUI no ofrece ese dato.

### 1.2 SwiftUI hecho a mano donde hay un componente estándar

**En los archivos de esta rama:**

| Qué | Dónde | Componente oficial | ¿Medida que justifique lo propio? |
| --- | --- | --- | --- |
| Campo de búsqueda (cápsula, lupa, borrar, anillo de foco) | `Search/SearchPage.swift:60-135` | `.searchable` con `searchFocused`: en macOS va al extremo de la barra de herramientas ([guía](https://developer.apple.com/documentation/swiftui/adding-a-search-interface-to-your-app)) | No hay medida, pero sí un motivo: con `.searchable` las flechas no llegan ni a `onKeyPress` ni a `onMoveCommand` [prueba], y se perdería elegir sugerencias con el teclado. Sí para las filas de sugerencias: crear filas en cada letra costaba varias veces más (fase 4) |
| Sugerencias con `onTapGesture` | `Search/SearchPage.swift:206` | `Button`, o `searchSuggestions` | Solo la identidad de las filas, no el gesto |
| Sin resultados | `Search/SearchPage.swift` (`NoResultsView`) | `ContentUnavailableView.search(text:)` | No |
| Flechas de las estanterías | `Components/ShelfView.swift:114` | `.buttonStyle(.glass)` | No |
| Paginado de estanterías | `Components/ShelfView.swift` | `scrollTargetLayout` y `scrollTargetBehavior(.viewAligned)` | No |
| Panel de letra superpuesto | `Lyrics/LyricsPanel.swift`, `RootView.swift` | `.inspector(isPresented:)` ([página](https://developer.apple.com/documentation/swiftui/view/inspector(ispresented:content:))) | **Sí**, fase 2: el panel va encima para no repintar la página. Hay que repetir la medida con `.inspector` |
| Botón de pantalla completa de la letra | `Lyrics/LyricsPanel.swift:29` | `.buttonStyle(.glass)` y `.buttonBorderShape(.circle)` | No |
| Barra de posición a pantalla completa | `Lyrics/LyricsFullScreen.swift:135` | `Slider` | No |
| Panel de depuración | `Debug/DebugPanel.swift` | `UtilityWindow` ([página](https://developer.apple.com/documentation/swiftui/utilitywindow)), `Gauge`, `LabeledContent` | No |
| Avisos de la biblioteca | `Components/LibraryMenu.swift:155` | No hay un «aviso pasajero» estándar en macOS. El cierre con `onTapGesture` debe ser un `Button` | No aplica |
| Aviso de contenido antiguo | `Pages/PageView.swift:214` | Cristal en la capa de contenido: mejor un material normal (ver 2) | No |
| Lista de Canciones | `Pages/PageView.swift` (`TracksPage`) | `Table`: columnas que se ordenan y redimensionan ([HIG, listas](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables)) | Parcial: 3.000 filas a 3,7 ms por fotograma, sin comparar con `Table` |
| Esqueleto de carga | `Pages/PageSkeletonView.swift` | `.redacted(reason: .placeholder)` | Es propio para no crear las vistas reales ni animar; sin comparación escrita |
| «E» de explícito | `Components/ExplicitBadge.swift` | Símbolo `e.square.fill` | No |
| Cambio de página con `.id` e historial propio | `RootView.swift:54`, `Navigation/NavigationModel.swift` | `NavigationStack` con `NavigationPath` | **Sí en parte**: se mantiene el contenido de las páginas cercanas para volver en menos de 50 ms. No hay medida de `NavigationStack` |
| Tamaños de letra fijos | 62 usos en toda la interfaz | Estilos de texto: 22 `.title`, 15 `.title3`, 13 `.body`, 12 `.callout`, 11 `.subheadline`, 10 `.caption` ([HIG, tipografía](https://developer.apple.com/design/human-interface-guidelines/typography)) | No. Son los mismos puntos, así que no cambia el aspecto |

**En archivos de otros agentes** (no se tocan aquí; la lista de trabajo está en el apartado 6): `Player/`, `Queue/`, `Navigation/SidebarView.swift`, `TrackRowView`, `CardViews`, `DetailPage`, `ArtistPage` y `Artwork/`.

### 1.3 Dependencias de terceros

Solo hay dos. Aquí se recomienda; no se cambia nada.

| Dependencia | Qué hace | ¿El sistema tiene algo igual? | Recomendación |
| --- | --- | --- | --- |
| **GRDB** 7.12.1 (`Store/`, 13 archivos) | SQLite: caché de respuestas, biblioteca, diario de cambios y búsqueda por texto (FTS5) | SwiftData y Core Data no exponen FTS5 ni las consultas a mano que usa la búsqueda. El sistema trae SQLite, pero solo con su interfaz de C | **Mantener.** No pinta nada, así que no afecta a la regla. Quitarla obligaría a escribir a mano una capa sobre SQLite |
| **Nuke** 12.9.0 (`Artwork/ArtworkPipeline.swift`, 1 archivo) | Descarga, reduce y guarda carátulas: 20 MB en memoria, 300 MB en disco, precarga | En parte. En macOS 26, `URLSession`, `URLCache` e ImageIO hacen cada paso por separado. En macOS 27, `AsyncImage` tiene caché HTTP ([novedades, junio de 2026](https://developer.apple.com/documentation/updates/swiftui)) | **Mantener por ahora.** Está aislada en un archivo. Revisarlo si se sube el mínimo a macOS 27, midiendo desplazamiento y memoria |

No se solapan: una guarda datos y la otra imágenes.

---

## 2. Liquid Glass

**Dónde está hoy** [código]: la cápsula del reproductor (`PlayerBarView.swift:54`), las flechas de las estanterías (`ShelfView.swift:119`), el botón de la letra (`LyricsPanel.swift:34`) y el aviso de contenido antiguo (`PageView.swift:218`). La barra lateral y la de herramientas reciben el del sistema.

**Dónde lo pondría Apple:**

| Recomendación | Página | En Presto |
| --- | --- | --- |
| Barras, hojas y controles estándar lo reciben solos; no abusar de él en controles propios | [Adoptar Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) | Faltan elementos estándar en la barra de herramientas: solo hay Atrás y un botón de depuración |
| No usarlo en la capa de contenido | [HIG, materiales](https://developer.apple.com/design/human-interface-guidelines/materials) | `StaleNotice` y las flechas de las estanterías están sobre el contenido. Las flechas son un control pasajero, un caso dudoso; el aviso debe pasar a material |
| Preferir `.buttonStyle(.glass)` a un botón propio con cristal | [Adoptar Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) | Flechas y botón de la letra |
| Agrupar cristales cercanos en `GlassEffectContainer`, por rendimiento y para que se fundan | [Cristal en vistas propias](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views) | Reproductor y letra a pantalla completa |
| Extender el contenido bajo la barra lateral con `backgroundExtensionEffect()` | [HIG, barras laterales](https://developer.apple.com/design/human-interface-guidelines/sidebars) | La foto del artista se corta en el borde de la barra |
| Barras propias con `safeAreaBar` para que tengan el efecto de borde | [Adoptar Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) | El reproductor es una superposición con un margen fijo de 96 pt |
| Probar con «Reducir transparencia» y «Reducir movimiento» | Misma página | Sin probar |

---

## 3. Lo que falta de una app de Mac estándar

| Tema | Estado [código] | Qué falta |
| --- | --- | --- |
| Menús | «Ir» y «Controles» | Mostrar u ocultar la barra lateral, la letra y la cola. La [HIG](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar) los sitúa en Visualización |
| Barra lateral | Se quita su botón (`RootView.swift:24`) y no hay orden de menú | `SidebarCommands()`. La [HIG](https://developer.apple.com/design/human-interface-guidelines/sidebars) pide dejar que se oculte |
| Barra de herramientas | Atrás; no hay Adelante | Adelante. Todo elemento de la barra debe estar también en los menús ([HIG](https://developer.apple.com/design/human-interface-guidelines/toolbars)) |
| Ajustes | No hay escena `Settings` | La orden Ajustes (⌘,). Hoy no hay ninguna opción que poner: decidir antes el contenido |
| `searchable` | No se usa | Búsqueda y «Buscar en el álbum» |
| Restaurar la ventana | Tamaño y posición, los del sistema | Volver a la sección en la que se estaba (`SceneStorage`) |
| Título de ventana | Sin `navigationTitle` | Aparece «Presto» en el menú Ventana y en Mission Control. La HIG pide no titular con el nombre de la app |
| Pantalla completa | La del sistema | Nada visto en el código; sin probar |
| Arrastrar y soltar | Solo reordenar la cola | Arrastrar canciones a playlists y a la cola (`draggable`, `dropDestination`) |
| Menús contextuales | En canciones, tarjetas y barra lateral | Correcto |
| VoiceOver | Hay etiquetas y encabezados | Sin recorrer con VoiceOver. Las sugerencias con `onTapGesture` no se anuncian como botones |
| Teclado | Flechas e Intro en listas y búsqueda | Las cuadrículas no se recorren con flechas |
| Reducir movimiento | Solo en `EqualizerIcon` | Letra y pantalla completa |
| Contraste y reducir transparencia | No se consultan | El cristal y los materiales del sistema se adaptan solos ([Apple]); los colores propios, no |
| Fuentes y colores | Fuente del sistema con tamaño fijo; acento del sistema | Estilos de texto |
| Claro y oscuro | Los dos, vistos en capturas | Correcto |
| Idiomas | Inglés y español | Correcto. La selección de idioma es propia (`L10n.swift`) porque un ejecutable suelto no los declara |

---

## 4. Comparación visual

14 capturas de Presto a 1230 × 766 pt (diez en oscuro y cuatro en claro) frente a las de Música. Las ventanas de Presto estaban inactivas, así que los semáforos grises y el texto apagado de la barra lateral no cuentan. **No hay referencia de Música** para Canciones, cuadrícula de álbumes, playlist, búsqueda, Novedades ni Radio: de esas pantallas solo se ha visto Presto.

**Lo que ya coincide:** barra lateral de 208 pt con filas de 32; margen del contenido de 34 pt (40 en el álbum); carátula del álbum de unos 270 pt; filas de canción de 46 pt; botón Reproducir de 130 × 36.

| Pantalla | Música | Presto |
| --- | --- | --- |
| Barra de herramientas | Atrás en un círculo de cristal, grupo de compartir y «…», campo «Buscar en el álbum» | Solo un botón gris de depuración |
| Reproductor | Siempre visible | No aparece si no hay nada cargado (a) |
| Barra lateral | Pins, vídeos, Hecho para ti, carátulas en las playlists, cuenta al pie; iconos a unos 38 pt del borde | Falta todo eso; iconos a unos 29 pt (c) |
| Álbum | «E» junto al título, Lossless, «Disco 1», descargar y «…» por fila | Falta. El fondo teñido coincide |
| Artista | Foto más alta con el nombre a unos 389 pt, botón Reproducir de 72 pt, estrella; el color sigue bajo la barra lateral; el último lanzamiento va junto a los éxitos en tres filas | Nombre a unos 322 pt, sin botones, la foto se corta en la barra; último lanzamiento solo, con media página vacía, y éxitos como tarjetas (b) |
| Inicio | Tarjetas grandes con antetítulo, título y descripción | Título y subtítulo |
| Cola y letra | Columnas translúcidas que estrechan la página | Paneles encima de la página |
| Letra a pantalla completa | Controles en grupos de cristal, líneas lejanas desenfocadas | Un botón de cierre y líneas atenuadas |
| Artistas de la biblioteca | Lista a la izquierda y detalle a la derecha | Cuadrícula de círculos |

En Novedades, la primera estantería no tiene título y deja un hueco de unos 50 pt bajo el de la página [captura]. En Búsqueda, el campo va por encima del título y ocupa todo el ancho [captura].

---

## 5. Lista priorizada de cambios

### Ya en marcha por otros agentes

- **(a)** Reproductor siempre visible, icono de «sonando», cristal de la cápsula.
- **(b)** Doble clic en las filas, artista pulsable en el álbum, reproducir y favorito en el artista, estrella.
- **(c)** Barra lateral como la de Música.
- **(d)** Carátulas animadas.

### El resto, en orden

«Autotest» es `PRESTO_SELFTEST=1 swift run -c release UIPreview`. La última columna dice qué se ha hecho en esta rama.

| N.º | Cambio | Archivos | Componente | Riesgo y cómo medirlo | Tamaño | Decisión |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | Quitar el monitor de la rueda en la letra | `LyricsColumn.swift` | `onScrollPhaseChange` | Bajo; autotest `lyrics` y prueba con rueda real | Pequeño | **Hecho**, a medir |
| 2 | Barra lateral ocultable y menús de Visualización | `RootView.swift` | `SidebarCommands`, `CommandGroup` | Bajo; autotest `nav` | Pequeño | **Hecho**. Adelante se queda en el menú: Música tampoco lo enseña en la barra |
| 3 | Campo de búsqueda | `SearchPage.swift` | `.searchable`, `searchFocused` | Medio: tope de una letra en el mismo fotograma; autotest `search` | Medio | **No**: se perderían las flechas (ver 1.2). Decide el usuario |
| 4 | Paneles laterales | `RootView.swift`, `LyricsPanel.swift`, `Queue/` | `.inspector` | **Alto**: estrecha y repinta la página; autotest `player` y `lyrics` | Medio | **Hecho**, a medir |
| 5 | Botones de cristal estándar | `ShelfView.swift`, `LyricsPanel.swift` | `.buttonStyle(.glass)` | Bajo; autotest `nav` | Pequeño | **Hecho** |
| 6 | Estilos de texto en lugar de tamaños fijos | Toda la interfaz | `.font(.body)` y similares | Nulo previsto; autotest | Medio | **Hecho** en los archivos de esta rama |
| 7 | Cristal fuera del contenido | `PageView.swift` | `.regularMaterial` | Bajo | Pequeño | **Hecho** |
| 8 | Colores sin AppKit | `Glass.swift` y otros | `.background`, `.windowBackground` | Bajo; comparar capturas | Pequeño | **Hecho** en `Glass.swift`; el resto, tras la fusión |
| 9 | Panel de depuración | `DebugPanel.swift`, `PrestoScene.swift` | `UtilityWindow` | Bajo; arranque con `measure.sh` | Medio | **Hecho**, a medir |
| 10 | Foto del artista bajo la barra lateral | `ArtistPage.swift` | `backgroundExtensionEffect()` | Medio: duplica y desenfoca la imagen; memoria | Pequeño | Hacer midiendo, tras la fusión |
| 11 | Visibilidad de la ventana | `WindowVisibility.swift` | `scenePhase` | Medio: si no avisa al taparse, sube el consumo | Pequeño | **No**: no avisa al taparse [prueba]. Excepción |
| 12 | Título de la ventana y volver a la última sección | `RootView.swift` | `navigationTitle`, `SceneStorage` | Bajo; arranque con `measure.sh` | Pequeño | Título, **hecho**. Volver a la última sección, pendiente |
| 13 | Posición a pantalla completa | `LyricsFullScreen.swift` | `Slider` | Bajo: un repintado por segundo | Pequeño | **Hecho**, a medir |
| 14 | Tabla de Canciones | `PageView.swift` | `Table` | **Alto**: 3.000 filas; desplazamiento y memoria | Grande | Tras la fusión: comparte la fila con `TrackRowView`, que es de otro agente |
| 15 | Arrastrar canciones a playlists | Filas y barra lateral | `draggable`, `dropDestination` | Bajo | Medio | Tras la fusión |
| 16 | Ventana de Ajustes | `PrestoScene.swift` | `Settings` | Nulo | Pequeño | Decide el usuario su contenido |
| — | Historial y cambio de página | `NavigationModel.swift`, `RootView.swift` | `NavigationStack` | Alto: tope de 50 ms al volver | Grande | Dejar propio: no es AppKit y mantiene las páginas cercanas; falta medir la alternativa |
| — | Esqueleto de carga | `PageSkeletonView.swift` | `.redacted` | — | — | Dejar propio: `.redacted` necesita crear las vistas reales con datos falsos |
| — | Degradado de la letra | `LyricsFullScreen.swift` | `MeshGradient` | 22 MB más (fase 5) | — | Dejar el degradado lineal, que también es de SwiftUI |

---

## 6. Qué migrar después de la fusión

Archivos que ahora tienen otros agentes:

| Archivo | Qué migrar | Referencia para medirlo |
| --- | --- | --- |
| `Player/EqualizerIcon.swift` | De `CALayer` a `symbolEffect` sobre `waveform`; quita también `NSColor` de `TrackRowView.swift:176` | Procesador por segundo sonando (referencia: 2,0 ms/s) |
| `Player/PlayerCommands.swift:39` | Monitor de teclado por atajos que se desactivan con el foco en un campo | Autotest `player`, escribiendo espacios en la búsqueda |
| `Player/PlayerBarView.swift` | Quitar `trailingInset` y el parámetro `width`: con la columna del sistema siempre es cero. Botones estándar, `Slider` o `ProgressView` en la línea de tiempo, `GlassEffectContainer`, y `safeAreaBar` en vez de superposición | Procesador por segundo y repintados de la página |
| `Queue/` | Quitar de `QueuePanel` el fondo `panelMaterial()`, la línea de separación y el ancho fijo, que ya pone la columna del sistema. `List` con `onMove` | 2.000 canciones: 32 ms la primera vez y de 1,9 a 19,5 después |
| `Navigation/SidebarView.swift` | Ya es `List(.sidebar)`. **No** seguir la idea de la fase 6 de hacer una propia | — |
| `Components/TrackRowView.swift` y `TracksPage` en `Pages/PageView.swift` | Selección y teclado de `List` o `Table`; estilos de texto | Desplazamiento de 3.000 filas (3,7 ms) |
| `Components/CardViews.swift` | Estilos de texto | Desplazamiento de la cuadrícula (2,5 ms) |
| `Pages/DetailPage.swift` | Reproducir y Aleatorio con `.glassProminent` y `.glass`, o `.borderedProminent`; color de fondo sin `nsColor` | Abrir un álbum |
| `Pages/ArtistPage.swift` | `backgroundExtensionEffect()`; color de fondo sin `nsColor` | Memoria y abrir un artista |
| `Artwork/` | `CGImage` en lugar de `NSImage`; color de fondo; después, `LyricsFullScreen.swift:74` | Memoria y desplazamiento |
| `Lyrics/LyricsColumn.swift` | Relleno progresivo de cada sílaba con `TextRenderer`. **Lo hace el coordinador al integrar**; hoy cada sílaba se enciende entera |

Al fusionar, `RootView.swift` chocará con quien haya tocado el reproductor: la barra va ahora en el `.overlay` de `ContentArea`, **antes** de `.inspector`, y los paneles ya no están en `PlayerOverlay`.

---

## 7. Qué se ha migrado en esta rama

| Pieza | Commit | Cómo se ha comprobado que funciona |
| --- | --- | --- |
| Rueda y trackpad en la letra: `onScrollPhaseChange` | `9eb13ad` | Pruebas del seguidor y autoprueba: la rueda mueve la lista, la canción no la recupera y a los segundos vuelve a seguir |
| Botones `.glass`, avisos y fondos | `52aa84f` | Autoprueba y capturas |
| Menú Visualización y nombre de la ventana | `340df53` | Autoprueba |
| Estilos de texto y símbolo «E» | `c5b85a6` | Puntos de cada estilo comprobados; capturas de la app real |
| Seleccionar lo escrito en la búsqueda | `f8ada46` | Programa aparte |
| Panel de rendimiento: `UtilityWindow` | `3791640` | Autoprueba y captura, antes de prohibir las ventanas delante |
| Posición a pantalla completa: `Slider` | `1c2b3d7` | Autoprueba (un clic, un salto) y captura |
| Cola y letra: `.inspector` | `37b5338` | Autoprueba del reproductor y de la letra, y capturas de los dos paneles |
| Animaciones | `18f4c56` | Autoprueba. **El movimiento no se ha visto** |
| Menús y atajos | `ca75837` | Pruebas de la lógica y recuento del menú |
| Accesibilidad | `794bbca` | Pruebas de la lógica. **Sin oír VoiceOver** |

Los mensajes de seis de estos commits acaban en «MEDIDA:P1» a «MEDIDA:P6». Era un hueco para cifras que no se han tomado: no significa nada. Cinco ya estaban en GitHub, así que no se ha reescrito la historia.

**Cómo deshacer una pieza:** `git revert <commit>`. Las animaciones y la accesibilidad tocan archivos de los commits anteriores: para deshacer una pieza antigua puede hacer falta revertir antes esas dos.

---

## 8. Excepciones de AppKit que quedan

| Pieza | Por qué se queda | Cifra o prueba |
| --- | --- | --- |
| `WindowVisibilityReader` | `scenePhase` no avisa cuando otra ventana tapa la de Presto | Tapada, `scenePhase` sigue en `.active` [prueba]. Con el aviso, 2,0 → 0,2 ms/s (fase 2) |
| `PrestoAppDelegate` | Guardar al salir, seguir abierta sin ventanas y reabrir con la pantalla bloqueada | No es una cuestión de rendimiento |
| `WindowSnapshot` | Capturar una ventana con el cristal del sistema | Herramienta de pruebas |
| `NSImage` en carátulas y en el fondo de la letra | Es lo que entrega Nuke | Hasta migrar `Artwork/` (apartado 6) |
| `EqualizerIcon`, `PlayerKeyGuard` y tres `Color(nsColor:)` | Están en archivos de otros agentes | Hasta la fusión (apartado 6) |

---

## 9. Pendiente de medir

Con la máquina tranquila. «Base» es `376d412`. Cada commit se puede comparar con el anterior.

| Pieza | Commit | Presupuesto que puede tocar | Cómo medirlo |
| --- | --- | --- | --- |
| `.inspector` para la cola y la letra | `37b5338` | **El de más riesgo.** Respuesta en el mismo fotograma: la página se recoloca durante la animación, y las tarjetas pueden pedir carátulas de otros tamaños | `PRESTO_SELFTEST_ONLY=player` («abrir la cola») y `lyrics` («abrir la letra»); referencia: 1,9–19,5 ms y 18–45 ms |
| Fundido entre páginas | `18f4c56` | Sección visitada < 50 ms y memoria: la página anterior vive un cuarto de segundo más | `PRESTO_SELFTEST_ONLY=nav`, `PRESTO_SELFTEST_ONLY=memory` y `PRESTO_MEASURE_DRY=1 Scripts/measure.sh "fundido"` |
| Fundido de cada línea de la letra | `18f4c56` | Procesador con la letra a la vista (15–45 ms/s en la fase 5) | `PRESTO_SELFTEST_ONLY=lyrics` |
| Fundido de la búsqueda | `18f4c56` | Primera letra (20–43 ms en la fase 4) | `PRESTO_SELFTEST_ONLY=search` |
| Foco por tarjeta en estanterías y rejillas | `794bbca` | Desplazamiento (2,5 ms la rejilla de 800) | Autotest completo, «scroll, rejilla de 800» |
| Panel de rendimiento como segunda escena | `3791640` | Arranque < 400 ms | `PRESTO_MEASURE_DRY=1 Scripts/measure.sh "escena"` |
| Menús que miran la canción | `ca75837` | Cambio de canción | `PRESTO_SELFTEST_ONLY=player` |
| `Slider` a pantalla completa | `1c2b3d7` | Procesador a pantalla completa | `PRESTO_SELFTEST_ONLY=lyrics` |
| Rueda, cristal, estilos de texto y búsqueda | `9eb13ad`, `52aa84f`, `c5b85a6`, `f8ada46` | Ninguno previsto | Autotest completo |

---

## 10. Animaciones

La [HIG](https://developer.apple.com/design/human-interface-guidelines/motion) pide movimiento breve, con un propósito, que se pueda interrumpir y que nadie tenga que esperar. También dice que, en general, se evite en lo que se hace a menudo, porque los componentes del sistema ya traen el suyo. Por eso entre páginas hay un fundido y no un desplazamiento.

`navigationTransition(.zoom)`, de la tarjeta a su página, **no existe en macOS**: [su página](https://developer.apple.com/documentation/swiftui/zoomnavigationtransition) enumera iOS, iPadOS, Mac Catalyst, tvOS, visionOS y watchOS. `NavigationTransition` sí está en macOS 15, pero sin el zoom. Imitarlo con `matchedGeometryEffect` sería otra pieza propia.

| Sitio | Antes | Lo esperable en una app de Mac | Ahora |
| --- | --- | --- | --- |
| Entre páginas, atrás y adelante | Nada | Cambio breve | Fundido de un cuarto de segundo |
| Esqueleto → contenido | Nada | Fundido | Fundido |
| Cola y letra | Nada | La de la columna del sistema | La del sistema, con `.inspector` |
| Letra a pantalla completa | Nada | Fundido, con la carátula viajando desde el reproductor | Fundido. La carátula, tras la fusión |
| Cambio de línea de la letra | Solo el desplazamiento | Desplazamiento y cambio de intensidad | Los dos |
| Avisos | Nada | Entrar desde el borde | Entran desde arriba |
| Flechas de las estanterías | Nada | Fundido | Fundido |
| Categorías ↔ sugerencias en Buscar | Nada | Fundido | Fundido solo de la opacidad |
| Diálogos y menús | Las del sistema | Las del sistema | Igual |
| Reproducir/pausa, aleatorio, tiempos | Nada | [`contentTransition`](https://developer.apple.com/documentation/swiftui/contenttransition): `.symbolEffect(.replace)` y `.numericText()` | **Tras la fusión** (`Player/`) |
| Botón de reproducir en tarjetas y filas | Nada | Fundido | **Tras la fusión** (`CardViews`, `TrackRowView`) |
| Reordenar la cola | Sí | Sí | Igual (`QueueRow`) |
| Cristales del reproductor que se funden | Nada | `GlassEffectContainer` y `glassEffectID` | **Tras la fusión** (`Player/`) |

Con «Reducir movimiento» no hay desplazamientos animados ni avisos que entren: solo fundidos ([`accessibilityReduceMotion`](https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityreducemotion)). La duración de un cuarto de segundo es propia: el muelle `.smooth` del sistema dura medio, que para cambiar de página parece mucho [supuesto].

---

## 11. Accesibilidad

### El tamaño del texto

**macOS no tiene Dynamic Type.** Lo dicen la [HIG](https://developer.apple.com/design/human-interface-guidelines/typography) («macOS doesn’t support Dynamic Type») y la página de [`dynamicTypeSize`](https://developer.apple.com/documentation/swiftui/environmentvalues/dynamictypesize): en macOS el usuario no puede cambiarlo y no afecta al tamaño. Los estilos de texto y `@ScaledMetric` son lo correcto, pero **por sí solos no agrandan nada**. La HIG de [accesibilidad](https://developer.apple.com/design/human-interface-guidelines/accessibility) recomienda poder agrandar el texto al menos un 200 %, y admite hacerlo con un ajuste propio. Eso es una decisión para el usuario (apartado 12).

### Inventario por pantalla

«Bien» significa que el código lo tiene, no que se haya oído con VoiceOver.

| Pantalla o pieza | VoiceOver | Teclado | Texto, contraste y movimiento |
| --- | --- | --- | --- |
| Barra lateral | `List` del sistema: bien | Bien | Bien |
| Tarjetas (`CardViews`) | Botón con acción «Reproducir»; el resto de las órdenes, solo en el menú contextual | Tab, y **ahora** flechas. Sin foco visible propio comprobado | 11,5 pt fijos; alturas calculadas para una o dos líneas |
| Filas de canción (`TrackRowView`) | Un elemento por fila con acción de reproducir. **Faltan** como acciones favorito, añadir y siguiente. La columna de títulos está oculta | Flechas e Intro | Fila de 46 pt fija; la canción que suena se distingue también por el icono: bien |
| Álbum y playlist (`DetailPage`) | Título como cabecera; «Aleatorio» con etiqueta. La descripción completa solo sale en la ayuda al pasar el ratón: **no se puede leer entera** | Botones alcanzables | Tamaños fijos; botones de 36 pt |
| Artista (`ArtistPage`) | Nombre como cabecera | — | Texto sobre la foto: contraste sin medir |
| Reproductor (`PlayerBarView`) | Controles con etiqueta; posición ajustable. **Repetir** dice que está activo, pero no si es una o todas. La carátula abre la letra solo con un gesto: **sin acción accesible** | Tab. Botones de 30 × 34 pt: bien (el mínimo es 20) | Aleatorio y repetir activos se distinguen **solo por el color**. Tiempos ocultos a VoiceOver, a propósito |
| Cola | Filas combinadas con acción; cabeceras bien. **Reordenar solo se puede arrastrando** | Flechas, Intro y Suprimir. **Falta mover con el teclado** | Filas de 50 pt fijas |
| Búsqueda | **Hecho:** anuncia la fila elegida y la falta de resultados | Flechas, Intro y Escape | Campo de 32 pt fijo |
| Letra | **Hecho:** cada línea es un botón que dice que reproduce desde ella, la que suena está marcada y hay un [rotor](https://developer.apple.com/documentation/swiftui/view/accessibilityrotor(_:entries:)) para ir a ella. No se anuncia en cada cambio: taparía la música | Tab y Espacio | **Hecho:** con «Aumentar contraste» las demás líneas pasan del 32 % al 65 % |
| Letra a pantalla completa | Modal; **hecho:** Escape la cierra y la posición es un `Slider` | **Hecho** con el `Slider` | Ídem |
| Estanterías | Título como cabecera; **hecho:** cada una es un grupo con nombre. Las flechas en pantalla solo salen con el ratón | **Hecho:** flechas | «Reducir movimiento»: bien |
| Rejillas | Título como cabecera | **Hecho:** flechas en las cuatro direcciones | — |
| Esqueletos | Un solo elemento, «Cargando»: ya estaba | — | Sin animación |
| Avisos | **Hecho:** se anuncian; el de la biblioteca es un botón | **Hecho** | Material del sistema |
| Panel de rendimiento | Controles del sistema | Bien | El exceso de memoria va en rojo, pero también en cifras |

**Ajustes del sistema:**

| Ajuste | Estado |
| --- | --- |
| Reducir transparencia | El cristal, los materiales y las columnas son del sistema y se adaptan solos [Apple]. Falta mirar `CardPlayButton` y los tintes de álbum |
| Aumentar contraste | Hecho en la letra. Los separadores y grises son semánticos. Faltan los negros con opacidad de `CardViews` y `ArtistPage` |
| Diferenciar sin color | Falta en aleatorio y repetir (`PlayerBarView`) |
| Reducir movimiento | Hecho en estos archivos y en `EqualizerIcon`. Falta `QueueRow` |
| Claro y oscuro | Bien [captura] |

### Atajos de Música

De la [guía de Música para Mac](https://support.apple.com/guide/music/keyboard-shortcuts-mus1019/mac), consultada el 30-12-2026.

| Orden | En Música | En Presto |
| --- | --- | --- |
| Reproducir o pausar | Espacio | Sí |
| Reproducir la selección desde el principio | Intro | Sí |
| Avanzar o retroceder en la canción | ⌥⌘→ y ⌥⌘← | **Añadido** (10 segundos; la guía no dice cuántos) |
| Canción siguiente o anterior | → y ← | Con ⌘. La guía pone la flecha sola, que aquí mueve el foco |
| Subir o bajar el volumen | ⌘↑ y ⌘↓ | Sí |
| Ir a la canción que suena | ⌘L | **Falta**: la canción no sabe de qué álbum viene (`Player/`, `DisplayModels`) |
| Parar | ⌘. | Falta |
| Mostrar la cola | ⌥⌘U | **Añadido** |
| Álbum siguiente o anterior | ⌥→ y ⌥← | Falta |
| Nueva playlist | ⌘N | **Falta**: hoy una playlist solo se crea a partir de una canción o un álbum |
| Playlist con la selección | ⇧⌘N | Falta |
| Quitar de la playlist o la biblioteca | Suprimir | Solo en la cola |
| Buscar | ⌘F | Sí |
| Seleccionar todas | ⌘A | Falta: no hay selección múltiple |
| Pantalla completa del reproductor | ⇧⌘F | **Añadido** |
| MiniReproductor | ⌥⌘M | Falta |
| Página anterior o siguiente | ⌘[ y ⌘] (de la tienda) | Sí |
| Recargar | ⌘R | **Añadido** |
| Abrir la ventana | ⌘0 | **Añadido** |
| Información | ⌘I | Falta |
| Ajustes | ⌘, | Falta: no hay ajustes |
| Letra | No está en la guía | ⌃⌘U, elegido aquí |

macOS adapta los atajos al teclado: con el español, Atrás sale como ⌘ñ [prueba].

### Después de la fusión

- `PlayerBarView`: acción accesible para abrir la letra desde la carátula, valor «una / todas» en repetir, y una marca además del color en aleatorio y repetir.
- `QueueRow`: acciones «Subir» y «Bajar», y atajo para mover.
- `TrackRowView` y `CardViews`: las órdenes del menú contextual como `accessibilityActions`; estilos de texto.
- `DetailPage`: descripción completa en un popover o una hoja. `ArtistPage`: contraste del nombre sobre la foto.
- Menús: ⌘L, ⌘N, ⌘. y Suprimir en las listas.
- `QueueRow`: dos clics seguidos en la «x» a veces quitan una sola entrada. Pasa igual sin los cambios de esta rama [prueba].

### Lo que no se puede comprobar sin oír VoiceOver o con la app delante

- El orden real de lectura, si las pistas y los anuncios sobran o se pisan con la música, y si el rotor lleva a la línea que suena.
- Que las flechas muevan el foco entre tarjetas. La lógica tiene pruebas; el foco de verdad necesita la ventana activa.
- Que cada atajo responda al pulsarlo.
- El aspecto con «Reducir transparencia», «Aumentar contraste» y «Texto en negrita»: hay que cambiar los ajustes del sistema.

---

## 12. Decisiones para el usuario

| Decisión | Opciones | Recomendación |
| --- | --- | --- |
| **Tamaño del texto** | macOS no lo agranda. Se puede añadir un ajuste propio (⌘+ y ⌘−) que escale textos y filas | Hacerlo: es lo único que cumple con quien necesita letra grande. Afecta a todas las pantallas |
| **Campo de búsqueda** | El propio, que permite elegir con las flechas, o `.searchable`, del sistema y en la barra de herramientas, con su propio menú de sugerencias | Seguir con el propio. Con el del sistema habría que renunciar a las dos columnas |
| **Mínimo macOS 27** | Hoy es macOS 26. Con 27 habría reordenación estándar (`reorderable()`), `AsyncImage` con caché y más control de la barra | Esperar. Con el 27 se podrían revisar la cola y Nuke |
| **Nuke** | Mantenerla, o escribir con `URLSession` e ImageIO lo que hace | Mantenerla |
| **GRDB** | Mantenerla, o SwiftData sin búsqueda de texto completo | Mantenerla |
| **Ajustes** | Qué opciones debe tener la ventana | Tamaño del texto y animación de carátulas serían las primeras |
| **`.inspector`** | Si al medirlo no cumple el tope, volver a los paneles superpuestos o aceptar el coste | Decidir con la cifra |

---

## 13. Sin comprobar

- **Con la app delante:** los atajos pulsados de verdad, el foco al moverse con las flechas y las animaciones en movimiento. Las pruebas van ahora en segundo plano para no molestar.
- **Con VoiceOver y los ajustes de accesibilidad:** ver el final del apartado 11.
- **En la app real:** la cola, la letra, la pantalla completa y el panel de rendimiento solo se han visto en la app de pruebas (`UIPreview`), con datos inventados. No se ha reproducido música.
- **En macOS 26:** todo se ha probado en macOS 27.3. Los comportamientos marcados como [prueba] pueden ser distintos.
- **El rendimiento:** apartado 9.
