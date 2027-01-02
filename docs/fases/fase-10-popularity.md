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

## Where it is not

- **Albums opened from the library.** Their page comes from the local database and asks Apple for nothing, so the value
  is not at hand. It would take a request per album, or saving it during the sync.
- **Playlists, top songs, search and Songs.** Apple does not send it there, and its web player does not mark them.

## Speed

No difference opening an album. Medians in ms of four openings of albums never seen before, two alternating passes of
each version, `PRESTO_SELFTEST_ONLY=fluidez` with `PRESTO_FLUID_CASES=uso` and `PRESTO_FLUID_USE=nuevas,barra`:

| | Before | After |
| --- | --- | --- |
| Album | 97 · 99 | 98 · 92 |

The mark adds no view to the rows that do not carry it, and no accessibility element to the ones that do.
