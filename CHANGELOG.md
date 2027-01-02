# Changelog

Notable changes in each version. Each one says what is **new**, what has **changed** and what is **fixed**.
The app shows the section of a version when it offers it, and so does its [release page](https://github.com/Fedeparg/presto/releases).

## [0.2.1] beta - 2027-01-02

### New

- ⇧⌘A deselects all the songs in a list, as in Music.

### Changed

- Songs opens three times faster, and Albums in about half the time.
- Going back to a page of the sidebar that you saw a moment ago, such as Home, New or Albums, takes about a third less time. It opens from the top, as before.
- The lyrics and queue buttons of the player are as large as in Music.
- When they are on, and shuffle and repeat too, their color over the dark player is drawn as in Music, and stays bright over light and colorful covers instead of fading into them.
- On Home, only the covers that Music moves are moving: your large cards such as your station and your mixes. The small cards and editorial playlists stay still, which uses less network, memory and processor.
- The order of Songs is kept up to date in the background, so a new song, a favorite or a play is in its place before you open the page.

### Fixed

- The first click in the sidebar just after opening Presto no longer gets lost, which left the old page on screen until the next click.
- Pressing ⌘A right after opening a long list chooses all of it, not only the songs that had loaded so far.

## [0.2.0] beta - 2027-01-02

### New

- **Updates from the app.** Presto tells you when there is a new version, and installs it when you quit or right away. It asks GitHub about once a day; you can turn it off in Settings.
- **Popular songs.** A dot marks the most popular songs of an album, also in albums opened from your library.
- **The whole Home page**, with Top Picks for You, Back in Rotation and the other rows that Music shows.
- **Concerts on Home**, near your Mac or in a city that you choose in Settings. It is off until you turn it on.
- **Library Mix**, in the Controls menu: starts with a song from your library and goes on with others that suit it.
- **Now Playing from the cover.** Click the cover in the player to open it over the page, or hold ⌘ to open it in its own window.
- **Songs is a table**, with one line per song, columns you can resize, and sorting by genre and by favorite.
- Stations made of songs show what is playing and let you skip.
- Menus with the options, order and shortcuts of the Music app, among them Suggest Less for albums and playlists, Stop, and adding a whole album or playlist to another.

### Changed

- The queue, the lyrics and Now Playing open without stutters, and pages open faster with VoiceOver on.
- Songs start sooner after a click, and quick presses of Next land on the right one.
- Presto now uses more memory just after opening, because it gets the player ready before the first song.
- Albums and playlists take the color of their cover across the whole window.
- Cards grow with the window, with their play and “…” buttons in the corners.
- The mini player shows more of the cover, and everything in it can be reached with the keyboard.
- Autoplay goes on with similar songs instead of a station, in its own part of the queue.
- Moving covers stay still until at least half of the cover shows, which uses less processor.

### Fixed

- The window no longer freezes for a second or more when one song gives way to the next with the queue open.
- Songs that could be played no longer stop with a message saying that they cannot.
- The player no longer looks as if it were loading while the song is already playing.
- Skipping and pausing quickly no longer stops the sound.
- Removing a music video just after adding it no longer freezes Presto.
- Signing out also deletes recent searches and everything else kept from the account.

## [0.1.0] beta - 2026-12-31

First public version, a beta in early development.

### Added

- Home, New, Radio, and album, playlist and artist pages from Apple Music.
- Local library, synced in the background: songs, albums, artists, playlists and music videos.
- Sorting, finding something in the page, and selecting several songs.
- Search in Apple Music or in your library.
- Native playback with MusicKit: queue with history, shuffle, repeat, volume and live radio.
- Autoplay when the queue ends, and an experimental crossfade. Both are off by default.
- Synced lyrics with progressive fill, in a side panel or the full window, with translation and pronunciation when Apple provides them.
- Moving artwork.
- Music videos in their own window.
- Mini player with lyrics and queue.
- Favorites, Suggest Less, adding and removing music, and creating, renaming, reordering and deleting playlists.
- Pins, playlist folders, and drag and drop.
- Get Info, song credits, and stations created from a song or an artist.
- Settings: account, text size, moving artwork, crossfade, library changes, and keeping the mini player and video windows in front.
- A first launch that explains the permission and what is missing.
- VoiceOver labels and actions, keyboard control and adjustable text size.
- English and Spanish.

Part of this has only been tried with made-up data. What has been tested, and the known limitations: [docs/releases/0.1.0.md](docs/releases/0.1.0.md).
