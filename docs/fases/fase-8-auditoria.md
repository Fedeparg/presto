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

**Qué ha cambiado en esta rama:** la cola y la letra están en la columna lateral del sistema, el panel de rendimiento es una ventana auxiliar, los menús tienen los atajos de Música que se podían poner, hay animaciones y se ha quitado AppKit de la letra, la búsqueda y los fondos. El texto se puede ampliar hasta el 200 %, por ahora solo en las pantallas de esta rama. Lo corregido después de la revisión independiente está en el apartado 14.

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
| Campo de búsqueda (cápsula, lupa, borrar, anillo de foco) | `Search/SearchPage.swift:60-135` | `.searchable` con `searchFocused`: en macOS va al extremo de la barra de herramientas ([guía](https://developer.apple.com/documentation/swiftui/adding-a-search-interface-to-your-app)) | Ver el apartado 15. Las flechas no llegan a una vista propia con `.searchable`, ni por `onKeyPress` ni por `onMoveCommand` [prueba]. Sí para las filas de sugerencias: crear filas en cada letra costaba varias veces más (fase 4) |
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
| Tamaños de letra fijos | 62 usos en toda la interfaz | Estilos de texto: 22 `.title`, 15 `.title3`, 13 `.body`, 12 `.callout`, 11 `.subheadline`, 10 `.caption` ([HIG, tipografía](https://developer.apple.com/design/human-interface-guidelines/typography)) | No. Casi todos conservan los puntos. Cambian tres: el campo de búsqueda y el artista a pantalla completa, de 14 a 15, y el aviso de contenido antiguo, de 11,5 a 11 |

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
| 3 | Campo de búsqueda | `SearchPage.swift` | `.searchable`, `searchFocused` | Medio: tope de una letra en el mismo fotograma; autotest `search` | Medio | **No** (apartado 15) |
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

Al fusionar, `RootView.swift` chocará con quien haya tocado el reproductor: la barra es ahora un `.overlay` de toda la ventana, por encima de la columna lateral (apartado 14), y los paneles ya no están en `PlayerOverlay`. Lo que falta para el tamaño del texto está en el 11.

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
| Animaciones | `18f4c56`, `9188c3a` | Autoprueba. **El movimiento no se ha visto** |
| Menús y atajos | `ca75837`, `58eeabd` | Pruebas de la lógica y recuento del menú. **Sin pulsarlos con la app delante** |
| Accesibilidad | `794bbca` | Pruebas de la lógica. **Sin oír VoiceOver** |
| Tamaño del texto | `4979c85` | Pruebas, autoprueba (mide el título de la página y usa las órdenes del menú) y capturas al 100, 150 y 200 % |

Los mensajes de seis de estos commits acaban en «MEDIDA:P1» a «MEDIDA:P6». Era un hueco para cifras que no se han tomado: no significa nada. Cinco ya estaban en GitHub, así que no se ha reescrito la historia.

**Cómo deshacer una pieza:** `git revert <commit>`. Las animaciones y la accesibilidad tocan archivos de los commits anteriores: para deshacer una pieza antigua puede hacer falta revertir antes esas dos.

---

## 8. Excepciones de AppKit que quedan

| Pieza | Por qué se queda | Cifra o prueba |
| --- | --- | --- |
| `WindowVisibilityReader` | `scenePhase` no avisa cuando otra ventana tapa la de Presto | Tapada, `scenePhase` sigue en `.active` [prueba]. Con el aviso, 2,0 → 0,2 ms/s (fase 2) |
| `AppPresence` (fase 9, en `AppCore/Player/`) | Lo mismo, para todas las ventanas y desde fuera de una vista; y SwiftUI no avisa al despertar el Mac | La misma prueba que la fila anterior. No dibuja nada |
| `PrestoAppDelegate` | Guardar al salir, seguir abierta sin ventanas y reabrir con la pantalla bloqueada | No es una cuestión de rendimiento |
| `NSApp.currentEvent` en `TextSizeAlternateKey` | Saber si ⌘= se ha pulsado con Mayúsculas: en el teclado español ⇧⌘0 es «Tamaño real» y también escribe «=» (apartado 11) | No es una cuestión de rendimiento |
| `WindowSnapshot` | Capturar una ventana con el cristal del sistema | Herramienta de pruebas |
| `NSImage` en carátulas y en el fondo de la letra | Es lo que entrega Nuke | Hasta migrar `Artwork/` (apartado 6) |
| `EqualizerIcon`, `PlayerKeyGuard` y tres `Color(nsColor:)` | Están en archivos de otros agentes | Hasta la fusión (apartado 6) |

---

## 9. Pendiente de medir

Con la máquina tranquila. «Base» es `376d412`. Cada commit se puede comparar con el anterior.

| Pieza | Commit | Presupuesto que puede tocar | Cómo medirlo |
| --- | --- | --- | --- |
| `.inspector` para la cola y la letra | `37b5338` | **El de más riesgo.** Respuesta en el mismo fotograma: la página se recoloca durante la animación, y las tarjetas pueden pedir carátulas de otros tamaños | `PRESTO_SELFTEST_ONLY=player` («abrir la cola») y `lyrics` («abrir la letra»); referencia: 1,9–19,5 ms y 18–45 ms |
| Cambio de página sin fundido | `9188c3a` | Sección visitada < 50 ms y memoria. La página anterior desaparece en el mismo fotograma; solo se funde el esqueleto | `PRESTO_SELFTEST_ONLY=nav`, `PRESTO_SELFTEST_ONLY=memory` y `PRESTO_MEASURE_DRY=1 Scripts/measure.sh "páginas"` |
| Tamaño del texto | `4979c85` | Cada texto y cada medida leen un valor del entorno. En reposo y al desplazar no debería costar nada; al cambiar el tamaño se repinta todo, y se acepta. **Con 3.000 filas no se puede medir hasta que `TrackRowView` lo use** | Autotest completo, «scroll», al 100 y al 200 % (`-textSizePercent 200`) |
| Árbol de accesibilidad | — | La autoprueba lo activa para leer posiciones, y con él activo SwiftUI trabaja más | Medir memoria con `PRESTO_SELFTEST_ONLY=memory`, que no lo activa |
| Fundido de cada línea de la letra | `18f4c56` | Procesador con la letra a la vista (15–45 ms/s en la fase 5) | `PRESTO_SELFTEST_ONLY=lyrics` |
| Fundido de la búsqueda (solo al borrar; al escribir es instantáneo) | `18f4c56`, `9188c3a` | Primera letra (20–43 ms en la fase 4) | `PRESTO_SELFTEST_ONLY=search` |
| Foco por tarjeta en estanterías y rejillas | `794bbca` | Desplazamiento (2,5 ms la rejilla de 800) | Autotest completo, «scroll, rejilla de 800» |
| Panel de rendimiento como segunda escena | `3791640` | Arranque < 400 ms | `PRESTO_MEASURE_DRY=1 Scripts/measure.sh "escena"` |
| Menús que miran la canción | `ca75837` | Cambio de canción | `PRESTO_SELFTEST_ONLY=player` |
| `Slider` a pantalla completa | `1c2b3d7` | Procesador a pantalla completa | `PRESTO_SELFTEST_ONLY=lyrics` |
| Rueda, cristal, estilos de texto y búsqueda | `9eb13ad`, `52aa84f`, `c5b85a6`, `f8ada46` | Ninguno previsto | Autotest completo |

---

## 10. Animaciones

La [HIG](https://developer.apple.com/design/human-interface-guidelines/motion) pide movimiento breve, con un propósito, que se pueda interrumpir y que nadie tenga que esperar. También dice que, en general, se evite en lo que se hace a menudo, porque los componentes del sistema ya traen el suyo. Por eso el cambio de página es instantáneo, como hace el sistema (abajo).

**Qué hace el sistema al cambiar de página en macOS** [prueba, macOS 27.3: programa aparte con `NavigationSplitView`, `List` y `NavigationStack`, que mira en cada fotograma qué páginas hay y con qué opacidad y posición]:

| Navegación | Sistema | Presto |
| --- | --- | --- |
| Cambiar de sección en la barra lateral | Instantáneo | Instantáneo |
| Entrar en una página (`push`) | Instantáneo | Instantáneo |
| Atrás y adelante | Instantáneo | Instantáneo |
| Volver a la raíz | Instantáneo | Instantáneo |

En los cuatro casos, el primer fotograma ya tiene la página nueva entera y en su sitio, y la vieja no está. Encaja con la HIG de [movimiento](https://developer.apple.com/design/human-interface-guidelines/motion): «generally avoid adding motion to UI interactions that occur frequently». La transición [`automatic`](https://developer.apple.com/documentation/swiftui/navigationtransition/automatic) la elige el sistema según el contexto; en una columna de macOS elige no animar.

`navigationTransition(.zoom)`, de la tarjeta a su página, **no existe en macOS**: [su página](https://developer.apple.com/documentation/swiftui/zoomnavigationtransition) enumera iOS, iPadOS, Mac Catalyst, tvOS, visionOS y watchOS. `NavigationTransition` sí está en macOS 15, pero sin el zoom. Imitarlo con `matchedGeometryEffect` sería otra pieza propia.

| Sitio | Antes | Lo esperable en una app de Mac | Ahora |
| --- | --- | --- | --- |
| Entre páginas, atrás y adelante | Nada | Nada: es lo que hace el sistema | Nada |
| Esqueleto → contenido | Nada | Fundido | El contenido aparece entero al momento y el esqueleto se desvanece encima |
| Cola y letra | Nada | La de la columna del sistema | La del sistema, con `.inspector` |
| Letra a pantalla completa | Nada | Fundido, con la carátula viajando desde el reproductor | Fundido. La carátula, tras la fusión |
| Cambio de línea de la letra | Solo el desplazamiento | Desplazamiento y cambio de intensidad | Los dos |
| Avisos | Nada | Entrar desde el borde | Entran desde arriba |
| Flechas de las estanterías | Nada | Fundido | Fundido |
| Categorías ↔ sugerencias en Buscar | Nada | Fundido | Al escribir, instantáneo; al borrar, fundido de la opacidad |
| Diálogos y menús | Las del sistema | Las del sistema | Igual |
| Reproducir/pausa, aleatorio, tiempos | Nada | [`contentTransition`](https://developer.apple.com/documentation/swiftui/contenttransition): `.symbolEffect(.replace)` y `.numericText()` | **Tras la fusión** (`Player/`) |
| Botón de reproducir en tarjetas y filas | Nada | Fundido | **Tras la fusión** (`CardViews`, `TrackRowView`) |
| Reordenar la cola | Sí | Sí | Igual (`QueueRow`) |
| Cristales del reproductor que se funden | Nada | `GlassEffectContainer` y `glassEffectID` | **Tras la fusión** (`Player/`) |

Con «Reducir movimiento» no hay desplazamientos animados ni avisos que entren: solo fundidos ([`accessibilityReduceMotion`](https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityreducemotion)). La duración de un cuarto de segundo es propia: el muelle `.smooth` del sistema dura medio, que para un fundido parece mucho [supuesto].

---

## 11. Accesibilidad

### El tamaño del texto

**macOS no tiene Dynamic Type.** Lo dicen la [HIG](https://developer.apple.com/design/human-interface-guidelines/typography) («macOS doesn’t support Dynamic Type») y la página de [`dynamicTypeSize`](https://developer.apple.com/documentation/swiftui/environmentvalues/dynamictypesize). Los estilos de texto miden siempre lo mismo. La HIG de [accesibilidad](https://developer.apple.com/design/human-interface-guidelines/accessibility) recomienda poder agrandar el texto al menos un 200 % y admite un control propio. Es lo que hay ahora.

**Las órdenes**, en el menú Visualización:

| Orden | Atajo | De dónde sale |
| --- | --- | --- |
| Aumentar tamaño del texto | ⌘+ y ⌘= | Mail, Notas, Pages y Notas Adhesivas usan ⌘+ y ⌘− [leído en sus menús] |
| Reducir tamaño del texto | ⌘− | Ídem |
| Tamaño real | ⇧⌘0 | Notas. Safari, Vista Previa y Pages usan ⌘0, pero en Música ⌘0 abre la ventana principal, y aquí también |

Los pasos son 100, 110, 125, 150, 175 y 200 %. Por debajo del 100 % no hay ninguno: el estilo más pequeño mide 10 puntos, el mínimo de la HIG en macOS. Las órdenes se desactivan en los extremos, el tamaño se guarda entre sesiones y VoiceOver lo anuncia («Tamaño del texto: 150 %»).

**El mecanismo** está en `Support/TextSize.swift`. Un factor en el entorno (`textScale`), que pone la raíz de la ventana, y tres piezas:

| En lugar de | Se escribe | Qué hace |
| --- | --- | --- |
| `.font(.body)` | `.prestoFont(.body)` | Multiplica el estilo del sistema con [`Font.scaled(by:)`](https://developer.apple.com/documentation/swiftui/font/scaled(by:)), de macOS 26 |
| `static let height: CGFloat = 46` o `@ScaledMetric` | `@TextScaled var height = 46` | Multiplica una medida que depende del texto |
| `.lineLimit(1)` | `.prestoLineLimit(1)` | Ampliado, admite dos líneas más: parte antes de cortar |

Se siguen escribiendo estilos del sistema, no tamaños: si Apple cambia los suyos, Presto cambia con ellos. Al 100 % la fuente es la del sistema, sin tocar.

**Alternativas descartadas:**

| Alternativa | Por qué no |
| --- | --- |
| `dynamicTypeSize` y `@ScaledMetric` | En macOS no hacen nada: `.body` mide lo mismo con `.accessibility3` [prueba] |
| `.font(.system(size: 13 * factor))` | Vuelve a los tamaños fijos y pierde el interlineado y el peso de cada estilo |
| `scaleEffect` en toda la ventana | Agranda también carátulas y controles, y no recoloca nada: lo que crece se sale o se pisa |
| Un `.font` en la raíz | Cada texto con su propio estilo lo ignora |

Los botones con borde o de cristal del sistema ignoran una fuente puesta desde fuera: hay que ponerla en el `Text` de su etiqueta [prueba].

**Qué aguanta el 200 %**, visto en capturas de `UIPreview` a 1326 × 826 y a 760 × 480:

| Pantalla | Al 200 % |
| --- | --- |
| Buscar: campo, sugerencias y sin resultados | Bien. En ventanas estrechas el selector de ámbito baja debajo del campo. El texto del selector no crece del todo: su tamaño lo pone el sistema |
| Resultados de la búsqueda | Títulos y «Ver todo», bien. Las filas siguen al 100 % (`TrackRowView`) |
| Inicio y estanterías | Bien. El hueco del texto crece con el factor; con las tarjetas ampliadas en una copia temporal no se cortaba ni se pisaba nada |
| Error de página | Bien. Si no cabe, se desplaza, y «Reintentar» no queda debajo del reproductor |
| Avisos de página («Actualizando», contenido antiguo) | Se leen enteros. Van abajo, encima del reproductor, y no tapan el título ni la carátula |
| Panel de la letra | Bien. Se ensancha hasta el 40 % del espacio |
| Letra a pantalla completa | Bien a tamaño normal. A 760 × 480, un subtítulo largo se corta tras tres líneas |

Los esqueletos usan el mismo factor, pero no se han mirado en capturas al 200 %.

**Lo que falta tras la fusión.** Son archivos de otros agentes y hoy siguen al 100 %. Se hace con las tres piezas de arriba, pero **no es mecánico**: algunos estilos no miden lo mismo que el tamaño fijo que sustituyen (24 → `.title` da 22; 14 → `.body`, 13; 9 → `.caption2`, 10). Hay que mirar cada pantalla después:

| Archivo | Fuentes | Medidas a `@TextScaled` | Líneas |
| --- | --- | --- | --- |
| `Components/TrackRowView.swift` | 13 → `.body`; 11 → `.subheadline`; icono de 12 → `.callout` | `TrackRowStyle.height` (46), cabecera (24), el botón de 24 × 24, `TrackColumns.number` (24) y `time` (52). `PageSkeletonView` usa las mismas | Título y artista |
| `Components/CardViews.swift` | 12 → `.callout`; 13 seminegrita → `.headline`; 11,5 → `.subheadline` | `textHeight` (32), y las medidas fijas de las líneas 88 y 159. `ShelfView` ya reserva el hueco ampliado | Las de una y dos líneas se quedan en `.lineLimit`: el hueco es fijo |
| `Pages/DetailPage.swift` | 26 → `.largeTitle`; 24 → `.title`; 12 → `.callout`; 11,5 → `.subheadline`; 14 → `.body` | Botones de 36 y 130; la cabecera no puede tener de alto solo la carátula | Todas |
| `Pages/ArtistPage.swift` | 44: no hay estilo tan grande; `.system(size: 44)` dentro de `prestoFont` | — | Nombre |
| `Navigation/SidebarView.swift` | Añadir `.prestoFont(.body)` a cada `Text`; comprobar que la fila crece | Ancho de la columna, en `RootView` | Nombres |
| `Player/PlayerBarView.swift` | 12 → `.callout`; 9 → `.caption2` | `PlayerBarView.height` (52); con ella, el hueco inferior de las páginas. El icono y la zona de clic de `PlayerButton` | Título y artista: mejor una línea, no cabe más |
| `Queue/QueuePanel.swift`, `QueueRow.swift`, `QueueLayout.swift` | 15 → `.title3`; 13 → `.body`; 12,5 y 12 → `.callout`; 11 → `.subheadline`; 10 → `.caption` | `rowHeight` (50), `separatorHeight` (40), cabecera (48), la «x» de 22 × 22 de `QueueRow`. `QueueLayout` calcula posiciones con ellas: hay que pasarle el factor. El ancho del panel sale de `RootModel.panelWidth`, que ya aplica el factor a la letra: que lo haga también a la cola | Una, por el cálculo de posiciones |
| `Debug/DebugPanel.swift` | `.subheadline`, `.caption` y `.body` → `prestoFont`. Es otra ventana: necesita su propio `TextSizing()` | Tamaño inicial | — |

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
| Búsqueda | **Hecho:** anuncia la fila elegida y la falta de resultados | Flechas, Intro y Escape | **Hecho:** campo y filas crecen con el texto |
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

De la [guía de Música para Mac](https://support.apple.com/guide/music/keyboard-shortcuts-mus1019/mac), consultada el 30-12-2026, y de los menús de la propia app en macOS 27, leídos de su `MainMenu.nib`. Los que solo están en los menús van marcados con «menú».

**Los que tiene Presto:**

| Atajo | En Música | En Presto |
| --- | --- | --- |
| Espacio | Reproducir o pausar | Igual |
| Intro | Reproducir la selección | Igual |
| ⌘→ y ⌘← | Siguiente y anterior (menú; la guía pone la flecha sola) | Igual |
| ⌥⌘→ y ⌥⌘← | Avanzar y retroceder en la canción | Igual. 10 segundos: la guía no dice cuántos |
| ⌘↑ y ⌘↓ | Subir y bajar el volumen | Igual |
| ⇧⌘↑ y ⇧⌘↓ | Volumen al máximo y al mínimo (menú) | **Añadido** |
| ⌥⌘U | Mostrar la cola | Igual |
| ⌃⌘U | Mostrar la letra (menú) | Igual. **Es de Música**, no una elección de Presto |
| ⇧⌘F | Reproductor a pantalla completa | Letra a pantalla completa, que es lo que tiene Presto |
| ⌘F | Buscar | Igual |
| ⌘[ y ⌘] | Página anterior y siguiente | Igual |
| ⌘R | Recargar | Igual. **Ahora pide los datos siempre**, aunque sean recientes |
| ⌘0 | Ventana de Música | Ventana de Presto |
| ⌥⌘1, ⌥⌘2 y ⌥⌘3 | Inicio, Novedades y Radio (menú) | **Añadido** |
| ⌃⌘1 a ⌃⌘4 | Añadido recientemente, Artistas, Álbumes y Canciones (menú) | **Añadido** |
| ⌘+, ⌘− y ⇧⌘0 | No los tiene | Tamaño del texto; son los de Notas |
| ⇧⌘D | — | Panel de rendimiento, propio |

**Los que faltan y por qué:**

| Atajo | En Música | Motivo |
| --- | --- | --- |
| ⌘L | Ir a la canción que suena | La canción no sabe de qué álbum viene (`Player/`, `DisplayModels`) |
| ⌘. | Parar | Tras la fusión (`Player/`) |
| ⌥→ y ⌥← | Álbum siguiente y anterior | Tras la fusión (`Player/`) |
| ⌘N, ⇧⌘N, ⌥⌘N | Playlist nueva, con la selección, inteligente | Una playlist solo se crea a partir de una canción o un álbum; no hay selección múltiple ni listas inteligentes |
| ⌘A, ⇧⌘A | Seleccionar todas o ninguna | No hay selección múltiple |
| Suprimir, ⌥Suprimir, ⌘⌫ | Quitar de la playlist o de la biblioteca | Solo en la cola. En las listas, tras la fusión (`TrackRowView`) |
| ⌘I y ⌥⌘I | Información | No hay ventana de información |
| ⌥⌘F | Buscar dentro de la página (menú) | No existe esa función |
| ⌘J y ⌘B | Opciones de visualización y navegador por columnas | No existen aquí |
| ⌃⌘5 a ⌃⌘8 | Géneros, Compositores, Vídeos musicales, Películas y TV (menú) | Presto no tiene esas secciones |
| ⌥⌘M y ⇧⌘M | MiniReproductor | No existe |
| ⌘, | Ajustes | No hay ajustes todavía |
| ⌥⌘E, ⌘T, ⌥Espacio, ⌘E, ⌘S, ⌘U, ⌘O, ⇧⌘B, ⌥⌘L, ⇧⌘R | Ecualizador, visualizador, Genius, expulsar, grabar, emisión, importar, comprar, actividad, Finder | Funciones que Presto no tiene |

**Los signos, según el teclado.** El de este Mac es «Spanish - ISO». Todo lo de esta tabla se ha probado en él con eventos creados a partir del código de cada tecla:

| Atajo | En el teclado español | En el estadounidense |
| --- | --- | --- |
| ⌘+ | Tecla propia, sin Mayúsculas (código 30) | ⇧⌘=, y también ⌘= |
| ⌘− | Tecla propia | Tecla propia |
| ⇧⌘0 (tamaño real) | Igual; ahí ⇧0 escribe «=» | Igual |
| ⌘[ y ⌘] (atrás y adelante) | **⌘ñ y ⌘´**: los corchetes necesitan ⌥, y macOS cambia la tecla solo, en el menú y al pulsar | ⌘[ y ⌘] |
| ⌘0, ⌥⌘1 a ⌥⌘3, ⌃⌘1 a ⌃⌘4 | Igual | Igual |

⌘= no lo da el menú: con un evento simulado, ni los de SwiftUI ni los de AppKit lo toman por ⌘+ [prueba]. Lo lleva un botón de SwiftUI que no se ve ni se anuncia (`TextSizeAlternateKey`). Con el teclado español ese botón también responde a ⇧⌘0, y la ventana ve las teclas antes que el menú: «Tamaño real» habría ampliado. Por eso, al pulsarlo, mira en `NSApp.currentEvent` si Mayúsculas estaba pulsada, y entonces hace «Tamaño real».

| Otra forma | Por qué no [prueba] |
| --- | --- |
| Un segundo botón con ⇧⌘0 | SwiftUI no siempre elige el mismo de los dos: el correcto ganó 7 de 12 arranques |
| `onKeyPress`, con `KeyPress.modifiers` | Distingue Mayúsculas, pero solo se llama si hay algo enfocado. Sin foco no llega nada |
| `onModifierKeysChanged` y recordar si Mayúsculas está pulsada | Con las dos teclas seguidas, el aviso llegó después de la segunda: se decide con el estado anterior |
| Que el botón solo exista si «+» exige Mayúsculas en el teclado puesto | Serviría, pero SwiftUI no dice qué teclado hay. Harían falta Carbon (`TISCopyCurrentKeyboardLayoutInputSource` y `UCKeyTranslate`) y un aviso de AppKit (`NSTextInputContext.keyboardSelectionDidChangeNotification`): más dependencia del sistema antiguo para lo mismo |

La distribución estadounidense no se ha probado con la app, porque para eso hay que cambiar la del Mac; una prueba comprueba en qué tecla está cada signo en las dos.

**Música**, en los signos: ⌘, (Ajustes), ⌘/ (barra de estado), ⌘. (parar), ⌘[ (atrás) y ⌘? (ayuda), sin atajos propios en su traducción al español [leído en sus recursos]. Todas esas órdenes dejan que macOS adapte la tecla, así que en el teclado español Atrás debería salir también como ⌘ñ, y la barra de estado como ⌘'; el menú de la app no se ha abierto para verlo. No tiene órdenes de tamaño del texto. Presto aún no tiene ⌘, ni ⌘.: las dos se teclean sin Mayúsculas en español.

### Después de la fusión

- `PlayerBarView`, posición: VoiceOver lee un valor atrasado, porque se calcula con `.now` fuera del reloj y solo cambia si se repinta la vista. Es lo mismo que se arregló en la letra a pantalla completa, y se arregla igual: envolver el elemento accesible en `TimelineView(PlaybackSchedule(clock: clock, step: 1, isVisible: …)) { context in … }` y usar `clock.labels(at: max(context.date, clock.date))` en `.accessibilityValue`.
- `PlayerBarView`: acción accesible para abrir la letra desde la carátula, valor «una / todas» en repetir, y una marca además del color en aleatorio y repetir.
- `QueueRow`: acciones «Subir» y «Bajar», y atajo para mover.
- `TrackRowView` y `CardViews`: las órdenes del menú contextual como `accessibilityActions`; estilos de texto.
- `DetailPage`: descripción completa en un popover o una hoja. `ArtistPage`: contraste del nombre sobre la foto.
- Menús: ⌘L, ⌘N, ⌘. y Suprimir en las listas.
- Tamaño del texto: la tabla de archivos de arriba.
- `DetailPage`: se evalúa en cada fotograma mientras se desliza el panel de la letra, porque lee el `pageLayout` entero. Cambiando `@Environment(\.pageLayout) private var layout` por `@Environment(\.pageLayout.isWide) private var isWide` en `DetailPage` y en `DetailHeaderView`, pasa de 22 evaluaciones a 0 [prueba]. Después, bajar a 0 los topes de `LyricsSelfTest`.
- `QueueRow`: dos clics seguidos en la «x» a veces quitan una sola entrada. Con 50 ms o más entre los dos salió bien en 30 de 30; con el Mac cargado ha fallado alguna vez, y a 0 ms falla siempre: el segundo llega antes de que la lista se recoloque.
- `DetailPage`: la cabecera se corta por la derecha con un panel abierto a 760 puntos, y el botón «Reproducir» también a 900 (apartado 14).

### Lo que no se puede comprobar sin oír VoiceOver o con la app delante

- El orden real de lectura, si las pistas y los anuncios sobran o se pisan con la música, y si el rotor lleva a la línea que suena.
- Que las flechas muevan el foco entre tarjetas. La lógica tiene pruebas; el foco de verdad necesita la ventana activa.
- El aspecto con «Reducir transparencia», «Aumentar contraste» y «Texto en negrita»: hay que cambiar los ajustes del sistema.

---

## 12. Decisiones para el usuario

| Decisión | Opciones | Recomendación |
| --- | --- | --- |
| **Campo de búsqueda** | El propio, que permite elegir con las flechas, o `.searchable`, del sistema y en la barra de herramientas, con su propio menú de sugerencias | Seguir con el propio, con el selector de ámbito del sistema (apartado 15) |
| **Mínimo macOS 27** | Hoy es macOS 26. Con 27 habría reordenación estándar (`reorderable()`), `AsyncImage` con caché y más control de la barra | Esperar. Con el 27 se podrían revisar la cola y Nuke |
| **Nuke** | Mantenerla, o escribir con `URLSession` e ImageIO lo que hace | Mantenerla |
| **GRDB** | Mantenerla, o SwiftData sin búsqueda de texto completo | Mantenerla |
| **Ajustes** | Qué opciones debe tener la ventana | Animación de carátulas y tamaño del texto (hoy en Visualización) serían las primeras |
| **`.inspector`** | Si al medirlo no cumple el tope, volver a los paneles superpuestos o aceptar el coste | Decidir con la cifra |

---

## 13. Sin comprobar

- **Con teclas de verdad:** con la app delante se han probado todos los atajos, pero con eventos creados a partir de los códigos de tecla del teclado español, no pulsando. Tampoco se ha comprobado el foco entre tarjetas con las flechas ni se han visto las animaciones en movimiento.
- **Tamaño del texto:** la letra a pantalla completa en 760 × 480 corta los subtítulos muy largos.
- **Con VoiceOver y los ajustes de accesibilidad:** ver el final del apartado 11.
- **En la app real:** la cola, la letra, la pantalla completa y el panel de rendimiento solo se han visto en la app de pruebas (`UIPreview`), con datos inventados. No se ha reproducido música.
- **En macOS 26:** todo se ha probado en macOS 27.3. Los comportamientos marcados como [prueba] pueden ser distintos.
- **El rendimiento:** apartado 9.

---

## 14. Cambios tras la verificación

Una revisión independiente encontró los fallos de esta lista. Todo se ha comprobado con datos inventados y la ventana de pruebas detrás.

| Qué fallaba | Qué se ha hecho | Commit |
| --- | --- | --- |
| La barra del reproductor se cortaba con un panel abierto a 760 y 900 puntos, y se movía mientras el panel se abría | Va anclada a la ventana (abajo) | `eb84d49` |
| ⌘R no pedía nada si la página era reciente, y en Buscar no hacía nada | Pide siempre, sin vaciar la pantalla. En Buscar repite la búsqueda. Sin conexión, en las páginas del catálogo se queda lo que había y sale el aviso; en las de la biblioteca no salía, y se arregló después (abajo) | `e170341` |
| Navegando deprisa había hasta cinco páginas vivas, y se daban por pintadas antes de verse | Cambio instantáneo: con 20 cambios cada 100 ms nunca hay más de dos, y al darse por pintada la página se ve entera y sola | `9188c3a` |
| Se podían romper partes de esta rama sin que fallara ninguna prueba | Pruebas nuevas (abajo) | `bea8921` |
| «Pantalla completa» se confundía con la de la ventana | «Letra a pantalla completa» y «Cerrar la letra a pantalla completa» | `58eeabd` |
| VoiceOver leía una posición atrasada en la letra a pantalla completa | El valor se calcula dentro del reloj que mueve la barra | `bea8921` |
| Faltaban atajos de Música | Secciones y extremos del volumen; el resto, en el apartado 11 con su motivo | `58eeabd` |
| El texto no se podía ampliar | Del 100 al 200 % (apartado 11) | `4979c85`, `63a48e4` |

**La barra del reproductor.** Es un `.overlay` de toda la ventana, por encima de la columna lateral. Se centra en lo que deja libre la barra lateral, y para eso usa su **ancho** y si está visible, no su posición. El motivo: al abrir un panel en una ventana estrecha, `NavigationSplitView` mide por un momento más que la ventana (1004 puntos en una de 760) y desplaza la barra lateral. Abrir o cerrar un panel ya no la mueve en ningún fotograma [prueba, a 760, 900 y 1326 con la cola y con la letra]. Con un panel abierto, la cabecera de álbum sí se corta por la derecha a 760 puntos, y su botón «Reproducir» también a 900: es de `DetailPage`, para después de la fusión.

**Pruebas nuevas.** Se rompió a propósito cada una de estas nueve cosas y las nueve veces falló alguna prueba: recargar vacío, recargar solo volviendo a escuchar, no caducar los datos, avanzar al revés, «Reducir movimiento» en el desplazamiento y en los avisos, saltar al arrastrar la barra de posición, no anunciar la búsqueda y no respetar el fin del desplazamiento en la letra.

**Dos comprobaciones de la autoprueba son más flojas que antes.** «Abrirla no repinta la página», en la cola y en la letra, dice ahora «abrirla no vuelve a cargar la página». Con `.inspector` la página se estrecha, así que recolocarse y repintarse es lo normal. Lo que ya no vigila nadie es cuánto se repinta: queda para medir (apartado 9).

**Correcciones a este documento:** la página anterior no vivía un cuarto de segundo sino medio, y ahora desaparece al momento; los estilos de texto sí cambian tres tamaños (1.2); `.searchable` no quita el teclado, lo que pesa es dónde pone el campo y el ámbito (15); y ⌃⌘U es de Música (11).

**Archivos tocados fuera del encargo inicial**, para tenerlo en cuenta al fusionar: `Navigation/RootModel.swift` (ya en la primera ronda, sin decirlo), `DisplayModels.swift` (`PageSource.reload`), `AppCore/Pages/RouteLoader.swift` y `LivePageSource.swift`, `AppCore/Library/LibraryRouteLoader.swift` y `Player/PlayerCommands.swift` (solo para que ⇧⌘↑ y ⇧⌘↓ también lleguen a los campos de texto).

### Segunda verificación

| Qué fallaba | Qué se ha hecho |
| --- | --- |
| Al abrir y cerrar la cola muy deprisa, se quedaba cerrada: el sistema avisa tarde de que ha cerrado la columna, y ese aviso cerraba la que se acababa de abrir | Manda el modelo. Un aviso que llega menos de un segundo después del último cambio no lo cierra; como la columna sí está cerrada, se vuelve a pedir que se abra |
| ⌘R sin conexión en la biblioteca no decía nada | El error llega a la página, como en el catálogo. Y en cualquier página, si la recarga tarda más de 0,4 s, sale «Actualizando» |
| ⌘= necesitaba un monitor de AppKit | Botón de SwiftUI que no se ve, y una lectura de `NSApp.currentEvent` para no robar ⇧⌘0 en el teclado español (apartado 11) |
| «Reintentar» quedaba debajo del reproductor en la ventana mínima con el texto al 200 % | La página de error respeta ese hueco y se desplaza si no cabe |
| El aviso de contenido antiguo tapaba el título | Rectángulo redondeado, abajo |
| La cápsula del reproductor se deslizaba al ocultar la barra lateral aunque estuviera puesto «Reducir movimiento» | Salta a su sitio |
| Al recargar una búsqueda sin resultados, el mensaje desaparecía y se volvía a anunciar; y la selección iba por posición | El mensaje se queda hasta que haya respuesta, y la selección sigue a la canción por su identificador |
| Con la ventana mínima y un panel abierto, las tarjetas se salían de la página | El ancho mínimo que supone `PageLayout` baja de 300 a 194 puntos |

**Lo que protegen ahora las pruebas**, además de lo anterior: que ⌥⌘→ y ⌥⌘← muevan de verdad la canción, que el tamaño del texto llegue a las vistas, que un fallo al recargar se reintente en la visita siguiente, el valor que lee VoiceOver en la letra a pantalla completa y un tope de evaluaciones de `DetailPage`: 4 al abrir la cola (2 medidas) y 30 al abrir la letra o su pantalla completa (de 20 a 25 medidas, igual antes de estos cambios).

**Lo que siguen sin proteger:** que la vista de la página elija la transición de los avisos según «Reducir movimiento» (se prueba la regla, no su uso: la autoprueba no puede cambiar ese ajuste), y que arrastrar la barra de posición a pantalla completa no salte antes de soltar (se prueba `SliderScrub` y un clic, no un arrastre).

**La autoprueba, delante.** `PRESTO_SELFTEST_FRONT=1` falla si la app no consigue ponerse delante o deja de estarlo a mitad; antes se saltaba esas comprobaciones sin fallar. Un ejecutable suelto (`swift run`) no siempre lo consigue: hay que abrirla con `open`, dentro de un `.app`. Las siete órdenes de menú que parecían fallar delante estaban bien: la prueba las ponía al día con `NSMenu.update()`, y SwiftUI solo lo hace con `menuNeedsUpdate`, que es lo que llama el sistema.

---

## 15. Dónde se busca: Apple Music o tu biblioteca

**Lo que hace Música**, según su guía ([español](https://support.apple.com/es-es/guide/music/mus896f20db7/mac), [inglés](https://support.apple.com/guide/music/search-for-music-mus896f20db7/mac)), consultada el 30-12-2026: el campo está arriba y a su derecha se elige «Apple Music», «Tu biblioteca» o «iTunes Store»; después se escribe y se pulsa Intro o una sugerencia. No dice si recuerda la elección ni qué pasa sin conexión. La [lista de atajos](https://support.apple.com/es-es/guide/music/mus1019/mac) no tiene ninguno para cambiar de ámbito, así que Presto tampoco.

**Lo que hace Presto:**

| | Apple Music | Tu biblioteca |
| --- | --- | --- |
| Al escribir | Sugerencias de Apple, hasta 8 | 5 canciones y 3 álbumes, artistas y playlists, con «Ver todo» si hay más. En cada tecla, sin esperas |
| Intro | Resultados del catálogo | Resultados de la biblioteca, por tipos |
| Sin texto | Categorías | «Busca en tu biblioteca» |
| Red | Sí | **Ninguna petición**, ni siquiera la de las categorías |
| Sin conexión | Lo dice, y no lo confunde con que no haya resultados | Igual que con ella |

En los dos: ⌘F pone el cursor en el campo, ⌘R repite la búsqueda, Esc suelta la selección y después borra el texto, y las flechas e Intro eligen. Cambiar de ámbito conserva el texto y el cursor y repite la búsqueda; quien veía resultados sigue viendo resultados. VoiceOver dice el ámbito y cuánto hay («Tu biblioteca. Resultados: 12»).

El ámbito se guarda en las preferencias, no en el estado de la escena: macOS tira el de una ventana al salir si no se le pide restaurar las ventanas.

**Cambia lo decidido en la fase 4.** Antes se veían a la vez, en dos columnas, las sugerencias y la biblioteca. Con el ámbito, cada cosa sale solo en el suyo, como en Música.

**Por qué no `.searchable` con `searchScopes`.** El motivo que daba este documento, las dos columnas, ya no vale. Quedan estos, vistos en una app de prueba en macOS 27.3:

- Pone el campo en el extremo derecho de la barra de herramientas y el ámbito debajo, a la izquierda: lejos uno de otro, y no como en Música.
- Con él las flechas no llegan a una lista propia. Las canciones y carátulas de la biblioteca tendrían que ir en el menú de `searchSuggestions`.

El selector es el del sistema: un `Picker` con `.segmented`, que trae solo el teclado, VoiceOver y el aspecto. El campo sigue siendo el que había.

**Tiempo:** de la tecla a la biblioteca pintada, 9 a 15 ms de mediana según la pasada, y hasta 44 en la peor tecla, con datos inventados y el Mac cargado.

**Letra a pantalla completa:** si el cursor estaba en Buscar al abrirla, Esc borraba lo buscado en vez de cerrarla. Ahora el campo suelta el cursor cuando la letra lo tapa.

**Sin comprobar:** el selector en la app real, con la cuenta y la biblioteca de verdad; llegar a él con Tab, que depende del ajuste «Navegación con teclado» del sistema; y oír los anuncios de VoiceOver.
