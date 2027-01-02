# Opening pages while another app reads the window

SwiftUI builds its accessibility tree only when something walks the elements of the window, and keeps it from then on.
With the tree on, opening a page took two to three times as long.

## What turns it on

Tried one by one on the preview app:

| What the other app does | Tree on |
| --- | --- |
| Lists the windows with title, position and size | no |
| Asks for the focused element and window | no |
| Asks what is under a point | no |
| Sets `AXEnhancedUserInterface` and nothing else | no |
| Walks the elements of the page | yes |

`page.paint` says `read by accessibility` in the log when it is on.

## What it cost

- The previous page, kept mounted underneath: nothing measurable.
- The actions of each song row: the largest piece. `accessibilityActions { Button… }` mounts a hidden view per action,
  about five per row. `NamedActions.swift` offers the same actions, in the same order, in one modifier.

Medians in ms, `PRESTO_SELFTEST_ONLY=fluidez`, case `uso` with `PRESTO_FLUID_USE=accesible`. Two alternating passes of
each version, alone on the Mac:

| | Before | After |
| --- | --- | --- |
| Album | 180 · 197 | 140 · 118 |
| Playlist | 193 · 207 | 137 · 109 |
| Artist | 280 · 270 | 201 · 172 |
| Back to Home | 69 · 61 | 44 · 38 |

## Home chosen in the sidebar

Opening something from Home and choosing Home in the sidebar built it again, although its page was still mounted
underneath. Now that page is shown, from the top and with its shelves at the start, and the history starts over as before.
It applies to any section made of shelves, and only one step away from it: further in, its page is no longer mounted. Lists
are still built again, because they have a selection and a search to forget. VoiceOver finds the same page and hears its
title as before. In the log it reads `home return, held`.

Medians in ms, case `uso`, 12 returns per pass, the two versions alternating and identical in everything else. Other work
was going on in the Mac, so the figures are higher than on a quiet one (79–92 before, measured that way):

| `PRESTO_FLUID_USE` | Before | After |
| --- | --- | --- |
| `barra` | 120 · 110 | 54 · 68 |
| `barra,accesible` (one pass) | 180 | 88 |

Opening the album, the playlist and the artist did not change in those passes beyond the noise.

Showing a page that is already mounted could let its old position be seen for an instant. The navigation self-test
(`PRESTO_SELFTEST_ONLY=nav`) looks at every turn that hands a frame over, eight times, with the page and a shelf left away
from their start: all of them, from the first, are at the start. With the scroll put one turn late on purpose, it fails.

## What is left: views nobody sees

With the tree on, the lazy stacks build about twice as many views, or more, outside what is visible. Counted with `BodyCount` on
one opening of each page:

| | Tree off | Tree on |
| --- | --- | --- |
| Artist: cards | 6 | 33 |
| Artist: shelves | 1 | 3 |
| Artist: top songs | 9 | 18 |
| Album: songs | 11 | 15 |
| Album: cards | 0 | 22 |
| Playlist: songs | 10 | 25 |

Taking every accessibility modifier off the cards and the top songs hardly changed the artist page (one pass, on a busy
Mac), so what is left is most likely building those extra views. Not tried yet: building fewer of them without losing
anything VoiceOver can reach, or making each one cheaper.
