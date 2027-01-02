# Popular songs of an album

The most played songs of an album carry a dot to the left of their number, as in Apple Music.

## Where it comes from

The album request asks for `meta[albums:tracks]=popularity`. The songs above 0.7 get the mark
(`DisplayMapper.popularityThreshold`). Neither the parameter nor the limit is a guess: both are in the code of Apple's
web player. Details, and the requests that do not bring it, in [../API-SIN-DOCUMENTAR.md](../API-SIN-DOCUMENTAR.md).

- **Albums saved by an earlier version** are kept under another key, because the request has changed. They are found
  with the former one, shown without marks, and asked for again. Without a network they stay as they were.
- **If Apple stops accepting the parameter**, the album is asked for as before and opens without marks.

## What it looks like

- A 6-point circle in the color of the number, in the place of the favorite star. It follows the tint of the page, the
  selection and Increase Contrast like the number does. It grows with the text as much as the star, up to 9 points.
- The star wins: a favorite shows its star, and so does the row under the pointer or last clicked, where it can be marked.
- Nothing else in the row moves. It is drawn over the margin, so neither the number nor the title knows about it.
- VoiceOver says "Popular" with the state of the row, after "Explicit", also when the star hides the dot.

The size, the color, the place shared with the star and hiding it under the pointer are those of the web player. The
Music app for the Mac has not been looked at.

## Albums opened from the library

Their page comes from the local database and asks Apple for nothing, so there was no request to add the value to. The
library does not have it either: only the songs of a catalog album carry it.

- **The page opens as before**, from the Mac. When its rows appear, `PopularityFeed` asks for the catalog album's songs
  with their popularity and nothing else: about 160 bytes per song before compression, 0.2 s. The dots come then.
- **What is kept** is only which catalog songs stand out, in the response cache, for a week. Later openings have the dots
  in their first frame, also offline. After that week the old ones stay until the new answer comes.
- **Songs are matched by their catalog identifier**, never by title or position. An album with only some of its songs in
  the library marks only those; adding another later marks it without asking again.
- **Nothing is asked** for an album without a catalog counterpart (uploaded or local music) or none of whose songs has
  one, when hovering over an album, or when playing it without opening it.
- **One request per album**, however many times it is opened. Leaving the page does not cancel it: the answer changes
  nothing on screen and is kept for the next time. A failure is silent and is not repeated for 30 seconds. An album
  withdrawn from the catalog counts as answered.
- **It goes with the account.** It is stored among its things, and deleted on sign-out or when the account changes. What
  was asked before is not saved afterwards. In an account without a personal station, whose owner is in doubt at every
  launch, it stays, like the library.
- **It is of one country.** After a change of country it is asked again.
- **If the value stops coming**, the dots already known stay, and it is asked again after a week.

The dots travel in `FavoriteMarks`, like the stars: when they arrive only the star's place and what VoiceOver says of that
row are made again, not the row, the list or the page. They apply only to the album's page: in Songs or in a playlist the
same song has no dot.

An album of more than 300 songs, which Apple would send in two parts, only gets the dots of the first.

## Where it is not

- **Playlists, top songs, search and Songs.** Apple does not send it there, and its web player does not mark them.

## Speed

No difference opening an album. Medians in ms of four openings of albums never seen before, two alternating passes of
each version, `PRESTO_SELFTEST_ONLY=fluidez` with `PRESTO_FLUID_CASES=uso` and `PRESTO_FLUID_USE=nuevas,barra`:

| | Before | After |
| --- | --- | --- |
| Album | 97 · 99 | 98 · 92 |

The mark adds no view to the rows that do not carry it, and no accessibility element to the ones that do.

Opening an album of the library, from asking for the page to having its content, with everything read on the main
thread (the worst case: without having hovered over it). 400 albums of 15 songs in release, each opened once, three
alternating passes, `PRESTO_MEASURE=1` and `LibraryPageCostTests/openingAnAlbumForTheFirstTime`. Median in ms:

| | Before | After |
| --- | --- | --- |
| With its popular songs kept | 0.11 · 0.11 · 0.11 | 0.18 · 0.18 · 0.18 |
| Never asked about | 0.11 · 0.11 · 0.11 | 0.17 · 0.17 · 0.17 |

The 0.07 ms more are reading the catalog identifiers of its songs and what is kept. They are spent out of the main thread
when the album has been hovered over first.

On screen, until the page is there, with made-up data that does not go through the database: no difference. Medians in ms of
eight openings of albums never seen before with the window in front, three alternating passes, `PRESTO_FLUID_USE=nuevas` and
the route of the library:

| | Before | After |
| --- | --- | --- |
| Album of the library | 65 · 66 · 61 | 66 · 64 · 67 |
| The 24 openings together | 64 | 64 |
