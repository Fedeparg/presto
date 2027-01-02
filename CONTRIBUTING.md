# Contributing to Presto

Presto is in beta and **open to suggestions**. You do not need to write code to help.

Issues are welcome in **English or Spanish**. Code comments, commit messages and new documentation are in English. Until January 2027 they were in
Spanish, so you will find both: there is no need to translate what you are not changing.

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

Small, in English, one change each. The title says what changes for whoever uses or reads it; the body says **why**:

```text
The queue keeps its place when you remove a song

Removing a row sent the list back to the top, because its identity changed.
Now it is kept, and only what is below moves.
```

### Changelog and credit

If people will notice your change, add a line to `CHANGELOG.md`, under **Unreleased**, in New, Changed or Fixed. Say what it means for whoever uses Presto, not how it is done.

End it with your GitHub name, as in `(thanks @your-name)`. It also goes for whoever reported the problem or had the idea. The release page shows everyone named there, with their picture.

By contributing, you agree that your work is published under the [MIT license](LICENSE).
