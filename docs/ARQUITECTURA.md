# Arquitectura de Presto

Presto es un cliente de Apple Music para macOS 26, en Swift 6 y SwiftUI, sin relación con Apple. Este es un mapa de su código. Versión en inglés: [ARCHITECTURE.md](ARCHITECTURE.md).

El código usa nombres en inglés; comentarios, descripciones de las pruebas, registros y documentación interna están en español.

Rutas relativas a `Packages/PrestoKit/Sources/`, salvo `App/`, `Packages/`, `Scripts/`, y `docs/`.

## Compilar

Hace falta macOS 26 o posterior, Xcode 27 (con Xcode 26 no se ha probado) y, para la `.app`, XcodeGen: `Presto.xcodeproj` se genera a partir de `project.yml`.

```bash
cd Packages/PrestoKit && swift test          # pruebas unitarias
cd Packages/PrestoKit && swift run UIPreview # la interfaz con datos de mentira, sin cuenta
Scripts/build.sh Release                     # imprime la ruta de Presto.app
```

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
| `UIPreview` | Ejecutable: `PrestoUI` con datos de mentira, autotest y capturas | Tocar una cuenta. Solo usa la red para las carátulas |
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

Cuando una capa de abajo necesita algo de arriba, declara un protocolo o un struct de clausuras que rellena otro: `PageSource` y `SearchSource` (los implementan `AppCore` y `UIPreview`), `PlayerBarActions`, `LibraryTransport`, `UserTokenProviding`.

## Tres recorridos por el código

### 1. Arrancar y pintar la biblioteca

1. `App/PrestoApp.swift` llama a `AppBootstrap.start()`. En Release, antes se relanza para gastar menos memoria (`AppCore/CompactMalloc.swift`).
2. `start()` crea `AppEnvironment.shared`, que abre la base de datos y construye las piezas principales (el motor de audio se crea más tarde), sin tocar la red.
3. `PrestoScene` pone un `RootView` en la ventana principal y le da `LivePageSource` como `PageSource`. `RootModel` pide `cachedSidebar()` y crea un `PageModel` para la ruta actual (Inicio, salvo que se diga otra).
4. `PageModel` pide `cachedState(for:)`, que tiene que responder sin red, y luego se suscribe a `states(for:)`.
5. `LivePageSource` elige el cargador de la ruta:
   - Las secciones y páginas de la biblioteca (`LibraryPage`) las carga `LibraryRouteLoader` desde SQLite: lo primero de forma síncrona (100 elementos en Álbumes y Canciones) y el resto fuera del hilo principal. Hasta la primera sincronización, usa la API.
   - Todo lo demás, Inicio incluido, es una `PageRecipe` (`Recipes.recipe(for:)`) que ejecuta `RouteLoader`. Monta la página desde la caché de respuestas y, si es más vieja que la `freshness` de la receta, la vuelve a pedir.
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
3. Intro llama a `SearchModel.submit()`. En Apple Music, `results(for:)` devuelve una `Route` que se carga como cualquier página.

## Reproducción

**Las canciones y las emisoras** suenan con el `ApplicationMusicPlayer` nativo de MusicKit (`Engine/PlayerBackend.swift`). Al ser el del sistema, Presto no tiene código de DRM ni de licencias. `docs/MOTOR.md` recoge las medidas detrás de esta elección.

Sin cuenta de desarrollador de pago, MusicKit no crea tokens de app: Presto le da el de abajo.

La cola entera vive en `Engine/PlaybackQueue.swift`; al sistema solo se le da la anterior, la actual y las dos siguientes (`QueueWindow`). Así una lista larga arranca como un álbum y reordenarla no rehace la cola del sistema.

`ApplicationMusicPlayer` no tiene volumen en macOS. `Engine/RelativeVolumeControl.swift` llama a `setRelativeVolume:` en el reproductor que hay debajo, un método que **no está en las cabeceras públicas de Apple**. Si desaparece, el control de volumen se desactiva y la reproducción sigue funcionando.

**Los vídeos musicales son lo único que usa una vista web**, porque MusicKit nativo no enseña vídeo en macOS. `VideoEngine` carga MusicKit JS de Apple, siempre desde sus servidores, en un `WKWebView` que no guarda nada en disco. La vista solo existe mientras la ventana de vídeo está abierta. `VideoCoordinator` impide que la música y el vídeo suenen a la vez.

## Tokens y red

| Qué | De dónde sale | Dónde se guarda |
| --- | --- | --- |
| Token de la app | El token público del reproductor web de Apple: `WebDeveloperTokenProvider` lo lee del script que sirve `music.apple.com` | `~/Library/Application Support/Presto/developer-token.json`, legible solo por su dueño |
| Token de usuario (identifica la cuenta) | El sistema, a través de MusicKit (`Engine/MusicSession.swift`), para la cuenta configurada en el Mac | Presto no lo escribe en disco; se lo pasa a la vista web de vídeo cuando hace falta |
| Tienda e idioma | Una petición la primera vez, y otra al cambiar de cuenta (`APIAccess`) | Tabla `appState` |
| De qué cuenta es la biblioteca guardada | Un resumen SHA-256 del identificador de la emisora personal (`AccountIdentity`) | Tabla `libraryInfo` |

Si Apple cambia su reproductor web, obtener el token de la app fallará con `DeveloperTokenError`.

No hay pantalla de inicio de sesión: Presto no puede cerrar la sesión del Mac; «Cerrar sesión» hace que deje de pedir el token (`AccountSession`), para la reproducción, cierra el vídeo si lo hay y borra la biblioteca local, las imágenes guardadas y lo que había en caché de la cuenta.

Las peticiones a la API van a `amp-api.music.apple.com` sin cookies ni caché de URL. El resto de servidores también son de Apple.

## Base de datos

Hay un único fichero SQLite, `Presto.sqlite`, en `~/Library/Application Support/Presto/` (o en `PRESTO_DATA_DIR`).

| Tablas | Contenido |
| --- | --- |
| `response`, `responseBody` | **Caché** de respuestas de la API, comprimidas, con un tope de 200 MB |
| `appState` | Valores pequeños: tienda, volumen |
| `librarySong`, `libraryAlbum`, `libraryArtist`, `libraryPlaylist`, `libraryPlaylistTrack` y afines | Copia local de la biblioteca del usuario |
| `library…Search` | Índices de búsqueda FTS5 |
| `librarySync`, `librarySyncPage`, `libraryInfo` | Avance de la sincronización y cuenta |
| `libraryFavorite`, `libraryAwaitedAlbum` | Lo que se sabe de los favoritos; álbumes añadidos desde Presto cuyas canciones aún no han llegado |

Las migraciones están en `Store/Migrations.swift` (ahora son cuatro). Las nuevas se añaden al final, y una publicada no se edita ni se renombra.

**Aquí no puede guardarse nada irrecuperable.** Un fichero dañado, que no se puede migrar o que viene de una versión más nueva se borra y se crea de nuevo.

Las preferencias están en `UserDefaults` y las carátulas, en `~/Library/Caches/app.presto.Presto/`.

## Sincronización de la biblioteca

`LibraryService` ejecuta `LibrarySynchronizer` cada cinco minutos, y reintenta antes si algo falla.

- `LibraryService` comprueba de quién es la cuenta al arrancar y cada vez que el sistema entrega un token distinto. Si ha cambiado, borra la biblioteca local y los datos guardados de la cuenta antes de sincronizar.
- Los álbumes y las playlists se leen primero; las pistas de las playlists, lo último.
- La primera lectura de álbumes, canciones y artistas va por páginas de 100, cuatro a la vez; cada una se guarda con su marca de avance, así que si se interrumpe, continúa.
- Las siguientes vueltas comparan el total y el elemento más reciente, traen las altas y vuelven a leer una lista entera cuando eso no basta. Solo se borra tras una lectura completa y coherente.
- Los cambios del usuario se aplican primero en local; `LibraryEditJournal` los mantiene hasta que las listas de Apple los recogen.

## Concurrencia

El paquete usa el modo de lenguaje Swift 6.

- **Hilo principal (`@MainActor`):** las vistas y sus modelos, `AppEnvironment`, los cargadores de página, `LivePageSource`, `LibraryService`, `LibraryEditor`, `PlayerCoordinator`, `PlayerEngine`, `VideoCoordinator`, `VideoEngine`, `APIAccess`.
- **Actores:** `WebDeveloperTokenProvider`, `LibrarySynchronizer` y una caché privada de la tienda en `MusicAPIClient`.
- **Fuera del hilo principal (`@concurrent`):** la red y la decodificación de `MusicAPIClient`, `RecipeRunner.load`, cada sincronización, las lecturas asíncronas de la caché.
- **Clases seguras entre hilos, con cerrojos:** `ResponseCache`, `StateStore`, el diario de cambios de la biblioteca, el búfer de `Metrics`.

Las lecturas de caché y biblioteca del primer fotograma, y la búsqueda en la biblioteca, son síncronas en el hilo principal **a propósito**. Que sigan siendo pequeñas.

## Pruebas

**Las pruebas unitarias** (Swift Testing) están en `Packages/PrestoKit/Tests/`, un target por módulo de biblioteca. Dos targets compartidos tienen los dobles: `EngineTestSupport` (`FakeBackend`, un reproductor de mentira) y `LibraryTestSupport` (`FakeAppleMusic`, una biblioteca de mentira). `Packages/PrestoKit/Tests/PrestoUITests/Mounted.swift` monta vistas reales en una ventana oculta y lee lo que leería VoiceOver.

Las que llaman a Apple están apagadas (`PRESTO_LIVE_TESTS=1`; catálogo público, solo lectura). Unas pocas pueden leer además respuestas grabadas por ti en una carpeta `spikes/fixtures/me` o `spikes/api-recon/raw` **junto al repositorio, no dentro** (así no se pueden subir); sin ellas se saltan o usan datos sintéticos.

**Para añadir una prueba,** pon un archivo en el target de pruebas del módulo. No hay que registrarlo:

```swift
import Testing
@testable import AppCore

@Test func languageFallsBackToTheStorefront() {
    #expect(LanguageChooser.choose(preferred: ["fr-FR"], supported: ["es-ES", "ca"], fallback: "es-ES") == "es-ES")
}
```

Se lanza con `swift test --filter languageFallsBackToTheStorefront`. Una prueba no debe depender del reloj real: inyecta un reloj o una fecha, o espera a una condición.

**Autotest.** `PRESTO_SELFTEST=1 swift run -c release UIPreview` maneja la interfaz con clics y teclas simulados e imprime tiempos, repintados y memoria. `PRESTO_SELFTEST_ONLY=player` ejecuta una sola parte; los nombres están en `UIPreview/SelfTest.swift`. Sale con 2, sin probar nada, si su ventana está en otro espacio (por ejemplo, con otra app a pantalla completa).

**Capturas.** `PRESTO_SNAPSHOT=/tmp/a.png PRESTO_ROUTE=library-albums swift run UIPreview` guarda la ventana y sale.

**Medidas.** Cronometra con `Metrics.begin`; el panel de depuración (⇧⌘D) lista las muestras. `BodyCount` cuenta los repintados de las vistas y `Scripts/measure.sh` mide la app.

`Scripts/measure.sh` y los `*-check.sh` usan una cuenta real: léelos antes.

## Reglas de la casa

**SwiftUI es el único framework de interfaz.** Usa los componentes del sistema; uno propio necesita una medida que lo justifique. AppKit solo entra donde SwiftUI no tiene equivalente:

| Excepción (en `PrestoUI/` salvo que se diga) | Por qué |
| --- | --- |
| `Support/WindowVisibility.swift` | Saber si la ventana está tapada, minimizada o a pantalla completa |
| `Video/VideoSurface.swift`, `VideoEngine/` | Aloja la vista web (una `NSView`) y sigue la pantalla completa |
| `MiniPlayer/WindowLevelSetter.swift` | `windowLevel(_:)` no mueve una ventana que ya está abierta |
| `Artwork/AnimatedArtwork.swift` | Un vídeo sin controles necesita `AVPlayerLayer` |
| `Player/EqualizerIcon.swift` | Las barras animadas las mueve Core Animation, sin trabajo por fotograma en la app |
| `Player/PlayerCommands.swift` (`PlayerKeyGuard`) | Que Espacio y ⌘ con flechas lleguen a los campos de texto |
| `Support/DoubleTap.swift` | Usa el intervalo de doble clic del sistema |
| `Support/TextSize.swift` | Saber si está pulsada Mayúsculas en un atajo de menú |
| `Components/MenuCommand.swift` | Portapapeles, para copiar un enlace |
| Código de carátulas | Nuke entrega `NSImage` en macOS |
| `AppCore/PrestoScene.swift` | Delegado de la app: guardar al salir, seguir abierta sin ventanas |
| `Snapshot/`, `AppCore/Measure/` | Herramientas de capturas y medidas |

Cada excepción nueva explica su porqué en el código.

**Accesibilidad.** Cada control lleva etiqueta, y valor o pista si hace falta. Nada se alcanza solo con un gesto o pasando el ratón: añade una acción de accesibilidad o una orden de menú. Respeta Reducir movimiento (`PrestoUI/Support/Motion.swift`), Reducir transparencia y Aumentar contraste; el color nunca es la única señal. La app amplía el texto por su cuenta: usa `.prestoFont`, `@TextScaled` y `.prestoLineLimit`.

**Dos idiomas.** Cada texto de la interfaz está en `en.lproj` y en `es.lproj`, en `PrestoUI/Resources` y en `AppCore/Resources`. Las claves de `PrestoUI` son los casos de `L10n`. Las pruebas fallan si los dos idiomas no tienen las mismas claves. El texto del permiso de Apple Music (`project.yml`) solo está en inglés.

**La edición de la biblioteca va tras su puerta.** Las escrituras son un tipo aparte (`APIWriteRequest`), se rechazan sin `allowsWrites`, y toda orden de la interfaz pasa por `LibraryEditor`, que mira el interruptor de Ajustes. `PRESTO_ALLOW_LIBRARY_WRITES=0` las apaga, y vienen apagadas en capturas, medidas y autotest. Una variable `PRESTO_…` nueva hay que apuntarla en las listas que comprueba `Packages/PrestoKit/Tests/AppCoreTests/LibraryEditorTests.swift`.

**Ningún dato personal en el repositorio:** ni tokens, ni respuestas de tu cuenta, ni nombres de tu biblioteca, ni capturas de ella, ni letras, ni rutas de tu carpeta de usuario. No imprimas tokens. No copies MusicKit JS al repositorio.

## Quiero cambiar…

| …esto | Mira aquí |
| --- | --- |
| Una pantalla o una ruta nueva | `Route` en `PrestoUI/DisplayModels.swift`, `AppCore/Pages/Recipes.swift` o `AppCore/Library/LibraryPage.swift`, `PrestoUI/Pages/` |
| Las filas de canciones | `PrestoUI/Components/TrackRowView.swift` |
| La barra del reproductor o la cola | `PrestoUI/Player/`, `PrestoUI/Queue/`, `AppCore/Player/PlayerCoordinator.swift` |
| El comportamiento al reproducir | `Engine/PlayerEngine.swift`, `PlaybackQueue.swift`, `QueueWindow.swift` |
| Una petición o un campo de la API | `MusicAPI/Endpoints.swift`, `MusicAPI/Models.swift` |
| Cómo una respuesta se convierte en página | `AppCore/Pages/DisplayMapper.swift`, `CatalogMapper.swift` |
| Una tabla o una consulta | `Store/Migrations.swift`, `Store/Library/` |
| La sincronización | `LibrarySync/SyncRun.swift` |
| Una orden de edición | `AppCore/Library/LibraryEditor.swift`, `PrestoUI/Components/LibraryMenu.swift` |
| La búsqueda | `PrestoUI/Search/`, `AppCore/Search/`, `Store/Library/LibrarySearch.swift` |
| La letra | `Lyrics/`, `PrestoUI/Lyrics/`, `AppCore/Lyrics/` |
| Menús y atajos | `PrestoCommands` en `PrestoUI/RootView.swift`, `PrestoUI/Player/PlayerCommands.swift` |
| Los Ajustes | `PrestoUI/Settings/` |

## Glosario

- **Catálogo / biblioteca:** todo Apple Music / lo guardado por el usuario. La misma canción tiene un id distinto en cada uno.
- **Tienda (storefront):** la tienda del país de la cuenta.
- **Ruta (`Route`):** un destino de navegación. **Página:** lo que enseña.
- **Receta:** cómo montar una página con respuestas de la API. **Cargador:** quien la mantiene al día.
- **Estantería (`Shelf`):** una fila horizontal de tarjetas. **Tarjeta / fila:** un álbum, playlist o emisora / una canción en una lista.
- **Preparar:** cargar una canción antes de que se pida.
- **Ventana de la cola:** la parte de la cola que se le da al reproductor del sistema.
