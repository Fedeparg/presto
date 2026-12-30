# Fase 8 — Auditoría de la interfaz frente a los estándares de Apple

Rama `trabajo/fase-8-auditoria`, sobre `fase-8-interfaz`. Equipo: macOS 27.3.1, Xcode 27.3; la app pide macOS 26 como mínimo.

**La regla.** SwiftUI es la base única de la interfaz. AppKit solo entra donde SwiftUI no tiene equivalente, como excepción contada y con su motivo; nunca como alternativa de rendimiento pieza a pieza. Si una pantalla no cumple su tope con SwiftUI, se documenta con su medida y decide el usuario.

**Cómo leer este documento.** Cada afirmación lleva su origen cuando no es evidente:

- **[código]**: leído en este repositorio.
- **[captura]**: visto en una captura real de Presto (con el cristal del sistema) junto a una de Música.
- **[Apple]**: leído en la página enlazada.
- **[supuesto]**: no comprobado.

## Resumen

La interfaz **ya es SwiftUI casi entera**. No hay `NSHostingView`, `NSTableView`, `NSCollectionView` ni controladores de AppKit [código]. De AppKit quedan tres vistas puente, dos monitores de eventos, el delegado de la app, el tipo `NSImage` de las carátulas, cuatro colores y la herramienta de capturas.

Lo que se aparta de Apple no es tanto el framework como **los componentes**: hay SwiftUI dibujado a mano donde existe un control estándar (campo de búsqueda, botones de cristal, paneles laterales, panel de depuración) y faltan piezas de cualquier app de Mac (Ajustes, mostrar u ocultar la barra lateral, botón Adelante, buscar dentro de una página, restaurar dónde se estaba).

---

## 1. Inventario por framework

Rutas dentro de `Packages/PrestoKit/Sources/`.

### 1.1 AppKit en la interfaz

| Pieza | Dónde | Por qué se puso | Medida que lo respalde | Equivalente en SwiftUI |
| --- | --- | --- | --- | --- |
| `ScrollWheelSensor`: `NSViewRepresentable`, `NSView` y monitor de `.scrollWheel` | `PrestoUI/Lyrics/LyricsColumn.swift:279` | Saber que quien desplaza la letra es el usuario y no la canción | Ninguna; el comentario dice que SwiftUI no lo distingue con la rueda | `onScrollPhaseChange`: `.interacting` es del usuario y `.animating` del código ([ScrollPhase](https://developer.apple.com/documentation/swiftui/scrollphase)). La página no dice qué da una rueda de ratón: hay que probarlo |
| `WindowVisibilityReader`: `NSViewRepresentable`, `NSView` y aviso de ocultación | `PrestoUI/Support/WindowVisibility.swift:6` | Parar los relojes con la ventana tapada, minimizada o la pantalla bloqueada | Sí, fase 2: 2,0 ms/s a la vista, 0,2 oculta, 0,0 en pausa | `scenePhase`. La [documentación](https://developer.apple.com/documentation/swiftui/scenephase) no habla de ventanas tapadas en macOS: hay que probarlo |
| `NSApp.sendAction(selectAll)` | `PrestoUI/Search/SearchPage.swift:52` | ⌘F selecciona lo que ya hay escrito | No | `TextField(text:selection:)` con `TextSelection` |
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
| Campo de búsqueda (cápsula, lupa, borrar, anillo de foco) | `Search/SearchPage.swift:60-135` | `.searchable` con `searchFocused`: en macOS va al extremo de la barra de herramientas ([guía](https://developer.apple.com/documentation/swiftui/adding-a-search-interface-to-your-app)) | No para el campo. Sí para las filas de sugerencias: crear filas en cada letra costaba varias veces más (fase 4) |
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

Las medidas citadas como «autotest» son `PRESTO_SELFTEST=1 swift run -c release UIPreview`.

| N.º | Cambio | Archivos | Componente | Riesgo y cómo medirlo | Tamaño | Decisión |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | Quitar el monitor de la rueda en la letra | `LyricsColumn.swift` | `onScrollPhaseChange` | Bajo; autotest `lyrics` y prueba con rueda real | Pequeño | Hacer midiendo |
| 2 | Barra lateral ocultable, Adelante, menús de Visualización | `RootView.swift` | `SidebarCommands`, `ToolbarItem`, `CommandGroup` | Bajo; autotest `nav` | Pequeño | Hacer ya |
| 3 | Campo de búsqueda | `SearchPage.swift` | `.searchable`, `searchFocused` | Medio: tope de una letra en el mismo fotograma; autotest `search` | Medio | Hacer midiendo |
| 4 | Paneles laterales | `RootView.swift`, `LyricsPanel.swift`, `Queue/` | `.inspector` | **Alto**: estrecha y repinta la página; autotest `player` y `lyrics` | Medio | Hacer midiendo, los dos paneles a la vez |
| 5 | Botones de cristal estándar | `ShelfView.swift`, `LyricsPanel.swift` | `.buttonStyle(.glass)` | Bajo; autotest `nav` | Pequeño | Hacer ya |
| 6 | Estilos de texto en lugar de tamaños fijos | Toda la interfaz | `.font(.body)` y similares | Nulo previsto; autotest | Medio | Hacer ya |
| 7 | Cristal fuera del contenido | `PageView.swift` | `.regularMaterial` | Bajo | Pequeño | Hacer ya |
| 8 | Colores sin AppKit | `Glass.swift` y otros | `.background`, `.windowBackground` | Bajo; comparar capturas | Pequeño | Hacer ya |
| 9 | Panel de depuración | `DebugPanel.swift`, `PrestoScene.swift` | `UtilityWindow` | Bajo; arranque con `measure.sh` | Medio | Hacer midiendo |
| 10 | Foto del artista bajo la barra lateral | `ArtistPage.swift` | `backgroundExtensionEffect()` | Medio: duplica y desenfoca la imagen; memoria | Pequeño | Hacer midiendo, tras la fusión |
| 11 | Visibilidad de la ventana | `WindowVisibility.swift` | `scenePhase` | Medio: si no avisa al taparse, sube el consumo | Pequeño | Hacer midiendo |
| 12 | Título de la ventana y volver a la última sección | `RootView.swift` | `navigationTitle`, `SceneStorage` | Bajo; arranque con `measure.sh` | Pequeño | Hacer ya |
| 13 | Posición a pantalla completa | `LyricsFullScreen.swift` | `Slider` | Bajo: dos repintados por segundo | Pequeño | Hacer midiendo |
| 14 | Tabla de Canciones | `PageView.swift` | `Table` | **Alto**: 3.000 filas; desplazamiento y memoria | Grande | Hacer midiendo |
| 15 | Arrastrar canciones a playlists | Filas y barra lateral | `draggable`, `dropDestination` | Bajo | Medio | Tras la fusión |
| 16 | Ventana de Ajustes | `PrestoScene.swift` | `Settings` | Nulo | Pequeño | Decide el usuario su contenido |
| — | Historial y cambio de página | `NavigationModel.swift`, `RootView.swift` | `NavigationStack` | Alto: tope de 50 ms al volver | Grande | Dejar propio: no es AppKit y mantiene las páginas cercanas; falta medir la alternativa |
| — | Esqueleto de carga | `PageSkeletonView.swift` | `.redacted` | — | — | Dejar propio: `.redacted` necesita crear las vistas reales con datos falsos |
| — | Degradado de la letra | `LyricsFullScreen.swift` | `MeshGradient` | 22 MB más (fase 5) | — | Dejar el degradado lineal, que también es de SwiftUI |

---

## 6. Qué migrar después de la fusión

Archivos que ahora tienen otros agentes:

| Archivo | Qué migrar | Medida necesaria |
| --- | --- | --- |
| `Player/EqualizerIcon.swift` | De `CALayer` a `symbolEffect` sobre `waveform`; quita también `NSColor` de `TrackRowView.swift:176` | Procesador por segundo sonando (referencia: 2,0 ms/s) |
| `Player/PlayerCommands.swift:39` | Monitor de teclado por atajos que se desactivan con el foco en un campo | Autotest `player`, escribiendo espacios en la búsqueda |
| `Player/PlayerBarView.swift` | Botones estándar, `Slider` o `ProgressView` en la línea de tiempo, `GlassEffectContainer`, y `safeAreaBar` en vez de superposición | Procesador por segundo y repintados de la página |
| `Queue/` | `List` con `onMove`; `.inspector` junto con la letra | 2.000 canciones: 32 ms la primera vez y de 1,9 a 19,5 después |
| `Navigation/SidebarView.swift` | Ya es `List(.sidebar)`. **No** seguir la idea de la fase 6 de hacer una propia | — |
| `Components/TrackRowView.swift` | Selección y teclado de `List` o `Table`; estilos de texto | Desplazamiento de 3.000 filas (3,7 ms) |
| `Components/CardViews.swift` | Estilos de texto | Desplazamiento de la cuadrícula (2,5 ms) |
| `Pages/DetailPage.swift` | Reproducir y Aleatorio con `.glassProminent` y `.glass`, o `.borderedProminent`; color de fondo sin `nsColor` | Abrir un álbum |
| `Pages/ArtistPage.swift` | `backgroundExtensionEffect()`; color de fondo sin `nsColor` | Memoria y abrir un artista |
| `Artwork/` | `CGImage` en lugar de `NSImage`; color de fondo; después, `LyricsFullScreen.swift:74` | Memoria y desplazamiento |
