# Arquitectura de Presto

Presto es un cliente de Apple Music para macOS 26, en Swift 6 y SwiftUI, sin relación con Apple. Este es un mapa de su código. Versión en inglés: [ARCHITECTURE.md](ARCHITECTURE.md).

El código usa nombres en inglés; comentarios, descripciones de las pruebas, registros y documentación interna están en español.

Rutas relativas a `Packages/PrestoKit/Sources/`, salvo `App/`, `Packages/`, `Scripts/` y `docs/`.

## Compilar

Hace falta macOS 26 o posterior, Xcode 27 (con Xcode 26 no se ha probado) y, para la `.app`, XcodeGen: `Presto.xcodeproj` se genera a partir de `project.yml`.

```bash
make test                 # pruebas unitarias
make preview              # la interfaz con datos de mentira y carátulas dibujadas: sin cuenta ni red
make build                # la app que se publica, en build/publica/
Scripts/build.sh Release  # la app de desarrollo, en build/Build/; imprime su ruta
```

**Hay dos compilaciones de la app.** La que se publica se compila con `PRESTO_PUBLICA`: no tiene ninguna de las variables `PRESTO_…` ni los modos de prueba, y se firma con el runtime reforzado. La de desarrollo los tiene todos, y es con la que se mide y se prueba. El código de esos modos va dentro de `#if !PRESTO_PUBLICA`, una prueba lo comprueba y `Scripts/comprueba-publicacion.sh` busca restos en la app terminada. El porqué, en [fases/fase-7-seguridad-binario.md](fases/fase-7-seguridad-binario.md).

[COMPILAR.md](COMPILAR.md) explica cómo evitar que macOS pida el permiso de Apple Music tras cada compilación. Casi todo el código está en `Packages/PrestoKit`.

## Módulos

Los targets de `Packages/PrestoKit/Package.swift`:

| Módulo | Qué hace | Qué no debe hacer |
| --- | --- | --- |
| `Metrics` | Intervalos cronometrados, sonda de memoria, muestreador del hilo principal | Depender de otros módulos |
| `MusicAPI` | Cliente de la API web de Apple Music, modelos, token de la app | Pintar, guardar respuestas o escribir en la cuenta sin haberse creado con `allowsWrites` |
| `Lyrics` | Convierte las letras TTML de Apple en líneas y sílabas con tiempos | Usar la red o la interfaz |
| `Store` | SQLite con GRDB: caché de respuestas, estado pequeño, copia local de la biblioteca y búsqueda local | Usar la red o conocer los tipos de `MusicAPI` |
| `LibrarySync` | Copia la biblioteca del usuario de la API a `Store` | Escribir en la cuenta de Apple |
| `Engine` | MusicKit: permiso, token de usuario, reproductor del sistema, cola | Importar `MusicAPI` o pedir datos con MusicKit (cuesta memoria) |
| `VideoEngine` | Vídeos musicales con MusicKit JS dentro de un `WKWebView` | Dejar datos de la cuenta en disco. Es el único que importa WebKit |
| `PrestoUI` | Pantallas, componentes, modelos de presentación, textos | Conocer la API, la base de datos o MusicKit |
| `AppCore` | Une todo y traduce los datos a modelos de presentación. Declara el delegado de la app y la escena principal | Tener vistas: van en `PrestoUI` |
| `UIPreview` | Ejecutable: `PrestoUI` con datos de mentira, autotest y capturas | Tocar una cuenta. Solo usa la red para las carátulas, y con `PRESTO_PREVIEW_ARTWORK=generated` ni eso |
| `EngineProbe` | Ejecutable: mide el reproductor contra el servicio real | Lanzarse a la ligera: reproduce audio en la cuenta real |

## Dependencias

Se omiten las flechas hacia `Metrics`, del que dependen todos menos `Lyrics`.

```mermaid
graph TD
  App["App/"] --> AppCore
  AppCore --> PrestoUI & LibrarySync & Engine & VideoEngine & Store & MusicAPI & Lyrics
  LibrarySync --> MusicAPI & Store
  PrestoUI --> Lyrics & Nuke["Nuke (externo)"]
  Store --> GRDB["GRDB (externo)"]
  UIPreview --> PrestoUI & Lyrics
  EngineProbe --> Engine
```

La regla: **la interfaz y el lado de los datos no se ven nunca; solo `AppCore` ve los dos.** `PrestoUI` tiene sus propios modelos de presentación (`PrestoUI/DisplayModels.swift`: `Route`, `PageContent`, `TrackRow`, `MediaCard`…), que `AppCore` construye desde la API (`DisplayMapper`) o la base de datos (`LibraryMapper`).

Cuando una capa de abajo necesita algo de arriba, declara un protocolo o un struct de clausuras que rellena otro: `PageSource` (cuatro protocolos en uno: páginas, reproducción, biblioteca y favoritos) y `SearchSource` (los implementan `AppCore` y `UIPreview`), `PlayerBarActions`, `LibraryTransport`, `UserTokenProviding`.

## Tres recorridos por el código

### 1. Arrancar y pintar la biblioteca

1. `App/PrestoApp.swift` llama a `AppBootstrap.start()`. En Release, antes se relanza para gastar menos memoria (`AppCore/CompactMalloc.swift`).
2. `start()` crea `AppEnvironment.shared`, que abre la base de datos y construye las piezas principales (el motor de audio se crea más tarde), sin tocar la red.
3. `PrestoScene` pone un `RootView` en la ventana principal y le da `LivePageSource` como `PageSource`. Alrededor, `FirstRunGate` (`PrestoUI/Onboarding/`) enseña las pantallas de la primera ejecución mientras falte el permiso, la cuenta o la conexión; quien ya ha entrado alguna vez no la ve ni la espera. `RootModel` pide `cachedSidebar()` y crea un `PageModel` para la ruta actual (Inicio, salvo que se diga otra).
4. `PageModel` pide `cachedState(for:)`, que tiene que responder sin red, y luego se suscribe a `states(for:)`.
5. `LivePageSource` elige el cargador de la ruta:
   - Las secciones y páginas de la biblioteca (`LibraryPage`) las carga `LibraryRouteLoader` desde SQLite: lo primero de forma síncrona (100 elementos en Álbumes y Canciones) y el resto fuera del hilo principal. Hasta la primera sincronización, usa la API.
   - Todo lo demás, Inicio incluido, es una `PageRecipe` (`Recipes.recipe(for:)`) que ejecuta `RouteLoader`. Monta la página desde la caché de respuestas y, si es más vieja que la `freshness` de la receta, la vuelve a pedir.
   - Los conciertos de Inicio (`HomeRecipe`) son otra petición, que solo se hace si en Ajustes hay una ciudad o la ubicación encendida. `ConcertLocation` decide dónde buscar, y al cambiar, `LivePageSource.searchConcerts(_:)` rehace la página con lo que siga valiendo ([detalle](fases/fase-10-conciertos.md)).
6. La sincronización arranca cuando se ha pintado la primera página, aunque sea de error (o a los 30 s): `AppBootstrap.watchFirstContent()`. Sus cambios hacen que los cargadores afectados vuelvan a leer.

### 2. Pulsar una canción hasta que suena

1. Un doble clic en una fila (`PrestoUI/Components/TrackRowView.swift`), o Intro, llama a `RootModel.play(_:in:)`. El botón de reproducir de la fila llama a `playOrPause`.
2. `RootModel` llama a `PageSource.play`. `LivePageSource.play` manda los vídeos musicales a `VideoCoordinator` y las canciones a `PlayerCoordinator`, con el contenido ya en memoria.
3. `PlayableMapper.queue(startingAt:in:)` convierte los `TrackRow` de la página en `PlayableTrack`: el resto de la página pasa a ser la cola.
4. `PlayerCoordinator` crea el `PlayerEngine` la primera vez, llama a `play(_:startingAt:)` y copia en el acto su estado a `PlayerBarModel`: la barra muestra la canción cargando antes de que suene.
5. `PlayerEngine.play` carga su `PlaybackQueue` y toma el camino más corto: una pista preparada de antemano, volver al segundo cero si ya es la actual, un salto si es la siguiente en la cola del sistema o, si no, una cola nueva.
6. La orden cede antes un milisegundo para pintar. Si hace falta una cola nueva, `MusicKitBackend` construye un recurso JSON mínimo (`PlayableTrack.resourceJSON()`), lo decodifica como `Song` o `Station` de MusicKit, asigna `ApplicationMusicPlayer.shared.queue` y llama a `play()`. Los otros caminos solo mueven la posición, saltan o reproducen.
7. Al primer avance del reloj del reproductor el motor pasa a `.playing`; el coordinador lo observa y actualiza la barra. La orden sigue abierta hasta que `StartDetector` ve el reloj estable. Una emisora no tiene un reloj fiable: en ella basta con que el sistema diga que suena.

Pasar el ratón por una fila prepara la canción antes del clic (`PageSource.prepare`).

### 3. Teclear una búsqueda

1. El campo de `PrestoUI/Search/SearchPage.swift` llama a `SearchModel.setText` con cada pulsación. El modelo limpia los espacios, sube un contador de generación y cancela la petición anterior.
2. Después manda el ámbito, que se recuerda.
   - **Tu biblioteca:** se llama de forma síncrona a `SearchSource.searchLibrary`, que llega a `LibraryStore.search`: busca los títulos que empiezan por lo escrito y después usa los índices de texto completo (FTS5) de SQLite. Los resultados salen en el mismo fotograma que la letra.
   - **Apple Music** (el de partida): `LiveSearchSource.suggestions(for:)` espera 80 ms, pide sugerencias a la API y recuerda las respuestas recientes. `SearchModel` descarta las de una generación anterior.
3. Lo que se ofrece sale en un panel que cuelga del campo (`PrestoUI/Search/SearchPanel.swift`). La página de debajo no cambia, ni se vuelve a evaluar, hasta que se busca.
4. Intro llama a `SearchModel.submit()`. En Apple Music, `results(for:)` devuelve una `Route` que se carga como cualquier página.
5. Lo que se abre o se pone desde el panel o los resultados se apunta en `RecentSearches`, que enseña Buscar encima de las categorías. Se guarda en la base de Presto, no sale del Mac y se borra con la cuenta.

## Reproducción

**Las canciones y las emisoras** suenan con el `ApplicationMusicPlayer` nativo de MusicKit (`Engine/PlayerBackend.swift`). Al ser el del sistema, Presto no tiene código de DRM ni de licencias. [MOTOR.md](MOTOR.md) recoge las medidas detrás de esta elección. En una emisora de canciones la cola es del sistema, y Presto solo le pide saltos (`Engine/StationPlayback.swift`).

Sin cuenta de desarrollador de pago, MusicKit no crea tokens de app: Presto le da el de abajo.

El reproductor de MusicKit solo se toca desde el hilo principal: leer la posición mientras el sistema la cambia cierra la app. `PositionReader` la lee sin esperar, y `MainThreadExecutor` ejecuta ahí las llamadas asíncronas de MusicKit.

La cola entera vive en `Engine/PlaybackQueue.swift` (lo que pinta la interfaz es `PrestoUI/Player/QueueDisplay.swift`); al sistema solo se le da la anterior, la actual y las dos siguientes (`QueueWindow`). Así una lista larga arranca como un álbum y reordenarla no rehace la cola del sistema.

`ApplicationMusicPlayer` no tiene volumen en macOS. `Engine/RelativeVolumeControl.swift` llama a `setRelativeVolume:` en el reproductor que hay debajo, un método que **no está en las cabeceras públicas de Apple**. Si desaparece, el control de volumen se desactiva y la reproducción sigue funcionando. El fundido entre canciones (`Engine/CrossfadeControl.swift`) también depende de una función que no es pública: viene apagado, y si la función no está, su ajuste no se enseña.

La reproducción automática (`AppCore/Player/Autoplay.swift`, apagada de serie) mantiene al final de la cola diez canciones parecidas: del catálogo o, si no se puede, de la biblioteca (`SimilarSongs.swift`). Son canciones sueltas; con una emisora no se sigue nunca.

**Los vídeos musicales son lo único que usa una vista web**, porque MusicKit nativo no enseña vídeo en macOS. `VideoEngine` carga MusicKit JS de Apple, siempre desde sus servidores, en un `WKWebView` que no guarda nada en disco y cuya página principal no puede navegar a ningún otro sitio. La vista solo existe mientras la ventana de vídeo está abierta. `VideoCoordinator` impide que la música y el vídeo suenen a la vez.

## Tokens y red

| Qué | De dónde sale | Dónde se guarda |
| --- | --- | --- |
| Token de la app | El token público del reproductor web de Apple: `WebDeveloperTokenProvider` lo lee del script que sirve `music.apple.com` | `~/Library/Application Support/Presto/developer-token.json`, legible solo por su dueño |
| Token de usuario (identifica la cuenta) | El sistema, a través de MusicKit (`Engine/MusicSession.swift`), para la cuenta configurada en el Mac | Presto no lo escribe en disco; se lo pasa a la vista web de vídeo cuando hace falta |
| Tienda e idioma | Una petición la primera vez, y otra al cambiar de cuenta (`APIAccess`) | Tabla `appState` |
| De qué cuenta es la biblioteca guardada | Un resumen SHA-256 del identificador de la emisora personal (`AccountIdentity`) | Tabla `libraryInfo` |

Si Apple cambia su reproductor web, obtener el token de la app fallará con `DeveloperTokenError`.

No hay pantalla de inicio de sesión: Presto usa la cuenta del Mac y no puede cerrar su sesión; «Cerrar sesión» hace que deje de pedir el token (`AccountSession`), para la reproducción, cierra el vídeo si lo hay y borra la biblioteca local, las imágenes guardadas y lo que había en caché de la cuenta, con las letras y la emisora personal. Las páginas y búsquedas del catálogo se quedan en la caché.

Las peticiones a la API van a `amp-api.music.apple.com` sin cookies ni caché de URL. Una redirección solo se sigue al mismo origen o, por HTTPS, a `apple.com` y sus subdominios (`MusicAPI/RedirectGuard.swift`), para que el token de la cuenta no salga de Apple. El resto de servidores también son de Apple.

## Base de datos

Hay un único fichero SQLite, `Presto.sqlite`, en `~/Library/Application Support/Presto/` (o en `PRESTO_DATA_DIR`).

| Tablas | Contenido |
| --- | --- |
| `response`, `responseBody` | **Caché** de respuestas de la API, comprimidas, con un tope de 200 MB |
| `appState` | Valores pequeños: tienda, volumen, reproducción automática |
| `librarySong`, `libraryAlbum`, `libraryArtist`, `libraryPlaylist`, `libraryPlaylistTrack` y afines | Copia local de la biblioteca del usuario |
| `library…Search` | Índices de búsqueda FTS5 |
| `librarySync`, `librarySyncPage`, `libraryInfo` | Avance de la sincronización y cuenta |
| `libraryFavorite`, `libraryAwaitedAlbum` | Lo que se sabe de los favoritos (y de «Sugerir menos», como `song.less`); álbumes añadidos desde Presto cuyas canciones aún no han llegado |

Las migraciones están en `Store/Migrations.swift` (ahora son siete). Las nuevas se añaden al final, y una publicada no se edita ni se renombra.

**Aquí no puede guardarse nada irrecuperable.** Un fichero dañado, que no se puede migrar o que viene de una versión más nueva se borra y se crea de nuevo.

Las preferencias están en `UserDefaults` y las carátulas, en `~/Library/Caches/app.presto.Presto/`.

## Sincronización de la biblioteca

`LibraryService` ejecuta `LibrarySynchronizer` cada cinco minutos, y reintenta antes si algo falla.

- `LibraryService` comprueba de quién es la cuenta al arrancar y cada vez que el sistema entrega un token distinto. Si ha cambiado, borra la biblioteca local y los datos guardados de la cuenta antes de sincronizar.
- Los álbumes y las playlists se leen primero; las pistas de las playlists, lo último.
- La primera lectura de álbumes, canciones y artistas va por páginas de 100, cuatro a la vez; cada una se guarda con su marca de avance, así que si se interrumpe, continúa.
- Las siguientes vueltas comparan el total y el elemento más reciente, traen las altas y vuelven a leer una lista entera cuando eso no basta; una vez por semana, todo. Solo se borra tras una lectura completa y coherente.
- Los cambios del usuario se aplican primero en local; `LibraryEditJournal` los mantiene hasta que las listas de Apple los recogen.

## Concurrencia

El paquete usa el modo de lenguaje Swift 6.

- **Hilo principal (`@MainActor`):** las vistas y sus modelos, `AppEnvironment`, los cargadores de página, `LivePageSource`, `LibraryService`, `LibraryEditor`, `PlayerCoordinator`, `PlayerEngine`, `VideoCoordinator`, `VideoEngine`, `APIAccess`.
- **Actores:** `WebDeveloperTokenProvider`, `LibrarySynchronizer` y una caché privada de la tienda en `MusicAPIClient`.
- **Fuera del hilo principal (`@concurrent`):** la red y la decodificación de `MusicAPIClient`, `RecipeRunner.load`, cada sincronización, las lecturas asíncronas de la caché.
- **En un hilo propio con su bucle de eventos:** Core Location (`LocationReader`). Sus llamadas esperan a `locationd`, que puede tardar lo que sea ([detalle](fases/fase-10-conciertos.md#10-abrir-presto-no-espera-a-locationd)).
- **Clases seguras entre hilos, con cerrojos:** `ResponseCache`, `StateStore`, el diario de cambios de la biblioteca, el búfer de `Metrics`.

Las lecturas de caché y biblioteca del primer fotograma, y la búsqueda en la biblioteca, son síncronas en el hilo principal **a propósito**. Que sigan siendo pequeñas.

## Pruebas

**Las pruebas unitarias** (Swift Testing) están en `Packages/PrestoKit/Tests/`, un target por módulo de biblioteca. Cuatro targets compartidos ayudan: `EngineTestSupport` (`FakeBackend`, un reproductor de mentira), `LibraryTestSupport` (`FakeAppleMusic`, una biblioteca de mentira), `HTTPTestSupport` (un servidor web de mentira) y `PreferencesTestSupport` (preferencias de usar y tirar: con un nombre propio, macOS deja un archivo en `~/Library/Preferences`). `Packages/PrestoKit/Tests/PrestoUITests/Mounted.swift` monta vistas reales en una ventana oculta y lee lo que leería VoiceOver.

Las que llaman a Apple están apagadas (`PRESTO_LIVE_TESTS=1`; catálogo público, solo lectura). Unas pocas pueden leer además respuestas grabadas de la carpeta que diga `PRESTO_FIXTURES_DIR` (con `fixtures/me` y `api-recon/raw` dentro). Tenla **fuera del repositorio**, para que no se puedan subir; sin ella se saltan o usan datos sintéticos.

**Para añadir una prueba,** pon un archivo en el target de pruebas del módulo. No hay que registrarlo:

```swift
import Testing
@testable import AppCore

@Test func languageFallsBackToTheStorefront() {
    #expect(LanguageChooser.choose(preferred: ["fr-FR"], supported: ["es-ES", "ca"], fallback: "es-ES") == "es-ES")
}
```

Se lanza con `swift test --filter languageFallsBackToTheStorefront`. Una prueba no debe depender del reloj real: inyecta un reloj o una fecha, o espera a una condición.

**Autotest.** `PRESTO_SELFTEST=1 swift run -c release UIPreview` maneja la interfaz con clics y teclas simulados e imprime tiempos, repintados y memoria. `PRESTO_SELFTEST_ONLY=player` ejecuta una sola parte; los nombres están en `UIPreview/SelfTest.swift`. Sale con 2, sin probar nada, si su ventana está en otro espacio (por ejemplo, con otra app a pantalla completa), y al final cuenta lo que se ha tenido que saltar.

**Capturas.** `PRESTO_SNAPSHOT=/tmp/a.png PRESTO_ROUTE=library-albums PRESTO_PREVIEW_ARTWORK=generated swift run UIPreview` guarda la ventana y sale. Sin `generated` descarga carátulas reales, que no pueden acabar en una imagen publicada. `make screenshots` hace las del README.

**Medidas.** Cronometra con `Metrics.begin`; el panel de depuración (⇧⌘D) lista las muestras. `BodyCount` cuenta los repintados de las vistas y `Scripts/measure.sh` mide la app.

`Scripts/measure.sh`, `Scripts/api-probe.sh` y los `*-check.sh` usan una cuenta real: léelos antes. Dos escriben en ella: `edit-check.sh --contra-mi-cuenta`, que deshace lo que hace, y `api-probe.sh`. El primero pasa casi siempre por `LibraryEditor`, pero deshace algunas cosas con peticiones directas; el segundo las envía todas directamente.

## Reglas de la casa

**SwiftUI es el único framework de interfaz.** Usa los componentes del sistema; uno propio necesita una medida que lo justifique. AppKit solo entra donde SwiftUI no tiene equivalente:

| Excepción (en `PrestoUI/` salvo que se diga) | Por qué |
| --- | --- |
| `Support/WindowVisibility.swift` | Saber si la ventana está tapada, minimizada o a pantalla completa |
| `Navigation/SidebarFoldsInPlace.swift` | Que la ventana no crezca al volver la barra lateral |
| `Video/VideoSurface.swift`, `Video/VideoPlayerModel.swift`, `VideoEngine/` | Alojan la vista web (una `NSView`) y siguen la pantalla completa |
| `MiniPlayer/WindowLevelSetter.swift` | `windowLevel(_:)` no mueve una ventana que ya está abierta |
| `MiniPlayer/MiniPlayerView.swift` | Saber si el foco ha llegado con el tabulador |
| `Artwork/`, `Lyrics/ArtworkBackdrop.swift` | Nuke entrega `NSImage` en macOS, y un vídeo sin controles necesita `AVPlayerLayer` |
| `Pages/CoverPalette.swift` (`TitlebarAppearance`) | El modo claro u oscuro de la barra de título según el color de la página |
| `Lyrics/TitlebarControls.swift`, `Lyrics/Covered.swift` | La letra a ventana completa: controles junto a los botones de la ventana, y el foco fuera de lo que tapa |
| `Navigation/NowPlayingMotion.swift`, `Player/NowPlayingCover.swift` (`CommandKeyReader`) | «Ahora suena» pasa por encima de la ventana como una sola capa, y la carátula lee ⌘ con el ratón encima |
| `Support/WindowPlace.swift` | Abre el minirreproductor y la ventana de «Ahora suena» donde se dejaron, siempre enteras |
| `Player/EqualizerIcon.swift` | Las barras animadas las mueve Core Animation, sin trabajo por fotograma en la app |
| `Player/PlayerCommands.swift` (`PlayerKeyGuard`) | Que Espacio y ⌘ con flechas lleguen a los campos de texto |
| `Search/SearchPage.swift` (`ScopeSegments`) | El selector segmentado de SwiftUI no crece con el tamaño del texto |
| `Support/DoubleTap.swift` | Usa el intervalo de doble clic del sistema, y lee ⌘ y ⇧ |
| `Support/ListFocus.swift`, `Support/SelectionInk.swift` | «Seleccionar todo» del menú Edición, y los colores de selección del sistema fuera de una `List` |
| `Support/TextSize.swift` | Saber si está pulsada Mayúsculas en un atajo de menú |
| `Support/DockMenu.swift` | SwiftUI no tiene menú del Dock |
| `Components/MenuCommand.swift`, `Info/InfoModel.swift` | Portapapeles, para copiar un enlace |
| `AppCore/PrestoScene.swift` | Delegado de la app: guardar al salir, seguir abierta sin ventanas, menú del Dock |
| `AppCore/Player/AppPresence.swift` | Saber si se ve alguna ventana y cuándo despierta el Mac |
| `Snapshot/`, `AppCore/Measure/` | Herramientas de capturas y medidas |

Cada excepción nueva explica su porqué en el código.

**Accesibilidad.** Cada control lleva etiqueta, y valor o pista si hace falta. Nada se alcanza solo con un gesto o pasando el ratón: añade una acción de accesibilidad o una orden de menú. Respeta Reducir movimiento (`PrestoUI/Support/Motion.swift`), Reducir transparencia y Aumentar contraste; el color nunca es la única señal. La app amplía el texto por su cuenta: usa `.prestoFont`, `@TextScaled` y `.prestoLineLimit`.

**Dos idiomas.** Cada texto de la interfaz está en `en.lproj` y en `es.lproj`, en `PrestoUI/Resources` y en `AppCore/Resources`. Las claves de `PrestoUI` son los casos de `L10n`. Las pruebas fallan si los dos idiomas no tienen las mismas claves. El texto del permiso de Apple Music está en `App/en.lproj` y `App/es.lproj`.

**La edición de la biblioteca va tras su puerta.** Las escrituras son un tipo aparte (`APIWriteRequest`), se rechazan sin `allowsWrites`, y toda orden de la interfaz pasa por `LibraryEditor`, que mira el interruptor de Ajustes. **Ese interruptor viene encendido.** En la app de desarrollo, `PRESTO_ALLOW_LIBRARY_WRITES=0` las apaga, y en los modos automáticos (`LibraryEditor.unattendedModes`) vienen apagadas. Una variable `PRESTO_…` nueva hay que apuntarla en las listas que comprueba `Packages/PrestoKit/Tests/AppCoreTests/LibraryEditorTests.swift`.

**Ningún dato personal en el repositorio:** ni tokens, ni respuestas de tu cuenta, ni nombres de tu biblioteca, ni capturas de ella, ni letras, ni rutas de tu carpeta de usuario. No imprimas tokens. No copies MusicKit JS al repositorio.

## Quiero cambiar…

| …esto | Mira aquí |
| --- | --- |
| Una pantalla o una ruta nueva | `Route` en `PrestoUI/DisplayModels.swift`, `AppCore/Pages/Recipes.swift` o `AppCore/Library/LibraryPage.swift`, `PrestoUI/Pages/` |
| Las filas de canciones | `PrestoUI/Components/TrackRowView.swift` |
| La tabla de Canciones: sus filas dibujadas, la cabecera y las columnas | `PrestoUI/Pages/SongsPage.swift`, `PrestoUI/Pages/SongColumns.swift` |
| La barra del reproductor o la cola | `PrestoUI/Player/`, `PrestoUI/Queue/`, `AppCore/Player/PlayerCoordinator.swift` |
| El comportamiento al reproducir | `Engine/PlayerEngine.swift`, `Engine/PlaybackQueue.swift`, `Engine/QueueWindow.swift` |
| Una petición o un campo de la API | `MusicAPI/Endpoints.swift`, `MusicAPI/Models.swift` |
| Cómo una respuesta se convierte en página | `AppCore/Pages/DisplayMapper.swift`, `AppCore/Pages/CatalogMapper.swift` |
| Una tabla o una consulta | `Store/Migrations.swift`, `Store/Library/` |
| La sincronización | `LibrarySync/SyncRun.swift` |
| Una orden de edición | `AppCore/Library/LibraryEditor.swift` y sus extensiones, `PrestoUI/Components/LibraryMenu.swift` |
| Fijados, carpetas y arrastrar | `PrestoUI/Navigation/`, `AppCore/Library/LibraryEditor+Organizing.swift` |
| Obtener información | `PrestoUI/Info/`, `AppCore/Pages/InfoMapper.swift` |
| La búsqueda | `PrestoUI/Search/`, `AppCore/Search/`, `Store/Library/LibrarySearch.swift` |
| La letra | `Lyrics/`, `PrestoUI/Lyrics/`, `AppCore/Lyrics/` |
| Menús y atajos | Barra de menús: `PrestoCommands` en `PrestoUI/RootView.swift`, `PrestoUI/Support/MenuBar.swift` y `PrestoUI/Components/SongBar.swift`. Clic derecho y «…»: `PrestoUI/Components/MenuOrder.swift` (el orden) y `MenuCommand.swift`. La lista de atajos para el usuario está en [ATAJOS.md](ATAJOS.md) y [SHORTCUTS.md](SHORTCUTS.md): si cambia uno, cámbialo ahí |
| Los Ajustes | `PrestoUI/Settings/` |
| La primera ejecución | `PrestoUI/Onboarding/`, `AppCore/Account/FirstRunLive.swift` |
| Los videoclips | `VideoEngine/`, `PrestoUI/Video/`, `AppCore/Video/` |
| Las carátulas y las ilustraciones dinámicas | `PrestoUI/Artwork/`, `AppCore/Artwork/` |
| Los textos de la interfaz | `PrestoUI/Support/L10n.swift`, `PrestoUI/Resources/`, `AppCore/Resources/` |

## Glosario

- **Catálogo / biblioteca:** todo Apple Music / lo guardado por el usuario. La misma canción tiene un id distinto en cada uno.
- **Tienda (storefront):** la tienda del país de la cuenta.
- **Ruta (`Route`):** un destino de navegación. **Página:** lo que enseña.
- **Receta:** cómo montar una página con respuestas de la API. **Cargador:** quien la mantiene al día.
- **Estantería (`Shelf`):** una fila horizontal de tarjetas. **Tarjeta / fila:** un álbum, playlist o emisora / una canción en una lista.
- **Preparar:** cargar una canción antes de que se pida.
- **Ventana de la cola:** la parte de la cola que se le da al reproductor del sistema.
