# Contributing to Presto

Presto is at 0.1 and **open to suggestions**. You do not need to write code to help.

Issues and pull requests are welcome in **English or Spanish**. The internal documentation, code comments and commit messages are in Spanish.

## Ideas

[Open a suggestion](../../issues/new/choose). Say what you are trying to do and what gets in the way; the solution can come later.
If Music does it better, a description of how it behaves there helps a lot.

## Bugs

[Report a bug](../../issues/new/choose) with the steps, what you expected, what happened, and your macOS and Presto versions.

**Security problems are reported privately**, not in an issue: see [SECURITY.md](SECURITY.md).

**Never paste tokens.** `developer-token.json`, request headers and network logs can contain one. Do not attach `Presto.sqlite` either: it holds
a copy of your library. Check that screenshots do not show
anything about your account that you would rather keep private.

## Comparisons with Music

Numbers from other Macs are useful. Say which Mac and macOS version, what you measured and how, and how many times you repeated it.

## Code

For anything bigger than a small fix, open an issue first so that nobody works in vain.

1. Get **Xcode 27** and XcodeGen (`brew install xcodegen`).
2. `make run` builds and opens Presto. No certificate needed. Details in [docs/COMPILAR.md](docs/COMPILAR.md).
3. `make preview` opens the interface with made-up music: enough for most interface work, without an account.
4. `make test` must pass. Add a test when you fix a bug or change behavior.

Good to know:

- `PrestoUI` knows nothing about the network or MusicKit. `AppCore` joins the pieces. The map is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
- Interface text goes in both languages, English and Spanish.
- The repository contains no tokens, no account data, and no artwork or lyrics from Apple Music in screenshots. Please keep it that way.
- If you claim something is faster, include the measurement. [docs/GUIA-RAPIDA.md](docs/GUIA-RAPIDA.md) explains the tools.
- These scripts use your real Apple Music account; read them before running them: `measure.sh`, `playback-check.sh`, `video-check.sh`, `queue-check.sh`,
  `edit-check.sh` and `api-probe.sh`. The last two can **change your library**.

### Commits

Small, in Spanish, one change each. The title says what changes for whoever uses or reads it; the body says **why**:

```text
La cola no pierde el sitio al borrar una canción

Al quitar una fila, la lista volvía al principio porque cambiaba su identidad.
Ahora se conserva y solo se mueve lo que hay debajo.
```

If you do not write Spanish, use English: it is not a reason to reject a contribution.

By contributing, you agree that your work is published under the [MIT license](LICENSE).
