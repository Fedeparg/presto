<div align="center">

<img src="docs/assets/icono.png" alt="Presto icon" width="160">

# Presto

**Apple Music on your Mac, without the wait or the weight.**

In music, *presto* means very fast. This is a native client that works the way the Music app does,<br>opens sooner and uses less memory.

| | Music | Presto 0.2 |
| :-- | --: | --: |
| Window on screen | 1.07 s | **0.73 s** |
| Finished launching | 3.0 s | **0.8 s** |
| Memory after a minute on Home | 270 MB | **130 MB** |

<sub>Medians on one MacBook Pro with M1 Pro, January 2, 2027, nothing playing. [How it was measured](#performance)</sub>

**[Download Presto 0.2.1](https://github.com/Fedeparg/presto/releases/download/v0.2.1/Presto-0.2.1.zip)** · [How to open it the first time](#install) · [What is new](CHANGELOG.md)

An independent project: not made, sponsored or endorsed by Apple. You need your own Apple Music subscription.

English · [Español](README.es.md)

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-555555)
![Swift 6](https://img.shields.io/badge/Swift-6-555555)
[![MIT License](https://img.shields.io/badge/License-MIT-555555)](LICENSE)
[![Version 0.2.1 beta](https://img.shields.io/badge/Version-0.2.1_beta-555555)](CHANGELOG.md)

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/en/home-dark.png"><img src="docs/assets/capturas/en/home-light.png" alt="The Home page in Presto"></picture>

</div>

> **Presto 0.2 is a beta, in early development.** Expect rough edges.
> The project is open to suggestions: [open an issue](../../issues) with ideas, bugs or comparisons with Music.

## Why Presto

If you know the Music app, you already know Presto: the same places, the same gestures, the look of a Mac app. What changes is what
it costs to use. **Speed and memory come before new features**, and there is a rule for it: when something you do takes more than
150 ms to show, it gets profiled and worked on.

- **It starts from your disk.** What you have already seen is saved on your Mac, and your library is a local database. The page
  appears first and the network catches up.
- **It gets ready before you click.** Resting the pointer on a song, an album or the queue button prepares it.
- **It draws what you can see.** Long lists do not build the rows that are out of view.
- **Going back does not start over.** The page you came from stays ready instead of being built again.
- **It is native all the way.** Swift, SwiftUI and MusicKit, Apple's own framework. There is no browser wrapped in a window: the
  only web view is the one that shows music videos, because MusicKit has no video on the Mac.

It does not do everything Music does: see [what is missing](#what-it-does-not-do).

## Performance

Measured on January 2, 2027, against the Music app, on one Mac: a MacBook Pro with M1 Pro and 32 GB, on macOS 27.3.1. Both apps
opened on Home, with the same account and nothing playing. Music's window was taller (1238 × 949 points, against 1218 × 629).
Medians; less is better in every row.

| | Music | Presto 0.2 |
| --- | --- | --- |
| Window on screen after launch, app closed for a while | 1,071 ms | **730 ms** |
| Until launch work settles, app closed for a while | 3,021 ms | **845 ms** |
| Window on screen, just after closing the app | 1,081 ms | **739 ms** |
| Memory after a minute, app and its own processes | 270 MB | **130 MB** |
| Memory after a while in front on Home, same count | 229 MB | **190 MB** |
| Processor, idle behind another app (% of one core) | 0.14 | **0.02** |
| Processor, same playlist open with its cover moving (% of one core) | 7.3 | **4.1** |
| Size on disk | 62.8 MB | **35.9 MB** |

- **Moving covers are what costs processor at rest**, in both apps, about 5% of a core for each one on Home. With nothing moving, both stay under
  0.2. Presto moves a cover only while at least half of it shows, and you can turn them off in Settings. That row comes from one stretch of each app,
  60 seconds of Music and 30 of Presto, and counts the app and the video decoding. macOS also works to draw them: 13.5 with Music, 11.7 with Presto.
- **Against 0.1:** the window takes about the same to appear. Presto now uses more memory from the start (0.1 took 66 MB after a minute), because it gets
  the player and Apple's copy of your library ready before the first song.
- Launch rows come from 8 to 10 runs of each app; memory and idle rows, from only 4 or 5. They were taken just before the half-cover rule went in. "A window" is not the same as "content".
- Music does things that Presto does not, such as local files, devices and purchases, and part of its code ships inside macOS.
- **Not measured:** opening an album, searching or going back to a page compared with Music, and memory while playing.

The method and the full tables are in [docs/COMPARATIVA.md](docs/COMPARATIVA.md), and the measurements made during development, in
[docs/MEDICIONES.md](docs/MEDICIONES.md) (both in Spanish).

## What it looks like

<table>
<tr>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/en/album-dark.png"><img src="docs/assets/capturas/en/album-light.png" alt="An album page with its track list"></picture><br><sub>Album</sub></td>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/en/artist-dark.png"><img src="docs/assets/capturas/en/artist-light.png" alt="An artist page"></picture><br><sub>Artist</sub></td>
</tr>
<tr>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/en/lyrics-dark.png"><img src="docs/assets/capturas/en/lyrics-light.png" alt="The lyrics panel next to an album"></picture><br><sub>Synced lyrics</sub></td>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/en/queue-dark.png"><img src="docs/assets/capturas/en/queue-light.png" alt="The queue panel with what plays next"></picture><br><sub>Queue</sub></td>
</tr>
<tr>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/en/search-dark.png"><img src="docs/assets/capturas/en/search-light.png" alt="Search results in Apple Music"></picture><br><sub>Search</sub></td>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/en/library-dark.png"><img src="docs/assets/capturas/en/library-light.png" alt="The albums in the library"></picture><br><sub>Library</sub></td>
</tr>
</table>

<table><tr>
<td width="67%" valign="top"><img src="docs/assets/capturas/en/lyrics-full-dark.png" alt="Full-window lyrics"><br><sub>Full-window lyrics</sub></td>
<td width="33%" valign="top"><img src="docs/assets/capturas/en/mini-dark.png" alt="The mini player with lyrics"><br><sub>Mini player</sub></td>
</tr></table>

<sub>The artists, albums, covers and lyrics in these screenshots are made up: Presto draws them itself. Except the last two, they follow GitHub's light or dark theme.</sub>

## What it does

- **Catalog:** Home, New, Radio, and album, playlist and artist pages, with a dot beside the popular songs of an album, and concerts near you if you turn them on.
- **Your library:** songs, albums, artists, playlists and music videos, kept in a local database so they open without waiting for the
  network. Sort a list, find something in the page you are looking at, and select several songs at once.
- **Search** in all of Apple Music or only in your library.
- **Player:** queue with history, shuffle, repeat, volume and live radio. Autoplay, for when the queue ends, and an experimental crossfade
  are there too, both off until you turn them on. Library Mix picks songs of yours that go well together.
- **Synced lyrics** that fill in progressively, word by word when Apple provides that timing, with translation and pronunciation when it
  has them. In a side panel or the full window.
- **Moving artwork** on albums, playlists and artists that have it.
- **Music videos** in their own window.
- **Now Playing** over the page or in its own window, and a **mini player** with its own lyrics and queue.
- **Library editing:** add and remove music, favorites, Suggest Less, pins, playlist folders; create, rename, reorder and delete playlists; drag
  and drop. **It is on from the start, and changes reach your Apple Music account and all your devices.** You can turn it off in Settings.
- **Get Info** for songs, albums, playlists and music videos, with song credits, and stations created from a song or an artist.
- **Settings:** account, text size, moving artwork, crossfade, concerts, library changes, updates, and which windows stay in front.
- **Accessibility:** VoiceOver labels and actions, keyboard control, adjustable text size, Reduce Motion.
- **English and Spanish**, following the system language.

### How much of it has been tested

Presto has been tried on **one Mac, with one account, on macOS 27.3**. There are automated tests for all of the above, but most of them use made-up data.

- **With a real account:** playback, the queue, autoplay, crossfade, lyrics with translation, one music video, adding and removing an album, creating, editing
  and deleting playlists, signing out and back in, and updating from one version to the next. Some of it was tried with 0.1 and not repeated. Gaps between songs, the crossfade and the timing of the
  lyrics were checked by what the system's player reports, **not by ear**.
- **From the app, only with made-up data or not at all:** created stations, credits, Suggest Less, pins, folders, drag and drop into playlists, reordering playlists,
  Library Mix, concerts, switching to another account, and VoiceOver by ear.

The full list of limits is in [docs/releases/0.2.1.md](docs/releases/0.2.1.md).

## What it does not do

- It does not play music without an **Apple Music subscription**, and it has no sign-in of its own: it uses the account of your Mac.
- **No lossless, no Dolby Atmos, no AutoMix.**
- **No offline downloads.** MusicKit does not offer them to other apps.
- No AirPlay button: choose the output in Control Center.
- It does not play the files you keep on your Mac, buy music or sync devices.

## Install

You need a Mac with **Apple silicon**, **macOS 26 or later** and an Apple Music subscription, signed in to the Music app on that Mac.
It has only been tested on macOS 27.3.

1. Download [`Presto-0.2.1.zip`](https://github.com/Fedeparg/presto/releases/download/v0.2.1/Presto-0.2.1.zip) and open it to unzip it.
2. Move `Presto.app` to your Applications folder.
3. Open it. macOS will block it, because the app is **not notarized by Apple**: that requires a paid developer account,
   which this project does not have. Close the warning without moving the app to the Trash.
4. Go to **System Settings → Privacy & Security**, scroll down to **Security** and click **Open Anyway**, next to the message
   about Presto. The button is there for about an hour after you tried to open the app.
5. macOS warns you once more: confirm that you want to open it, and enter your login password. You only have to do this once, unless you download another version by hand.
6. Presto explains that it needs access to Apple Music, and macOS asks for your permission. Without it, it cannot show your library or
   play anything. If you come from 0.1, macOS asks again.

Not notarized means that Apple has not checked this app for malicious software. Do this only if you trust where you
downloaded it from; Apple explains the steps and the risk [here](https://support.apple.com/guide/mac-help/mh40616/mac). If you would rather not, build it
yourself: it is one command.

**Updates.** From 0.2, Presto tells you in the sidebar when there is a new version, and installs it if you say so, when you quit or right away. You can also ask with
**Presto → Check for Updates…**. Each update is checked against a key that is inside the app, and your library copy and settings are not touched.
Version 0.1 does not have this: install 0.2 by hand, over the old one. [How it works](docs/UPDATES.md).

## Build from source

You need **Xcode 27** and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). No developer account, no certificate.

```sh
git clone https://github.com/Fedeparg/presto.git && cd presto && make run
```

That builds Presto and opens it. If something is missing, it tells you what and how to get it.

| Command | What it does |
| --- | --- |
| `make build` | Builds without opening. The app ends up in `build/publica/Build/Products/Release/` |
| `make run` | Builds and opens |
| `make test` | Runs the tests. No account or network needed once the dependencies are downloaded |
| `make preview` | Opens the interface with made-up music, without an account |
| `make screenshots` | Regenerates the screenshots on this page |

macOS asks for Apple Music access again after every build you make, because without a certificate each build looks like a different app.
A free local certificate avoids it: see [docs/COMPILAR.md](docs/COMPILAR.md) (in Spanish).

## How it works

- **Sound:** native MusicKit. Presto prepares a song when you rest the pointer on it, so it starts sooner. [More](docs/MOTOR.md)
- **Data:** Apple Music's web API, with every response cached in SQLite. What you have already seen shows up from disk first.
- **Library:** a local copy in SQLite, synced in the background. [More](docs/fases/fase-3-biblioteca.md)
- **Interface:** SwiftUI, in a package that knows nothing about the network and can run on made-up data.

How the pieces fit together is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). The rest of the internal documentation is in Spanish, with
a [diary of each phase](docs/fases/README.md).

## About the token, and Apple

Please read this before using Presto.

Every request to Apple Music needs a *developer token* that says which app is asking. The official way to get one is a paid
Apple Developer membership. Presto does not have one, so **when it runs it reads the public token that the music.apple.com web
player uses**, and calls the same API as that web page, part of which is undocumented.

- **What can break:** if Apple changes its website, its API or another undocumented piece Presto relies on (such as the one behind
  its volume control), parts of Presto, or all of it, can stop working at any time and stay that way until it is updated, if it can be.
- **What Apple says:** Apple has not approved this use. The [Apple Media Services terms](https://www.apple.com/legal/internet-services/itunes/us/terms.html)
  (US version; check the one for your country) say you may access its services “only using Apple’s software”, and Apple may
  suspend or close accounts that break them. Using Presto is your decision and at your own risk.
- **Which token is where:** none is in this repository or in the download. Each copy reads the web player's token when it runs and
  keeps it on your Mac.
- **Your account:** your password never goes through Presto. macOS asks for your permission and gives the app a token for your
  account, which Presto sends only to Apple.
- **No analytics, and no servers of its own.** See [Privacy](#privacy).

Presto is an independent project, **not affiliated with, sponsored or endorsed by Apple**. Apple, Apple Music, AirPlay, Mac,
macOS, MusicKit, Swift, SwiftUI and Xcode are trademarks of Apple Inc., registered in the U.S. and other countries and regions.
Other names belong to their owners.

## Privacy

Presto has no analytics, no crash reporting and no servers of its own. It talks to Apple, and to GitHub to find out
if there is a new version. From Apple it uses the Apple Music website and API, the servers that hold covers and videos, and MusicKit, including
the script it loads to show music videos. Apple receives
what any use of Apple Music sends it, such as what you play and the changes you make to your library, under
[its own privacy policy](https://www.apple.com/legal/privacy/).

**Updates.** About once a day, a few minutes after opening, Presto asks GitHub for the list of its own published versions. GitHub receives your IP address, the time, and
that the request comes from Presto, the same for everyone: not your account, your library, your language or your version of macOS. If there are newer versions, Presto also downloads the file that describes the newest, or those of the ones before it if that one is not for your copy,
and, only if you choose to install it, the app: from that GitHub can tell that yours was older. It has [its own privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement).
To turn it off, use **Settings → Updates → Check for updates automatically**: then it only asks when you choose **Check for Updates…**.

**Concerts near you** are off until you choose where to look, in Settings. You can type a city or turn on your Mac's location:
macOS asks you then, never when Presto opens. With location on, Presto reads an approximate position every few hours and turns it
into an area of about 39 × 20 km. Apple Music is only sent that area, to get the row of concerts. The approximate position goes to
Apple Maps to find out what the place is called and show it in Settings. Presto does not save that position, only the area and the
name of the place, and deletes both when you turn location off. While you type a city, the text goes to Apple Maps too, for
suggestions. Links to buy tickets open in your browser and belong to other companies: Presto adds nothing about you to them.

What stays on your Mac, unencrypted:

| Where, inside `~/Library` | What |
| --- | --- |
| `Application Support/Presto` | A database with the copy of your library and saved Apple Music responses (your account name and picture, recommendations, concerts near the area you chose, pages, search results with what you typed, lyrics); and, in a separate file (`developer-token.json`), the web player's public token |
| `Caches/app.presto.Presto` | Covers and pictures, the network caches macOS keeps for the app, and a new version of Presto while it waits to be installed |
| `Preferences/app.presto.Presto.plist` | Settings and window positions; when it last looked for updates and the version you skipped; if you use concerts, the city you chose and the last area (about 39 × 20 km) where your Mac was, with the name of the place |
| `HTTPStorages/app.presto.Presto*`, `WebKit/app.presto.Presto` | Folders macOS creates for any app that uses the network or a web view |

Presto does not write your password or your account's token to its files.

**Signing out** (in Settings) deletes from your Mac the copy of your library, the saved pictures and the saved responses about
your account, and leaves the Music app and Apple Music as they are. It keeps your preferences, the public token and the
catalog pages and searches it had saved, which can show what you looked at or searched for. The city and the location switch are
preferences too: turning location off deletes the last area and its name, and the ✕ next to the city deletes the city.

**To delete everything**, quit Presto, move the app to the Trash and run this in Terminal:

```sh
rm -rf ~/Library/Application\ Support/Presto
rm -rf ~/Library/Caches/app.presto.Presto
rm -rf ~/Library/WebKit/app.presto.Presto
rm -rf ~/Library/HTTPStorages/app.presto.Presto*
defaults delete app.presto.Presto
```

To withdraw the permission too, open **System Settings → Privacy & Security → Media & Apple Music**,
and **Location Services** in the same place if you allowed it.

## Suggestions and contributions

**Suggestions are very welcome.** Ideas, bugs, things that Music does better, a comparison on your Mac:
[open an issue](../../issues/new/choose), in English or Spanish. You do not need to know how to code.
The [roadmap](ROADMAP.md) shows what could come next and what is not planned.
If you want to change something yourself, start with [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE). Presto uses [GRDB](https://github.com/groue/GRDB.swift) and [Nuke](https://github.com/kean/Nuke), also MIT. Their
notices, and those of the code GRDB takes from other projects, are in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
