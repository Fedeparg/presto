# Presto architecture

Presto is an Apple Music client for macOS 26, in Swift 6 and SwiftUI, not affiliated with Apple. This is a map of its code. Spanish version: [ARQUITECTURA.md](ARQUITECTURA.md).

Code names are in English; comments, test descriptions, logs and the internal documentation are in Spanish.

Paths are relative to `Packages/PrestoKit/Sources/`, except `App/`, `Packages/`, `Scripts/` and `docs/`.

## Building

You need macOS 26 or later, Xcode 27 (Xcode 26 is untested) and, for the `.app`, XcodeGen: `Presto.xcodeproj` is generated from `project.yml`.

```bash
make test                 # unit tests
make preview              # the interface with fake data and drawn covers: no account, no network
make build                # the app that is published, in build/publica/
Scripts/build.sh Release  # the development app, in build/Build/; prints its path
```

**There are two builds of the app.** The one that is published is compiled with `PRESTO_PUBLICA`: it has none of the `PRESTO_…` variables nor the test modes, and it is signed with the hardened runtime. The development one has them all, and it is the one to measure and test with. The code of those modes goes inside `#if !PRESTO_PUBLICA`, a test checks it, and `Scripts/comprueba-publicacion.sh` looks for leftovers in the finished app. The reasons are in [fases/fase-7-seguridad-binario.md](fases/fase-7-seguridad-binario.md).

[COMPILAR.md](COMPILAR.md) (in Spanish) shows how to stop macOS asking for the Apple Music permission after each build. Almost all the code is in `Packages/PrestoKit`.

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
| `Updates` | Finds new versions of Presto on GitHub, checks their signature and replaces the app. See [UPDATES.md](UPDATES.md) | Draw UI, or touch the installed app before everything has been checked |
| `PrestoUI` | Screens, components, display models, interface strings | Know the API, the database or MusicKit |
| `AppCore` | Wires everything together and translates data into display models. Declares the app delegate and the main scene | Hold views: those go in `PrestoUI` |
| `UIPreview` | Executable: `PrestoUI` with fake data, self-test and screenshots | Touch an account. It only uses the network for artwork, and with `PRESTO_PREVIEW_ARTWORK=generated` not even that |
| `UpdateSigner` | Executable: creates the key for updates and signs a release. `Scripts/release.sh` runs it | Ship inside the app |
| `EngineProbe` | Executable: measures the player against the real service | Be run casually: it plays audio on the real account |

## Dependencies

Arrows to `Metrics` are left out: every module but `Lyrics` and `Updates` depends on it.

```mermaid
graph TD
  App["App/"] --> AppCore
  AppCore --> PrestoUI & LibrarySync & Engine & VideoEngine & Store & MusicAPI & Lyrics & Updates
  LibrarySync --> MusicAPI & Store
  PrestoUI --> Lyrics & Nuke["Nuke (external)"]
  Store --> GRDB["GRDB (external)"]
  UIPreview --> PrestoUI & Lyrics
  EngineProbe --> Engine
  UpdateSigner --> Updates
```

The rule: **the interface and the data side never see each other; only `AppCore` sees both.** `PrestoUI` has its own display models (`PrestoUI/DisplayModels.swift`: `Route`, `PageContent`, `TrackRow`, `MediaCard`…), which `AppCore` builds from the API (`DisplayMapper`) or the database (`LibraryMapper`).

When a lower layer needs something from above, it declares a protocol or a struct of closures that someone else fills in: `PageSource` (four protocols in one: pages, playback, library and favorites) and `SearchSource` (implemented by `AppCore` and `UIPreview`), `PlayerBarActions`, `LibraryTransport`, `UserTokenProviding`.

## Three paths through the code

### 1. Launching and painting the library

1. `App/PrestoApp.swift` calls `AppBootstrap.start()`. Release builds first relaunch themselves to use less memory (`AppCore/CompactMalloc.swift`).
2. `start()` creates `AppEnvironment.shared`, which opens the database and builds the main objects (the player engine comes later), without touching the network.
3. `PrestoScene` puts a `RootView` in the main window, giving it `LivePageSource` as its `PageSource`. Around it, `FirstRunGate` (`PrestoUI/Onboarding/`) shows the first-launch screens while permission, account or connection are missing; anyone who has been in before does not see it or wait for it. `RootModel` asks for `cachedSidebar()` and, for the current route (Home by default), creates a `PageModel`.
4. `PageModel` asks for `cachedState(for:)`, which must answer without the network, and then subscribes to `states(for:)`.
5. `LivePageSource` picks a loader for the route:
   - Library sections and pages (`LibraryPage`) are loaded from SQLite by `LibraryRouteLoader`: the first part synchronously (100 items in Albums and Songs), the rest off the main thread. Until the first sync, it uses the API.
   - Everything else, Home included, is a `PageRecipe` (`Recipes.recipe(for:)`) run by `RouteLoader`. It builds the page from the response cache and, if that is older than the recipe's `freshness`, fetches it again.
   - The concerts in Home (`HomeRecipe`) are a separate request, made only if Settings has a city or the location switch on. `ConcertLocation` decides where to look; when that changes, `LivePageSource.searchConcerts(_:)` rebuilds the page with what is still valid.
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

1. The text field in `PrestoUI/Search/SearchPage.swift` calls `SearchModel.setText` on every keystroke. The model normalizes spaces, bumps a generation counter and cancels the previous request.
2. The scope, which is remembered, decides what happens next.
   - **Your library:** `SearchSource.searchLibrary` is called synchronously. It reaches `LibraryStore.search`, which looks for titles starting with the text and then uses SQLite full-text (FTS5) indexes. Results appear in the same frame as the letter.
   - **Apple Music** (the default): `LiveSearchSource.suggestions(for:)` waits 80 ms, asks the API for suggestions and remembers recent answers. `SearchModel` discards answers from an older generation.
3. What is offered shows up in a panel hanging from the field (`PrestoUI/Search/SearchPanel.swift`). The page below does not change, and is not evaluated again, until a search is made.
4. Return calls `SearchModel.submit()`. For Apple Music, `results(for:)` returns a `Route`, and the results page is loaded like any other page.
5. Whatever is opened or played from the panel or the results is noted in `RecentSearches`, which Search shows above the categories. It is kept in Presto's database, never leaves the Mac and is erased with the account.

## Playback

**Songs and radio stations** play through MusicKit's native `ApplicationMusicPlayer` (`Engine/PlayerBackend.swift`). Being the system's player, it leaves Presto with no DRM or license code. [MOTOR.md](MOTOR.md) has the measurements behind this choice. In a station made of songs the queue belongs to the system, and Presto only asks it to skip (`Engine/StationPlayback.swift`).

Without a paid developer account MusicKit cannot create app tokens, so Presto gives it the one below.

MusicKit's player is only touched from the main thread: reading the position while the system updates it closes the app. `PositionReader` reads it without waiting, and `MainThreadExecutor` runs MusicKit's asynchronous calls there.

The whole queue lives in `Engine/PlaybackQueue.swift` (what the interface draws is `PrestoUI/Player/QueueDisplay.swift`); the system only gets the previous track, the current one and the next two (`QueueWindow`). So a long list starts like an album, and reordering it does not rebuild the system queue.

`ApplicationMusicPlayer` has no volume on macOS. `Engine/RelativeVolumeControl.swift` calls `setRelativeVolume:` on the underlying player, a method that is **not in Apple's public headers**. If it disappears, the volume control is disabled and playback still works. Crossfade (`Engine/CrossfadeControl.swift`) also depends on a function that is not public: it is off by default, and its setting is not shown if the function is missing.

Autoplay (`AppCore/Player/Autoplay.swift`, off by default) keeps ten similar songs at the end of the queue: from the catalog or, failing that, from the library (`SimilarSongs.swift`). They are single songs; it never continues with a station.

**Music videos are the only thing that uses a web view**, because native MusicKit does not show video on macOS. `VideoEngine` loads Apple's MusicKit JS, always from Apple's servers, into a `WKWebView` that stores nothing on disk and whose main page cannot navigate anywhere else. The view only exists while the video window is open. `VideoCoordinator` makes sure music and video never sound at the same time.

## Tokens and network

| What | Where it comes from | Where it is kept |
| --- | --- | --- |
| Developer token (identifies the app) | The public token of Apple's web player: `WebDeveloperTokenProvider` reads it from the script served by `music.apple.com` | `~/Library/Application Support/Presto/developer-token.json`, readable only by its owner |
| User token (identifies the account) | The system, through MusicKit (`Engine/MusicSession.swift`), for the account signed in on the Mac | Presto does not write it to disk; it is passed to the video web view when needed |
| Storefront and language | One request the first time, and again after an account change (`APIAccess`) | `appState` table |
| Which account the stored library belongs to | A SHA-256 digest of the account's personal station identifier (`AccountIdentity`) | `libraryInfo` table |

If Apple changes its web player, getting the developer token fails with `DeveloperTokenError`.

There is no sign-in screen: Presto uses the account of the Mac, and cannot sign the Mac out; "Sign Out" makes Presto stop asking for the token (`AccountSession`), stop playback, close any music video and delete the local library, the saved images and the account's cached data, with the lyrics and the personal station. Catalog pages and searches stay in the cache.

API requests go to `amp-api.music.apple.com` without cookies or URL cache. A redirect is only followed to the same origin or, over HTTPS, to `apple.com` and its subdomains (`MusicAPI/RedirectGuard.swift`), so that the account token does not leave Apple. The other hosts are Apple's too, except GitHub's, which `Updates` asks for new versions, in a session of its own that never sees a token.

## Database

There is one SQLite file, `Presto.sqlite`, in `~/Library/Application Support/Presto/` (or in `PRESTO_DATA_DIR`).

| Tables | Contents |
| --- | --- |
| `response`, `responseBody` | **Cache** of API responses, compressed, limited to 200 MB |
| `appState` | Small values: storefront, volume, autoplay |
| `librarySong`, `libraryAlbum`, `libraryArtist`, `libraryPlaylist`, `libraryPlaylistTrack` and related | Local copy of the user's library |
| `library…Search` | FTS5 search indexes |
| `librarySync`, `librarySyncPage`, `libraryInfo` | Sync progress and account |
| `libraryFavorite`, `libraryAwaitedAlbum` | What is known about favorites (and about “Suggest Less”, as `song.less`); albums added from Presto whose songs have not arrived yet |

Migrations are in `Store/Migrations.swift` (currently seven). Add new ones at the end and never edit or rename a released one.

**Nothing irreplaceable may be stored here.** A file that is damaged, cannot be migrated or comes from a newer version is deleted and created again.

Preferences are in `UserDefaults`, and artwork in `~/Library/Caches/app.presto.Presto/`.

## Library sync

`LibraryService` runs `LibrarySynchronizer` every five minutes, and retries sooner after a failure.

- `LibraryService` checks whose account it is at launch and whenever the system hands out a different token. If it changed, the local library and the stored account data are removed before syncing.
- Albums and playlists are read first and playlist tracks last.
- The first read of albums, songs and artists is paged, 100 items and four requests at a time; each page is saved with its progress mark, so an interrupted read continues.
- Later rounds compare the total and the newest item, fetch additions, and read a whole list again when that is not enough; once a week, everything. Items are deleted only after a consistent full reading.
- The user's changes are applied locally first; `LibraryEditJournal` keeps them until Apple's lists catch up.

## Concurrency

The package uses Swift 6 language mode.

- **Main thread (`@MainActor`):** views and their models, `AppEnvironment`, page loaders, `LivePageSource`, `LibraryService`, `LibraryEditor`, `PlayerCoordinator`, `PlayerEngine`, `VideoCoordinator`, `VideoEngine`, `APIAccess`.
- **Actors:** `WebDeveloperTokenProvider`, `LibrarySynchronizer` and a private storefront cache in `MusicAPIClient`.
- **Off the main thread (`@concurrent`):** network and decoding in `MusicAPIClient`, `RecipeRunner.load`, a sync run, asynchronous cache reads.
- **On its own thread with a run loop:** Core Location (`LocationReader`). Its calls block on `locationd`, which can take any amount of time.
- **Thread-safe classes with locks:** `ResponseCache`, `StateStore`, the library edit journal, the `Metrics` buffer.

Cache and library reads for the first frame, and library search, are synchronous on the main thread **on purpose**. Keep them small.

## Testing

**Unit tests** (Swift Testing) live in `Packages/PrestoKit/Tests/`, one target per library module. Four shared targets help: `EngineTestSupport` (`FakeBackend`, a fake player), `LibraryTestSupport` (`FakeAppleMusic`, a fake library), `HTTPTestSupport` (a fake web server) and `PreferencesTestSupport` (throwaway preferences: with a name of your own, macOS leaves a file in `~/Library/Preferences`). `Packages/PrestoKit/Tests/PrestoUITests/Mounted.swift` mounts real views in a hidden window and reads what VoiceOver would.

Those that call Apple are off (`PRESTO_LIVE_TESTS=1`; public catalog, read only). A few can also read recorded responses from the folder in `PRESTO_FIXTURES_DIR` (`fixtures/me` and `api-recon/raw` inside it). Keep it **outside the repository**, so that they cannot be committed; without it they are skipped or use synthetic data.

**To add a test,** put a file in the test target of the module. No registration is needed:

```swift
import Testing
@testable import AppCore

@Test func languageFallsBackToTheStorefront() {
    #expect(LanguageChooser.choose(preferred: ["fr-FR"], supported: ["es-ES", "ca"], fallback: "es-ES") == "es-ES")
}
```

Run it with `swift test --filter languageFallsBackToTheStorefront`. A test must not depend on the wall clock: inject a clock or a date, or wait for a condition.

**Self-test.** `PRESTO_SELFTEST=1 swift run -c release UIPreview` drives the interface with simulated clicks and keys and prints timings, repaint counts and memory. `PRESTO_SELFTEST_ONLY=player` runs one part; the names are in `UIPreview/SelfTest.swift`. It exits with 2, without testing, if its window is on another Space (for instance behind a full-screen app), and what it had to skip is counted at the end.

**Screenshots.** `PRESTO_SNAPSHOT=/tmp/a.png PRESTO_ROUTE=library-albums PRESTO_PREVIEW_ARTWORK=generated swift run UIPreview` saves the window and quits. Without `generated` it downloads real covers, which must not end up in a published image. `make screenshots` makes the ones in the README.

**Measurements.** Time work with `Metrics.begin`; the debug panel (⇧⌘D) lists the samples. `BodyCount` counts view updates, and `Scripts/measure.sh` measures the app.

`Scripts/measure.sh`, `Scripts/api-probe.sh` and the `*-check.sh` scripts use a real account: read them first. Two of them write to it: `edit-check.sh --contra-mi-cuenta`, which undoes what it does, and `api-probe.sh`. The first one mostly goes through `LibraryEditor`, but it undoes some things with direct requests; the second one sends them all directly.

## House rules

**SwiftUI is the only UI framework.** Use standard system components; a custom one needs a measurement showing why. AppKit is allowed only where SwiftUI has no equivalent:

| Exception (in `PrestoUI/` unless noted) | Why |
| --- | --- |
| `Support/WindowVisibility.swift` | To know when the window is covered, minimized or in full screen |
| `Navigation/SidebarFoldsInPlace.swift` | Keeps the window from growing when the sidebar comes back |
| `Video/VideoSurface.swift`, `Video/VideoPlayerModel.swift`, `VideoEngine/` | Host the web view (an `NSView`) and follow full screen |
| `MiniPlayer/WindowLevelSetter.swift` | `windowLevel(_:)` does not move a window that is already open |
| `MiniPlayer/MiniPlayerView.swift` | To know whether the focus arrived with Tab |
| `Artwork/`, `Lyrics/ArtworkBackdrop.swift` | Nuke delivers `NSImage` on macOS, and video without controls needs `AVPlayerLayer` |
| `Pages/CoverPalette.swift` (`TitlebarAppearance`) | Light or dark title bar, to match the color of the page |
| `Lyrics/TitlebarControls.swift`, `Lyrics/Covered.swift` | Full-window lyrics: controls next to the window buttons, and focus away from what they cover |
| `Navigation/NowPlayingMotion.swift`, `Player/NowPlayingCover.swift` (`CommandKeyReader`) | Now Playing slides over the window as a single layer, and the cover reads ⌘ while the pointer is on it |
| `Support/WindowPlace.swift` | Opens the mini player and the Now Playing window where they were left, always whole |
| `Player/EqualizerIcon.swift` | Animated bars run by Core Animation, with no work per frame in the app |
| `Player/PlayerCommands.swift` (`PlayerKeyGuard`) | Lets Space and ⌘ arrows reach a text field |
| `Search/SearchPage.swift` (`ScopeSegments`) | SwiftUI's segmented picker does not grow with the text size |
| `Support/DoubleTap.swift` | Uses the system's double-click interval, and reads ⌘ and ⇧ |
| `Support/ListFocus.swift`, `Support/SelectionInk.swift` | “Select All” from the Edit menu, and the system's selection colors outside a `List` |
| `Support/TextSize.swift` | Reads whether Shift is held for one menu shortcut |
| `Support/DockMenu.swift` | SwiftUI has no Dock menu |
| `Components/MenuCommand.swift`, `Info/InfoModel.swift` | Pasteboard, to copy a link |
| `AppCore/PrestoScene.swift` | App delegate: save on quit, stay open without windows, Dock menu |
| `AppCore/Player/AppPresence.swift` | To know whether any window is visible and when the Mac wakes up |
| `Snapshot/`, `AppCore/Measure/` | Screenshot and measurement tools |

Any new exception states its reason in the code.

**Accessibility.** Every control has a label, and a value or hint where needed. Nothing is reachable only by gesture or hover: add an accessibility action or a menu item. Respect Reduce Motion (`PrestoUI/Support/Motion.swift`), Reduce Transparency and Increase Contrast; color is never the only signal. The app scales text itself: use `.prestoFont`, `@TextScaled` and `.prestoLineLimit`.

**Two languages.** Every interface string exists in `en.lproj` and `es.lproj`, in `PrestoUI/Resources` and `AppCore/Resources`. `PrestoUI` keys are cases of `L10n`. Tests fail if the two languages do not have the same keys. The Apple Music permission text is in `App/en.lproj` and `App/es.lproj`.

**Library editing stays behind its gate.** Writes are a separate type (`APIWriteRequest`), refused without `allowsWrites`, and every command from the interface goes through `LibraryEditor`, which checks the Settings switch. **That switch is on by default.** In the development app `PRESTO_ALLOW_LIBRARY_WRITES=0` turns writes off, and they are off in the automatic modes (`LibraryEditor.unattendedModes`). A new `PRESTO_…` variable must be added to the lists checked in `Packages/PrestoKit/Tests/AppCoreTests/LibraryEditorTests.swift`.

**No personal data in the repository:** no tokens, account responses, names from your library, screenshots of it, lyrics or paths from your home folder. Do not print tokens. Do not copy MusicKit JS into the repository.

## I want to change…

| …this | Look here |
| --- | --- |
| A screen or a new route | `Route` in `PrestoUI/DisplayModels.swift`, `AppCore/Pages/Recipes.swift` or `AppCore/Library/LibraryPage.swift`, `PrestoUI/Pages/` |
| Song rows | `PrestoUI/Components/TrackRowView.swift` |
| The Songs table: its drawn rows, header and columns | `PrestoUI/Pages/SongsPage.swift`, `PrestoUI/Pages/SongColumns.swift` |
| The player bar or queue panel | `PrestoUI/Player/`, `PrestoUI/Queue/`, `AppCore/Player/PlayerCoordinator.swift` |
| Playback behavior | `Engine/PlayerEngine.swift`, `Engine/PlaybackQueue.swift`, `Engine/QueueWindow.swift` |
| An API endpoint or field | `MusicAPI/Endpoints.swift`, `MusicAPI/Models.swift` |
| How a response becomes a page | `AppCore/Pages/DisplayMapper.swift`, `AppCore/Pages/CatalogMapper.swift` |
| A table or query | `Store/Migrations.swift`, `Store/Library/` |
| The sync | `LibrarySync/SyncRun.swift` |
| An editing command | `AppCore/Library/LibraryEditor.swift` and its extensions, `PrestoUI/Components/LibraryMenu.swift` |
| Pins, folders and drag and drop | `PrestoUI/Navigation/`, `AppCore/Library/LibraryEditor+Organizing.swift` |
| Get Info | `PrestoUI/Info/`, `AppCore/Pages/InfoMapper.swift` |
| Search | `PrestoUI/Search/`, `AppCore/Search/`, `Store/Library/LibrarySearch.swift` |
| Lyrics | `Lyrics/`, `PrestoUI/Lyrics/`, `AppCore/Lyrics/` |
| Menus and shortcuts | `PrestoCommands` in `PrestoUI/RootView.swift`, `PrestoUI/Player/PlayerCommands.swift` |
| Settings | `PrestoUI/Settings/` |
| The first launch | `PrestoUI/Onboarding/`, `AppCore/Account/FirstRunLive.swift` |
| Updates | `Updates/`, `PrestoUI/Updates/`, `AppCore/Updates/` |
| Music videos | `VideoEngine/`, `PrestoUI/Video/`, `AppCore/Video/` |
| Covers and moving artwork | `PrestoUI/Artwork/`, `AppCore/Artwork/` |
| Interface text | `PrestoUI/Support/L10n.swift`, `PrestoUI/Resources/`, `AppCore/Resources/` |

## Glossary

- **Catalog / library:** all of Apple Music / what the user saved. A song has a different id in each.
- **Storefront:** the account's country store.
- **Route:** a navigation destination. **Page:** what it shows.
- **Recipe:** how to build a page from API responses. **Loader:** what keeps a page up to date.
- **Shelf:** a horizontal row of cards. **Card / row:** an album, playlist or station tile / a song in a list.
- **Prepare:** load a song before the user asks for it.
- **Queue window:** the part of the queue handed to the system player.
