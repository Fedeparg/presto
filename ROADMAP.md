# Roadmap

English · [Español](ROADMAP.es.md)

This page lists what is being worked on in Presto, what could come after, and what will not be done, with the reason.
There are **no dates and no promises**, and the order inside each list is not a strict priority.

**Presto is open to suggestions.** If something you need is missing, or you would order things differently,
[say so](#how-to-suggest-something). What works today is described in the [README](README.md) and, in more detail, in
[docs/ESTADO.md](docs/ESTADO.md) (in Spanish).

| Label | What it means |
| --- | --- |
| **In progress** | Being built on a separate branch, not merged yet. It may change or not arrive |
| **Next** | The most useful things to do after that. Many are good places to help |
| **Later** | Worth doing, with no one on it |
| **Not planned** | Will not be done, or cannot be done as things stand. The reason is given |

Items that start with **Check** are things that are built but have only been tried with made-up data, or not tried at all.
You can help with many of them without writing code.

## What limits this project

- **There is no paid Apple Developer account.** So the app is not notarized, macOS blocks it the first time you open it, and
  Presto uses the public token of the music.apple.com web player instead of its own.
- **Part of the API is undocumented.** Apple can change it, or the web token, at any time, and Presto would stop working.
  Apple has not approved this use.
- **Sound comes from Apple's own player**, through MusicKit. Presto can only play what that player offers.
- **It has been tested on one Mac** (Apple silicon, macOS 27.3). Much of it has only run against made-up data.

## Playback

**Next**

- Check the queue, next and previous, shuffle, radio stations, media keys and Control Center with real sound, including long
  sessions and listening through AirPlay.
- Check that an album plays without audible gaps between tracks.
- Start faster: a song you click straight away takes 1.3 to 1.5 seconds. It takes 0.1 seconds after resting the pointer on it,
  so the Play button of albums and playlists could prepare the first song too.
- Create a station from a song or an artist.

**Later**

- Keep playing similar music when the queue ends, like autoplay in Music.
- Look into an AirPlay button. Today you choose the output in Control Center.
- Crossfade between songs. MusicKit marks its crossfade setting as unavailable on macOS. An experiment got it working through a
  private function of the system, which any macOS update could break, and it has not been judged by ear.

**Not planned**

- **Lossless, Hi-Res, Dolby Atmos and AutoMix.** The player that Apple offers to other apps does not provide them. Sound is
  AAC at about 256 kbps.
- **Apple Music Sing and SharePlay.** Apple does not offer them to an app like this one.

## Library

**In progress**

- Better handling of the covers you uploaded to your own playlists: today they can stop loading after 24 hours.

**Next**

- Selecting several songs at once.
- A “Get Info” window.
- Drag songs onto a playlist or onto the queue.
- Sort the Songs list by clicking its column headers.
- Search inside the page you are looking at.
- Reorder the songs of a playlist. Apple accepts the change; the interface for it is missing.
- “Suggest Less”, next to favorites.
- When you add a song to a playlist and Apple also adds it to your library, show it there at once.
- When you remove something that was pinned, take it out of the sidebar at once.
- Check playlist folders, pinned artists and songs, and very large libraries with real data.
- Check signing out and switching accounts with real accounts.

**Later**

- An artist view in your library with two columns: artists on one side, their albums and songs on the other.
- Pin and unpin from Presto, and create playlist folders and move playlists into them. Apple documents creating a folder, but not
  pinning or moving, so those need careful testing first.
- A page for each playlist folder.
- Add music videos to the library, mark them as favorites and remove them.
- Show song credits.

**Not planned**

- **Removing just one copy of a song that appears twice in a playlist.** Apple's API cannot tell the two apart.
- **Buying from the iTunes Store and syncing with devices.** Apple does not offer them to an app like this one; Music does them.

## Search

**Next**

- Check typing and ⌘F in the real app.
- Check stores in other countries: only one has been tried.

**Later**

- A layout closer to other Mac apps: the title above the search field, or the field in the toolbar.
- Categories drawn as colored tiles instead of looking like albums.
- Smaller cards for the top results, and one single style for “See All”.

## Lyrics

**Next**

- Check that synced lyrics stay in time with the sound. This has not been judged by ear.
- Full-window lyrics: add volume, the lyrics and queue switch, favorite and the mini player, and do not leave the close button on
  its own.
- Disable the lyrics button when a song has no lyrics.

**Later**

- Show translations and pronunciation when Apple provides them.
- Easier reading in the side panel, with less blur on the lines that are not playing.
- A full-window background closer to the colors of the cover, without losing contrast.
- Check right-to-left languages and songs with more than two singers.

## Music videos

**Next**

- Check playback, seeking and the video window with more videos and accounts.

**Later**

- Library actions for videos (see [Library](#library)).
- Picture in picture and AirPlay for videos.

**Not planned**

- **Songs and videos in the same queue.** MusicKit has no video on the Mac, so videos use a separate player.
- **Choosing a higher quality than Apple sends.** Some videos only arrive at 640 × 360.

## Downloads and offline

No code exists for this yet. The research is in [docs/DESCARGAS.md](docs/DESCARGAS.md) (in Spanish).

**Next**

- A test that decides the way forward: whether Presto can play, with the network off, songs that you downloaded with Music. It
  needs a small test mode that does not exist yet, and it has to be run by hand with the network off.
- Check what the app shows when it starts without a network.

**Later**

- If that test works: a “Downloaded” mark, a filter and an offline mode with sound. Downloading would still be done in Music.
- If it does not: an offline mode to browse your library, covers and saved lyrics, with a clear notice.

**Not planned**

- **A download button in Presto.** MusicKit offers no downloads to other apps, the developer agreement does not allow them,
  and extracting the protected audio is out of the question.

## Accessibility

Labels, keyboard control, adjustable text size and Reduce Motion are there. These are the main known gaps.

**Next**

- While full-window lyrics are open, keep the keyboard and VoiceOver from reaching what is behind them.
- Add the missing VoiceOver actions on song rows: add to library, add to a playlist, delete and share.
- Announce what changes: the selected row when you use the arrows, search results, pages that finish loading, and queue actions.
- Make keyboard focus visible in lists and results.
- Reorder the queue with the keyboard.
- Honor Reduce Motion in the queue.
- Keep Tab away from hidden items in Search.
- Show the mini player controls with the keyboard alone.
- Better contrast for text over covers and photos, and in full-window lyrics with bright covers.
- Check with VoiceOver by ear, and with Increase Contrast, Reduce Transparency and full keyboard navigation turned on. In
  particular, check whether Space pauses the music when it should press the focused button.

**Later**

- With large text, let titles use two lines, and read long album descriptions without a mouse.
- Say the album and track number in song rows, and that an entry in the queue has already played.
- Selection colors that stay readable with every accent color, and a larger favorite star.
- Make sidebar and player icons grow with the text size.

## Performance and stability

The current figures are in the [README](README.md#performance).

**Next**

- Use less processor time when the app is idle. Almost all of it on Home is playing animated artwork; one option is to pause it
  after a while without activity.
- Measure again with the current interface, with the screen on.
- Show Home sooner after launch: 446 ms, with a goal of 400 ms.
- Return faster to a page already visited: 73 ms, with a goal of 50 ms.
- A comparison with Music. Until then, Presto does not claim to be faster.
- Avoid a rare crash that can happen when a list is removed from the window, seen once in the test app.

**Later**

- Lower the processor cost of animations such as synced lyrics.
- Measure battery use with animated artwork.
- Respond faster to the first letter typed in Search.

## Interface, menus and windows

**In progress**

- A first launch that explains what is happening: permission, account, network and subscription.
- Menus and keyboard shortcuts closer to those of Music, including a Dock menu.

**Next**

- Fix small windows with the queue or lyrics open, where titles get cut to a few letters.
- Make the “…” button of each song easier to find.
- Check menus and shortcuts by hand, with the app in front.

**Later**

- Share, search and sort in the toolbar.
- Keep the player bar clear of the queue and lyrics panels.
- A stronger album and playlist tint in light mode, a taller artist header and richer cards on Home.
- Reopen on the section you were in.
- A simpler text size control in Settings.
- Show disc headings in albums with several discs, and the explicit mark next to the album title.
- Mini player: a background that follows the cover, search, more song actions and resizing with large artwork.

## Distribution and security

**In progress**

- Leaving the automated test modes out of the app that gets published.
- Hardening the published app (hardened runtime, and stricter handling of the account token and of the video web view).
- Making signing out also remove your personal station and saved lyrics.
- A private way to report security problems.

**Next**

- Build and test automatically on GitHub.
- Check macOS 26. It is the minimum version, but Presto has only run on macOS 27.3. Reports are very welcome.

**Later**

- Tell you when there is a new version. Today you download it by hand, and macOS asks you to allow each new version again.
- Find out whether Presto can be built and run on an Intel Mac. Today only Apple silicon is supported.

**Not planned**

- **Notarization and an official developer token**, unless the project gets a paid Apple Developer account.
- **Other platforms.** Presto is a Mac app built on Apple's frameworks; being multiplatform was ruled out from the start.

## For contributors

Work that users do not see, but that makes the rest easier. Read [CONTRIBUTING.md](CONTRIBUTING.md) first.

**Next**

- Tests that do not depend on the real clock, so that a busy machine cannot make them fail.
- The automated interface test should report what it skipped instead of saying that everything passed.

**Later**

- Join rules and test helpers that are written more than once, and remove unused code.

## How to suggest something

You do not need to know how to code, and you can write in English or Spanish. Look at the
[open issues](../../issues) first, and then use one of the two templates:

- [**Suggestion**](../../issues/new?template=suggestion.md): ideas, improvements and comparisons with Music. Say what you want to
  do and how you manage today.
- [**Bug**](../../issues/new?template=bug.md): something does not work. Include the steps and your Presto and macOS versions.

Never paste tokens, request headers or network logs. To help with something on this page, open an issue saying which item,
so that two people do not do the same work.
