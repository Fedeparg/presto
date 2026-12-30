# Presto architecture

Presto is an Apple Music client for macOS 26, in Swift 6 and SwiftUI, not affiliated with Apple. This is a map of its code. Spanish version: [ARQUITECTURA.md](ARQUITECTURA.md).

Code names are in English; comments, test descriptions, logs and the internal documentation are in Spanish.

Paths are relative to `Packages/PrestoKit/Sources/`, except `App/`, `Packages/`, `Scripts/`, and `docs/`.

## Building

You need macOS 26 or later, Xcode 27 (Xcode 26 is untested) and, for the `.app`, XcodeGen: `Presto.xcodeproj` is generated from `project.yml`.

```bash
cd Packages/PrestoKit && swift test          # unit tests
cd Packages/PrestoKit && swift run UIPreview # the interface with fake data, no account
Scripts/build.sh Release                     # prints the path of Presto.app
```

[docs/COMPILAR.md](COMPILAR.md) (in Spanish) shows how to stop macOS asking for the Apple Music permission after each build. Almost all the code is in `Packages/PrestoKit`.

## Modules

The targets of `Packages/PrestoKit/Package.swift`:

| Module | What it does | What it must not do |
| --- | --- | --- |
| `Metrics` | Timed intervals, memory probe, main-thread sampler | Depend on other modules |
| `MusicAPI` | Apple Music web API client, models, developer token | Draw UI, cache responses, or write to the account unless the client was created with `allowsWrites` |
| `Lyrics` | Parses Apple's TTML lyrics into timed lines and syllables | Use the network or UI |
| `Store` | SQLite through GRDB: response cache, small app state, local copy of the library, local search | Use the network or know `MusicAPI` types |
| `LibrarySync` | Copies the user's library from the API into `Store` | Write to the Apple account |
| `Engine` | MusicKit: permission, user token, system player, playback queue | Import `MusicAPI`, or fetch data with MusicKit (it costs memory) |
| `VideoEngine` | Music videos with MusicKit JS inside a `WKWebView` | Leave account data on disk. It is the only module that imports WebKit |
| `PrestoUI` | Screens, components, display models, interface strings | Know the API, the database or MusicKit |
| `AppCore` | Wires everything together and translates data into display models. Declares the app delegate and the main scene | Hold views: those go in `PrestoUI` |
| `UIPreview` | Executable: `PrestoUI` with fake data, self-test and screenshots | Touch an account. It only uses the network for artwork |
| `EngineProbe` | Executable: measures the player against the real service | Be run casually: it plays audio on the real account |

## Dependencies

Arrows to `Metrics` are left out: every module but `Lyrics` depends on it.

```mermaid
graph TD
  App["App/"] --> AppCore
  AppCore --> PrestoUI & LibrarySync & Engine & VideoEngine & Store & MusicAPI & Lyrics
  LibrarySync --> MusicAPI & Store
  PrestoUI --> Lyrics & Nuke["Nuke (external)"]
  Store --> GRDB["GRDB (external)"]
  UIPreview --> PrestoUI & Lyrics
  EngineProbe --> Engine
```

The rule: **the interface and the data side never see each other; only `AppCore` sees both.** `PrestoUI` has its own display models (`PrestoUI/DisplayModels.swift`: `Route`, `PageContent`, `TrackRow`, `MediaCard`…), which `AppCore` builds from the API (`DisplayMapper`) or the database (`LibraryMapper`).

When a lower layer needs something from above, it declares a protocol or a struct of closures that someone else fills in: `PageSource` and `SearchSource` (implemented by `AppCore` and `UIPreview`), `PlayerBarActions`, `LibraryTransport`, `UserTokenProviding`.

## Three paths through the code

### 1. Launching and painting the library

1. `App/PrestoApp.swift` calls `AppBootstrap.start()`. Release builds first relaunch themselves to use less memory (`AppCore/CompactMalloc.swift`).
2. `start()` creates `AppEnvironment.shared`, which opens the database and builds the main objects (the player engine comes later), without touching the network.
3. `PrestoScene` puts a `RootView` in the main window, giving it `LivePageSource` as its `PageSource`. `RootModel` asks for `cachedSidebar()` and, for the current route (Home by default), creates a `PageModel`.
4. `PageModel` asks for `cachedState(for:)`, which must answer without the network, and then subscribes to `states(for:)`.
5. `LivePageSource` picks a loader for the route:
   - Library sections and pages (`LibraryPage`) are loaded from SQLite by `LibraryRouteLoader`: the first part synchronously (100 items in Albums and Songs), the rest off the main thread. Until the first sync, it uses the API.
   - Everything else, Home included, is a `PageRecipe` (`Recipes.recipe(for:)`) run by `RouteLoader`. It builds the page from the response cache and, if that is older than the recipe's `freshness`, fetches it again.
6. The library sync starts once the first page has been painted, even an error page (or after about 30 s): `AppBootstrap.watchFirstContent()`. Its changes make the affected loaders read again.

### 2. Clicking a song until it plays

1. A double click on a row (`PrestoUI/Components/TrackRowView.swift`), or Return, calls `RootModel.play(_:in:)`. The row's play button calls `playOrPause`.
2. `RootModel` calls `PageSource.play`. `LivePageSource.play` sends music videos to `VideoCoordinator` and songs to `PlayerCoordinator`, with the page content already in memory.
3. `PlayableMapper.queue(startingAt:in:)` turns the page's `TrackRow`s into `PlayableTrack`s: the rest of the page becomes the queue.
4. `PlayerCoordinator` creates the `PlayerEngine` on first use, calls `play(_:startingAt:)` and at once copies its state into `PlayerBarModel`: the bar shows the song loading before any sound.
5. `PlayerEngine.play` loads its `PlaybackQueue` and takes the shortest route: a track prepared in advance, a seek to zero if it is already current, a jump if it is the next one in the system queue, or else a new queue.
6. The order first yields for a millisecond, to paint. When it needs a new queue, `MusicKitBackend` builds a minimal JSON resource (`PlayableTrack.resourceJSON()`), decodes it into a MusicKit `Song` or `Station`, sets `ApplicationMusicPlayer.shared.queue` and calls `play()`. The other routes only seek, skip or play.
7. At the first movement of the player's clock the engine sets `.playing`; the coordinator observes it and updates the bar. The order stays open until `StartDetector` sees a stable clock. A radio station has no reliable clock: there it is enough for the system to say it is playing.

Hovering over a row prepares the song before the click (`PageSource.prepare`).

### 3. Typing a search

1. The text field in `PrestoUI/Search/SearchPage.swift` calls `SearchModel.setText` on every keystroke. The model normalises spaces, bumps a generation counter and cancels the previous request.
2. The scope, which is remembered, decides what happens next.
   - **Your library:** `SearchSource.searchLibrary` is called synchronously. It reaches `LibraryStore.search`, which looks for titles starting with the text and then uses SQLite full-text (FTS5) indexes. Results appear in the same frame as the letter.
   - **Apple Music** (the default): `LiveSearchSource.suggestions(for:)` waits 80 ms, asks the API for suggestions and remembers recent answers. `SearchModel` discards answers from an older generation.
3. Return calls `SearchModel.submit()`. For Apple Music, `results(for:)` returns a `Route`, and the results page is loaded like any other page.

## Playback

**Songs and radio stations** play through MusicKit's native `ApplicationMusicPlayer` (`Engine/PlayerBackend.swift`). Being the system's player, it leaves Presto with no DRM or licence code. `docs/MOTOR.md` has the measurements behind this choice.

Without a paid developer account MusicKit cannot create app tokens, so Presto gives it the one below.

The whole queue lives in `Engine/PlaybackQueue.swift`; the system only gets the previous track, the current one and the next two (`QueueWindow`). So a long list starts like an album, and reordering it does not rebuild the system queue.

`ApplicationMusicPlayer` has no volume on macOS. `Engine/RelativeVolumeControl.swift` calls `setRelativeVolume:` on the underlying player, a method that is **not in Apple's public headers**. If it disappears, the volume control is disabled and playback still works.

**Music videos are the only thing that uses a web view**, because native MusicKit does not show video on macOS. `VideoEngine` loads Apple's MusicKit JS, always from Apple's servers, into a `WKWebView` that stores nothing on disk. The view only exists while the video window is open. `VideoCoordinator` makes sure music and video never sound at the same time.

## Tokens and network

| What | Where it comes from | Where it is kept |
| --- | --- | --- |
| Developer token (identifies the app) | The public token of Apple's web player: `WebDeveloperTokenProvider` reads it from the script served by `music.apple.com` | `~/Library/Application Support/Presto/developer-token.json`, readable only by its owner |
| User token (identifies the account) | The system, through MusicKit (`Engine/MusicSession.swift`), for the account signed in on the Mac | Presto does not write it to disk; it is passed to the video web view when needed |
| Storefront and language | One request the first time, and again after an account change (`APIAccess`) | `appState` table |
| Which account the stored library belongs to | A SHA-256 digest of the account's personal station identifier (`AccountIdentity`) | `libraryInfo` table |

If Apple changes its web player, getting the developer token fails with `DeveloperTokenError`.

There is no sign-in screen: Presto cannot sign the Mac out; "Sign Out" makes Presto stop asking for the token (`AccountSession`), stop playback, close any music video and delete the local library, the saved images and the account's cached data.

API requests go to `amp-api.music.apple.com` without cookies or URL cache. The other hosts are Apple's too.

## Database

There is one SQLite file, `Presto.sqlite`, in `~/Library/Application Support/Presto/` (or in `PRESTO_DATA_DIR`).

| Tables | Contents |
| --- | --- |
| `response`, `responseBody` | **Cache** of API responses, compressed, limited to 200 MB |
| `appState` | Small values: storefront, volume |
| `librarySong`, `libraryAlbum`, `libraryArtist`, `libraryPlaylist`, `libraryPlaylistTrack` and related | Local copy of the user's library |
| `library…Search` | FTS5 search indexes |
| `librarySync`, `librarySyncPage`, `libraryInfo` | Sync progress and account |
| `libraryFavorite`, `libraryAwaitedAlbum` | What is known about favourites; albums added from Presto whose songs have not arrived yet |

Migrations are in `Store/Migrations.swift` (currently four). Add new ones at the end and never edit or rename a released one.

**Nothing irreplaceable may be stored here.** A file that is damaged, cannot be migrated or comes from a newer version is deleted and created again.

Preferences are in `UserDefaults`, and artwork in `~/Library/Caches/app.presto.Presto/`.

## Library sync

`LibraryService` runs `LibrarySynchronizer` every five minutes, and retries sooner after a failure.

- `LibraryService` checks whose account it is at launch and whenever the system hands out a different token. If it changed, the local library and the stored account data are removed before syncing.
- Albums and playlists are read first and playlist tracks last.
- The first read of albums, songs and artists is paged, 100 items and four requests at a time; each page is saved with its progress mark, so an interrupted read continues.
- Later rounds compare the total and the newest item, fetch additions, and read a whole list again when that is not enough. Items are deleted only after a consistent full reading.
- The user's changes are applied locally first; `LibraryEditJournal` keeps them until Apple's lists catch up.

## Concurrency

The package uses Swift 6 language mode.

- **Main thread (`@MainActor`):** views and their models, `AppEnvironment`, page loaders, `LivePageSource`, `LibraryService`, `LibraryEditor`, `PlayerCoordinator`, `PlayerEngine`, `VideoCoordinator`, `VideoEngine`, `APIAccess`.
- **Actors:** `WebDeveloperTokenProvider`, `LibrarySynchronizer` and a private storefront cache in `MusicAPIClient`.
- **Off the main thread (`@concurrent`):** network and decoding in `MusicAPIClient`, `RecipeRunner.load`, a sync run, asynchronous cache reads.
- **Thread-safe classes with locks:** `ResponseCache`, `StateStore`, the library edit journal, the `Metrics` buffer.

Cache and library reads for the first frame, and library search, are synchronous on the main thread **on purpose**. Keep them small.

## Testing

**Unit tests** (Swift Testing) live in `Packages/PrestoKit/Tests/`, one target per library module. Two shared targets hold fakes: `EngineTestSupport` (`FakeBackend`, a fake player) and `LibraryTestSupport` (`FakeAppleMusic`, a fake library). `Packages/PrestoKit/Tests/PrestoUITests/Mounted.swift` mounts real views in a hidden window and reads what VoiceOver would.

Those that call Apple are off (`PRESTO_LIVE_TESTS=1`; public catalogue, read only). A few can also read your own recorded responses from a `spikes/fixtures/me` or `spikes/api-recon/raw` folder **next to the repository, not inside it** (so they cannot be committed); without them they are skipped or use synthetic data.

**To add a test,** put a file in the test target of the module. No registration is needed:

```swift
import Testing
@testable import AppCore

@Test func languageFallsBackToTheStorefront() {
    #expect(LanguageChooser.choose(preferred: ["fr-FR"], supported: ["es-ES", "ca"], fallback: "es-ES") == "es-ES")
}
```

Run it with `swift test --filter languageFallsBackToTheStorefront`. A test must not depend on the wall clock: inject a clock or a date, or wait for a condition.

**Self-test.** `PRESTO_SELFTEST=1 swift run -c release UIPreview` drives the interface with simulated clicks and keys and prints timings, repaint counts and memory. `PRESTO_SELFTEST_ONLY=player` runs one part; the names are in `UIPreview/SelfTest.swift`. It exits with 2, without testing, if its window is on another Space (for instance behind a full-screen app).

**Screenshots.** `PRESTO_SNAPSHOT=/tmp/a.png PRESTO_ROUTE=library-albums swift run UIPreview` saves the window and quits.

**Measurements.** Time work with `Metrics.begin`; the debug panel (⇧⌘D) lists the samples. `BodyCount` counts view updates, and `Scripts/measure.sh` measures the app.

`Scripts/measure.sh` and the `*-check.sh` scripts use a real account: read them first.

## House rules

**SwiftUI is the only UI framework.** Use standard system components; a custom one needs a measurement showing why. AppKit is allowed only where SwiftUI has no equivalent:

| Exception (in `PrestoUI/` unless noted) | Why |
| --- | --- |
| `Support/WindowVisibility.swift` | To know when the window is covered, minimised or in full screen |
| `Video/VideoSurface.swift`, `VideoEngine/` | Hosts the web view (an `NSView`) and follows full screen |
| `MiniPlayer/WindowLevelSetter.swift` | `windowLevel(_:)` does not move a window that is already open |
| `Artwork/AnimatedArtwork.swift` | Video without controls needs `AVPlayerLayer` |
| `Player/EqualizerIcon.swift` | Animated bars run by Core Animation, with no work per frame in the app |
| `Player/PlayerCommands.swift` (`PlayerKeyGuard`) | Lets Space and ⌘ arrows reach a text field |
| `Support/DoubleTap.swift` | Uses the system's double-click interval |
| `Support/TextSize.swift` | Reads whether Shift is held for one menu shortcut |
| `Components/MenuCommand.swift` | Pasteboard, to copy a link |
| Artwork views | Nuke delivers `NSImage` on macOS |
| `AppCore/PrestoScene.swift` | App delegate: save on quit, stay open without windows |
| `Snapshot/`, `AppCore/Measure/` | Screenshot and measurement tools |

Any new exception states its reason in the code.

**Accessibility.** Every control has a label, and a value or hint where needed. Nothing is reachable only by gesture or hover: add an accessibility action or a menu item. Respect Reduce Motion (`PrestoUI/Support/Motion.swift`), Reduce Transparency and Increase Contrast; colour is never the only signal. The app scales text itself: use `.prestoFont`, `@TextScaled` and `.prestoLineLimit`.

**Two languages.** Every interface string exists in `en.lproj` and `es.lproj`, in `PrestoUI/Resources` and `AppCore/Resources`. `PrestoUI` keys are cases of `L10n`. Tests fail if the two languages do not have the same keys. The Apple Music permission text (`project.yml`) is English only.

**Library editing stays behind its gate.** Writes are a separate type (`APIWriteRequest`), refused without `allowsWrites`, and every command from the interface goes through `LibraryEditor`, which checks the Settings switch. `PRESTO_ALLOW_LIBRARY_WRITES=0` turns writes off, and they are off in screenshot, measurement and self-test modes. A new `PRESTO_…` variable must be added to the lists checked in `Packages/PrestoKit/Tests/AppCoreTests/LibraryEditorTests.swift`.

**No personal data in the repository:** no tokens, account responses, names from your library, screenshots of it, lyrics or paths from your home folder. Do not print tokens. Do not copy MusicKit JS into the repository.

## I want to change…

| …this | Look here |
| --- | --- |
| A screen or a new route | `Route` in `PrestoUI/DisplayModels.swift`, `AppCore/Pages/Recipes.swift` or `AppCore/Library/LibraryPage.swift`, `PrestoUI/Pages/` |
| Song rows | `PrestoUI/Components/TrackRowView.swift` |
| The player bar or queue panel | `PrestoUI/Player/`, `PrestoUI/Queue/`, `AppCore/Player/PlayerCoordinator.swift` |
| Playback behaviour | `Engine/PlayerEngine.swift`, `PlaybackQueue.swift`, `QueueWindow.swift` |
| An API endpoint or field | `MusicAPI/Endpoints.swift`, `MusicAPI/Models.swift` |
| How a response becomes a page | `AppCore/Pages/DisplayMapper.swift`, `CatalogMapper.swift` |
| A table or query | `Store/Migrations.swift`, `Store/Library/` |
| The sync | `LibrarySync/SyncRun.swift` |
| An editing command | `AppCore/Library/LibraryEditor.swift`, `PrestoUI/Components/LibraryMenu.swift` |
| Search | `PrestoUI/Search/`, `AppCore/Search/`, `Store/Library/LibrarySearch.swift` |
| Lyrics | `Lyrics/`, `PrestoUI/Lyrics/`, `AppCore/Lyrics/` |
| Menus and shortcuts | `PrestoCommands` in `PrestoUI/RootView.swift`, `PrestoUI/Player/PlayerCommands.swift` |
| Settings | `PrestoUI/Settings/` |

## Glossary

- **Catalogue / library:** all of Apple Music / what the user saved. A song has a different id in each.
- **Storefront:** the account's country store.
- **Route:** a navigation destination. **Page:** what it shows.
- **Recipe:** how to build a page from API responses. **Loader:** what keeps a page up to date.
- **Shelf:** a horizontal row of cards. **Card / row:** an album, playlist or station tile / a song in a list.
- **Prepare:** load a song before the user asks for it.
- **Queue window:** the part of the queue handed to the system player.
