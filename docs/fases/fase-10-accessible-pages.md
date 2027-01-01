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
