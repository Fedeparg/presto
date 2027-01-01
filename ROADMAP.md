# Roadmap

English · [Español](ROADMAP.es.md)

This page lists what is being worked on in Presto, what could come after, and what will not be done, with the reason.
There are **no dates and no promises**, and the order inside each list is not a strict priority.

**Presto is open to suggestions.** If something you need is missing, or you would order things differently,
[say so](#how-to-suggest-something). What works today is described in the [README](README.md) and, in more detail, in
[docs/ESTADO.md](docs/ESTADO.md) (in Spanish).

| Label | What it means |
| --- | --- |
| **Next** | The most useful things to do now. Many are good places to help |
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
- **It has been tested on one Mac** (Apple silicon, macOS 27.3) with one account. Part of it has only run against made-up data.

## Playback

**Next**

- Fix the window freeze when one song gives way to the next. It can reach 1.7 seconds, mostly if the queue has been opened; the music
  does not stop. The cause is known, and it is half Presto and half macOS.
- Check by ear: that an album plays without gaps, and how the crossfade sounds with different lengths. So far it has been
  checked by what the system's player reports.
- Check autoplay and the stations created from a song or an artist: they have never played with a real account.
- Check media keys with the video window, long sessions, and listening through AirPlay.
- Start faster: a song you click straight away takes more than a second. Resting the pointer on it first avoids most of the wait, so the
  Play button of albums and playlists could prepare the first song too.

**Not planned**

- **An AirPlay button.** On the Mac, Apple's button only directs sound that an app plays itself, not what MusicKit plays. Choose the
  output in Control Center.
- **Lossless, Hi-Res, Dolby Atmos and AutoMix.** The player that Apple offers to other apps does not provide them. Sound is
  AAC at about 256 kbps.
- **Apple Music Sing and SharePlay.** Apple does not offer them to an app like this one.

## Library

**Next**

- Check from Presto, with a real account: pinning songs, albums and artists, playlist folders, drag and drop, “Suggest Less” and
  adding music videos.
- Check signing out and switching accounts with real accounts.
- Reorder playlists with more than 100 songs, or with songs that are not in your library. Today Presto does not offer it, because a song
  that Apple rejected would be lost.
- Check very large libraries: the largest one tried has about 3,000 songs.

**Later**

- A page for each playlist folder.
- Mark music videos as favorites, and pin them.

**Not planned**

- **Removing just one copy of a song that appears twice in a playlist.** Apple's API cannot tell the two apart.
- **Buying from the iTunes Store and syncing with devices.** Apple does not offer them to an app like this one; Music does them.

## Search

**Next**

- Check stores in other countries: only one has been tried.

## Lyrics

**Next**

- Check that synced lyrics stay in time with the sound. This has not been judged by ear.

**Later**

- Check right-to-left languages, songs with more than two singers, and pronunciation timed by syllable, with real songs.

## Music videos

**Next**

- Check playback, seeking and the video window with more videos and accounts: only one has been played in the app.

**Not planned**

- **Songs and videos in the same queue.** MusicKit has no video on the Mac, so videos use a separate player.
- **Choosing a higher quality than Apple sends.** Some videos only arrive at 640 × 360.
- **Picture in picture.** On the Mac, Apple does not let an app turn it on for the web view that plays the videos. The video window can stay
  in front of the others instead.

## Downloads and offline

No code exists for this. The research is in [docs/DESCARGAS.md](docs/DESCARGAS.md) (in Spanish).

**Next**

- A test that decides the way forward: whether Presto can play, with the network off, songs that you downloaded with Music. It
  needs a small test mode that does not exist yet, and it has to be run by hand with the network off.
- Check what the app shows when it starts without a network, with a real account.

**Later**

- If that test works: a “Downloaded” mark, a filter and an offline mode with sound. Downloading would still be done in Music.
- If it does not: an offline mode to browse your library, covers and saved lyrics, with a clear notice.

**Not planned**

- **A download button in Presto.** MusicKit offers no downloads to other apps, the developer agreement does not allow them,
  and extracting the protected audio is out of the question.

## Accessibility

Labels, actions, keyboard control, adjustable text size and Reduce Motion are there. What Presto gives VoiceOver has been checked; how it sounds has not.

**Next**

- Check with VoiceOver by ear, and with Increase Contrast, Reduce Transparency and full keyboard navigation turned on.
- With very large text in a small window, keep titles from breaking in the middle of a word.

**Later**

- Make sidebar and player icons grow with the text size.

## Performance and stability

The figures for this version, compared with Music, are in the [README](README.md#performance).

**Next**

- Remove the window freeze when one song gives way to the next.
- Measure what is missing against Music: opening an album, searching, going back to a page, and memory while playing.
- Use less processor time when Home is in view and idle: today it is almost twice that of Music. Almost all of it is playing moving artwork; one option is to pause it
  after a while without activity.
- Show Home within 400 ms of launch, and return to a page already visited within 50 ms. The measurements made before the
  current interface did not reach either goal.

**Later**

- Lower the processor cost of animations such as synced lyrics.
- Measure battery use with moving artwork.

## Interface, menus and windows

**Next**

- Check menus, shortcuts and dragging by hand, with the app in front.
- Check the first launch on a Mac that has never opened Presto: the permission, no account, no subscription.

**Later**

- Reopen on the section you were in.
- Mini player: search, and resizing with large artwork.

## Distribution and security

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

- A few tests still depend on the real clock and can fail on a busy machine.
- The automated interface test, run in the background, leaves shortcuts and sidebar clicks untested. It says so, but still exits as a success.

## How to suggest something

You do not need to know how to code, and you can write in English or Spanish. Look at the
[open issues](../../issues) first, and then use one of the two templates:

- [**Suggestion**](../../issues/new?template=suggestion.md): ideas, improvements and comparisons with Music. Say what you want to
  do and how you manage today.
- [**Bug**](../../issues/new?template=bug.md): something does not work. Include the steps and your Presto and macOS versions.

Never paste tokens, request headers or network logs. To help with something on this page, open an issue saying which item,
so that two people do not do the same work.
