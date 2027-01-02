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
each version, on a Mac with other work running, so only the difference counts:

| | Before | After |
| --- | --- | --- |
| Album | 194 · 230 | 112 · 124 |
| Playlist | 189 · 181 | 112 · 129 |
| Artist | 289 · 322 | 169 · 190 |
| Back to Home | 61 · 50 | 38 · 42 |
