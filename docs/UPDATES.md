# Updates

How Presto updates itself, why it does it this way, and what the owner has to do to publish a version.

## Decision: a small updater of our own, not Sparkle

Looked at on January 1, 2027, against the documentation and source of Sparkle 2.11.2.

[Sparkle](https://sparkle-project.org) is the usual answer, and with a paid developer account it would be the right one here too. Without one, it
does not fit, for a reason that is not a matter of taste:

- **It would mean weakening the whole app.** Sparkle is a framework that is loaded when the app opens. Presto is signed without an Apple account and with
  the hardened runtime, and macOS refuses to load a library into such an app, because neither has a Team ID. It was tried with a
  minimal app: `mapping process and mapped file (non-platform) have different Team IDs`. Sparkle's documentation warns about it. The way out is the
  `com.apple.security.cs.disable-library-validation` entitlement, which lets **any** library into the process that holds the user's Apple Music
  token. `Scripts/comprueba-publicacion.sh` rejects it on purpose.
- **Its weak spot is our case.** Version 2.11.2, of December 30, 2026, fixes [a hole that gives root to any local process](https://github.com/sparkle-project/Sparkle/security/advisories/GHSA-x8vx-9cjg-vr2f)
  in apps whose helper is signed ad hoc, when the update is installed with an administrator's password. Presto never asks for that password.

| | Sparkle 2.11.2 | Our own |
| --- | --- | --- |
| Signature | Ed25519, and optionally of the feed | Ed25519 of a file with the version, size, digest and notes |
| Entitlements | Needs one that undoes the hardened runtime | None |
| Dependencies | One more, binary, with a helper app and a command-line tool | None: CryptoKit, Security and `ditto` are in macOS |
| Size | 3.0 MB the framework, for both architectures | See [Cost](#cost) |
| When the app opens | One more library to load | Nothing until three minutes later |
| Interface | AppKit, or write all of it | SwiftUI, like the rest |
| Apps in a folder the user cannot write in | Asks for the password and installs as root | Says so and opens the download page |
| Tested by | Thousands of apps, for years | Only our tests. **This is the real cost of the decision** |

What makes it reasonable to write it is how little it has to do: one app, one repository, no root, no partial updates and no installers.
The dangerous part, putting the new app where the old one is, is a single system call. If Presto ever gets a Developer ID certificate, look at Sparkle
again.

## What happens

1. Three minutes after the first page, if a day has passed since the last time, Presto asks GitHub for the last ten releases. Without
   an answer it tries again three hours later. The timer lets macOS choose the moment, within a margin. It goes on for as long as Presto is open, also after a failure and with a version already on
   offer, which only gives way to a later one. It stops once an update has been accepted.
2. A release counts if its tag is a newer version and it has a `Presto-<version>.update.json`. **Pre-releases count too**: GitHub's “latest
   release” skips them, and until now all of ours are. To publish something without offering it to everyone, leave that file out.
3. That file says the version, the macOS it needs, the size and SHA-256 of the zip, and the notes. Nothing in it is used until its signature
   is checked with the public key inside the app. The newest release is tried first. If it is signed with another key, needs another macOS or is wrong in any other way, the one before it is, and so on: a
   copy that skipped the version that changes the key is offered that one, and then the rest. At most one file for each of the ten. If none can be used, the window gives the reason of the newest.
4. A line appears in the sidebar, above the account. It opens the Software Update window, with the notes and three choices: skip this version,
   install when quitting, or install and reopen. If something is playing, the window says that reopening will stop it, and the default button becomes the other one.
5. Once chosen, the zip is downloaded, compared with what was signed, unzipped in a temporary folder and checked: one app, with our
   identifier, the announced version, newer than this one, made for this processor, and with its code signature intact. This first time it is a rehearsal, so that whatever is wrong is said
   while the user is still there.
6. When Presto quits, and after saving everything, it is unzipped and checked again, and the two apps swap places.

**The swap** is `renamex_np` with `RENAME_SWAP`: the file system exchanges the two folders in one step. There is no moment without an app, or with half
of one, even if the process is killed or the power goes. What was written is flushed to the disk before. The old app is then deleted.

It is only done while quitting because an open app keeps reading texts and images from its folder.

## What can go wrong

| | What happens |
| --- | --- |
| Wrong signature, changed or cut zip, another app inside, older version, another processor | It is rejected, and what had been downloaded is deleted. The window says why. In the automatic check it is only written in the system log |
| Old release published again under a new tag | Rejected: the version is part of what is signed |
| No network, or GitHub's limit (60 requests an hour per address) | In the automatic check, nothing is said. If the user asked, it is explained |
| The user cannot write in the app's folder, or the disk is not APFS | It is said before downloading, with a button to the download page |
| Presto was opened from Downloads and macOS runs it from a read-only copy (*app translocation*) | It asks to move it to Applications |
| Presto is open twice, or also in another user's session | Nothing is replaced: the other one is still reading from the app's folder. It is said before downloading and, if the other one was opened later, the next time Presto opens |
| The disk is full | It is said, and nothing is changed |
| It fails while quitting | The old version stays and the download is deleted. The next time it opens, the sidebar says so, once |
| The app was replaced by hand while it was open | The one that was put there stays |
| Killed halfway | One of the two apps is there, whole. The temporary folder is emptied by macOS |
| Forced to quit after choosing “Install When I Quit” | Nothing is installed. It is offered again the next time Presto opens |

**Quarantine.** macOS marks what a browser downloads, and the first time it is opened shows the warning about an app that is not notarized.
What Presto downloads does not have that mark, so an update opens without the warning. It is not removed by us: apps that download for themselves do not put it, unless they ask
for it. It does mean that after the first installation, what protects the user is our signature, and not Apple's check.

**Apple Music permission.** macOS remembers it for an app that it recognizes by its signature. Published versions are signed with [one certificate of our own](#the-certificate), the same in all of them, so that it is asked for once. 0.1 was signed
without any, and whoever comes from it is asked once more. The window still says that macOS may ask, until it has been seen with two published versions.

**An attacker who already runs programs as the user** can replace Presto with or without an updater. That is out of reach, as in `SECURITY.md`.

### User data

It is outside the app: `~/Library/Application Support/Presto`, `Caches/app.presto.Presto` and the preferences. Updating does not touch it. What the updater
writes is the zip, in `Caches/app.presto.Presto/Updates`, until it is installed, and four preferences that start with `updates.`

- **Coming from an older version**, the database is brought up to date when opened, whichever version it was. `LocalStoreTests` tries it from each one. 0.1 and
  the current code have the same seven steps.
- **Going back to an older version** is only possible by hand. Preferences are kept. If the newer version had changed the structure of the database, the older one
  deletes it and reads the library again from Apple Music: nothing is lost from the account, only the saved pages and lyrics, recent
  searches, the volume and whether autoplay was on.

## Cost

Measured on January 2, 2027, on an M1 Pro, against the commit before the updater.

| | Before | With the updater |
| --- | --- | --- |
| Published app | 29,192 KB | 29,740 KB |
| Zip | 9,523 KB | 9,672 KB |
| From opening to window, median of 10 launches | 328 ms (312–419) | 315 ms (291–425) |
| Of that, creating everything the app needs | 12.1 ms | 12.5 ms |

The difference in launch is within the noise. Measured with a development build that had no access to Apple Music, so up to the window and not to the first page; the updater does nothing between one
and the other. Afterwards there is one timer, and about one request a day of a few kilobytes, off the main thread.

## The key

There is **one** pair of Ed25519 keys. The public half goes in `project.yml`. The private one never goes in the repository, in GitHub or in
a message. It was created on January 2, 2027. With the public one empty, the app says that it cannot update itself, never asks GitHub, and `Scripts/release.sh` stops.

### Creating it (once, the owner)

```sh
mkdir -p ~/.config/presto && chmod 700 ~/.config/presto
swift run --package-path Packages/PrestoKit UpdateSigner new-key ~/.config/presto/update-signing.key
```

It prints the public key, 44 characters that end in `=`, and refuses to overwrite a file. Then:

1. Put the public key in `project.yml`, in `PrestoUpdateKey: ""`, run `xcodegen generate` and commit both `project.yml` and `App/Info.plist`.
2. Save the **private** key in a password manager, as a secure note: `pbcopy < ~/.config/presto/update-signing.key`, paste it, and copy something else afterwards.
3. Save a second copy that does not depend on that account or on this Mac: an encrypted USB drive, or paper in a drawer. It is a single line of 44 characters.
4. Check a copy: paste it into a new file and run `UpdateSigner public-key <file>`. It has to print the same public key.

The file can be somewhere else, or on a disk that is only connected to publish: `PRESTO_UPDATE_KEY_FILE=/Volumes/…/update-signing.key`.

### If it is lost

Nobody is in danger, but installed copies will reject everything that comes after. Create another one, publish a version with it, and ask in the README and in the release for
it to be downloaded and installed by hand. From then on it works again.

### If someone else has it

With the key alone they cannot do anything: they also have to be able to publish in the repository. With both, they can install what they want on every Mac with Presto.

1. Secure the GitHub account first: password, two-factor authentication, sessions and tokens. Delete any release that is not ours.
2. Create another key, in another file, save it like the first one, and put its public half in `project.yml`. Publish **one** version signed with the old key, which is the one installed copies know:

   ```sh
   PRESTO_UPDATE_PREVIOUS_KEY=<old public key> PRESTO_UPDATE_KEY_FILE=<old private key file> PRESTO_UPDATE_NEW_KEY_FILE=<new private key file> Scripts/release.sh <version>
   ```

   Whoever installs it will only trust the new key, so the script also asks for its private half and checks it: without it, that would be the last version they get. From the next version on, sign with the new one, as always.
   Whoever skips that version is offered it first, and then the later ones, as long as it is one of the last ten releases. Do not delete it. Whoever
   chose “Skip This Version” on it only gets it by asking with **Check for Updates…**.
3. Say it openly, in the release and in a security advisory, and ask whoever has not updated to do it by hand.

Keep two-factor authentication on in GitHub: it is the other lock.

## The certificate

It signs the app itself, so that macOS takes every version for the same one. It has nothing to do with the update key: it does not decide what gets installed. It is free, needs no Apple account, and **does not
avoid the warning of the first installation**: only notarization does.

### Creating it (once, the owner)

```sh
Scripts/create-release-certificate.sh
```

It asks for a new password, makes a certificate that lasts 25 years with no personal details in it, puts it in the login keychain, and leaves a copy in `~/.config/presto/release-signing.p12`. Then:

1. Commit `Scripts/release-certificate`. It is the public fingerprint: `Scripts/release.sh` signs with that certificate and no other, and rejects a zip that does not carry it.
2. Save `release-signing.p12` and its password where the update key is, both copies.
3. The first time that `release.sh` signs, macOS asks for the password of the Mac to let `codesign` use it. Choose **Always Allow**.

On another Mac, open the `.p12` file to put it in the keychain.

- **If it is lost:** delete `Scripts/release-certificate`, create another one and publish. Updates go on working, and everybody is asked for the permission once more.
- **If someone else has it:** they could make an app that macOS takes for Presto, with its Apple Music permission, but not get it into anyone's Mac as an update. Change it in the same way and say so.

## Publishing a version

1. Raise `MARKETING_VERSION` in `project.yml`, always with three numbers: installed copies do not find `0.3`, and the script does not accept it. Write its section in `CHANGELOG.md`, `## [0.2.0] …`: it is what people will read in the app, in English, so keep it short. The script fails without it.
2. `Scripts/release.sh 0.2.0`. It signs the zip and checks the result with the key inside the app.
3. Create the release with the tag `v0.2.0` (`v0.2.0-beta` is the same version) and upload the **three** files: the zip, its `.sha256` and the `.update.json`.
   Without changing their names, and all at once: create it as a draft and publish it when they are there.
   Its text comes from `Scripts/release-notes.sh 0.2.0 > build/release/notes.md`: the same section of `CHANGELOG.md`, then `docs/releases/0.2.0.md` if it exists (how to open it, what
   was tested, known limitations, Spanish), then the merged pull requests and the link to every change. GitHub adds the pictures of whoever is named with an `@`.
4. From 0.2 on, publish it as a normal release and not as a pre-release, also while it is a beta: GitHub only shows a normal one as “Latest” at the side of the repository. The title and the text say that it is a beta.
5. In `README.md` and `README.es.md`, the download button at the top goes straight to the zip of that version, `releases/download/v0.2.0/Presto-0.2.0.zip`. Push it once the release is published, or the button leads nowhere. The first time, add the
   button, and take out of the installation steps that it is marked as a pre-release.

Never replace the files of a published release. If something is wrong, publish another version: whoever installed the bad one only gets newer ones.

Presto 0.1 has no updater. Its users install 0.2 by hand, once.

### Before publishing 0.2: the rehearsal in `/Applications`

**0.2 is not published until an update from a real release has worked in `/Applications`.** No test covers GitHub, *App Management*, an app downloaded with a browser or the Apple Music permission. If the swap did not work there,
everyone who installed 0.2 would have to install the next one by hand.

It can be done before because 0.1 has no updater, so nobody is offered what is published for the rehearsal. With the real key already in `project.yml`, in a branch that is not merged:

1. Prepare 0.1.90 and 0.1.91 with `Scripts/release.sh`, each with its `MARKETING_VERSION` and its section in `CHANGELOG.md`. They are lower than 0.2.0, so that a forgotten copy still updates to it.
2. Publish both in GitHub as pre-releases, with their three files and saying that they are a test.
3. Download 0.1.90 with the browser, put it in `/Applications`, approve it in System Settings and open it. **Check for Updates…** and “Install and Reopen”: 0.1.91 has to open, with the library and the settings as they were.
4. Install 0.1.90 again in the same way, and now choose “Install When I Quit”, quit and open it.
5. Delete both releases and their tags. Only then, publish 0.2.

## Tests

`Packages/PrestoKit/Tests/UpdatesTests` publishes made-up versions of a small app on a server on this Mac, and that app updates itself from there, in a temporary folder and with a key made for
each test. They are real processes, a real network connection and a real swap. `UpdateCoordinatorTests` covers when it checks and what the user is asked, and `UpdateTests`, the window, the menu and the sidebar.

To rehearse it with the whole app, 0.2.0 → 0.2.1, on this Mac and without the real key:

```sh
Scripts/build.sh Release
Scripts/update-rehearsal.sh build/Build/Products/Release/Presto.app reopen   # “Install and Reopen”
Scripts/update-rehearsal.sh build/Build/Products/Release/Presto.app quit     # “Install When I Quit”
```

It makes both versions out of a development build, in a temporary folder, signed ad hoc, with the hardened runtime, and with another identifier and their own data, so it can be run with Presto
open. It signs the update with `UpdateSigner` and a key that is deleted at the end with everything else. It checks that 0.2.0 quits and leaves a whole 0.2.1 in its place, that the download is gone, that with `reopen` 0.2.1
opens by itself, once, stays open and uses the same database, and that with `quit` nothing opens. 0.2.1 opens as an app that only lives in the background, so as not to take the keyboard from whoever is using the Mac. Instead of pressing the
buttons, the app is told which one with `PRESTO_UPDATE_CHECK=<port>` and `PRESTO_UPDATE_REOPEN=1`, which run the same code.

To see the window: `PRESTO_UPDATES=available swift run UIPreview` (the other states are in `UIPreview/PreviewUpdates.swift`). With `PRESTO_UPDATES_READ=1` and `PRESTO_SNAPSHOT=<png>` it prints what VoiceOver receives and what the
keyboard does.

**Plain HTTP only exists for that.** The code that allows a server on this Mac, and those two variables, are inside `#if !PRESTO_PUBLICA`. A test reads the source to check it, and `comprueba-publicacion.sh` looks for it in the finished
app and rejects an `Info.plist` that allows unencrypted connections.

**Not covered:** the download from GitHub itself with a real release, `/Applications`, and an app that was downloaded with a browser and approved in System Settings. macOS protects installed apps
from other apps (*App Management*). Presto replaces itself, and Sparkle's source says that swapping is fine when the bundle has no Team ID, but it has not been tried here. If macOS refuses, the old version stays and the window
explains it. That is why [it is rehearsed](#before-publishing-02-the-rehearsal-in-applications) before publishing 0.2. Two user sessions at once have not been tried either: the tests open the app twice in the same one.

## What is left

As of January 2, 2027, the updater is finished and has its key, and `Scripts/release.sh` has made a whole version with that key and the certificate. In order:

1. The owner keeps a second copy of the key and of the certificate, outside the password manager and this Mac.
2. The owner confirms that automatic checks come switched on, as they do now. The other option is to ask the first time Presto opens.
3. With the first update after 0.2, see that macOS does not ask for Apple Music again, and then take that line out of the update window.
4. Go through the window, the notice in the sidebar and the switch in Settings with VoiceOver, by ear. With “Keyboard navigation” on, press the buttons with Tab and Space.
5. Write the section of the version in `CHANGELOG.md`, raise `MARKETING_VERSION` and publish 0.2 with its three files.

### Rehearsed on January 2, 2027

- **Signed with a certificate**, a throwaway one: two versions made with `Scripts/release.sh`, and the whole app updated with both buttons. With the certificate already deleted from the Mac, both had a valid signature and the second met
  the condition by which macOS recognizes the first; an ad hoc one did not. Not seen: the permission itself being kept between two published versions.
- **In `/Applications`, from real GitHub releases** (0.1.90 → 0.1.91, temporary, the published build signed ad hoc, and a throwaway key instead of the real one). Both buttons worked, once each. “Install and Reopen”: about
  two seconds from the click to 0.1.91 open, identical to the published app and with its signature intact. “Install When I Quit”: installed on quitting, nothing opened by itself, and the download was gone. macOS showed no *App Management*
  warning. That was with 0.1.90 downloaded with `gh`, so without the mark that a browser puts.
- **The same from a browser download**, done by the owner with “Install and Reopen”: 0.1.91 opened, identical to the published app. macOS asked for access to Apple Music again. Both releases, their tags and the throwaway key were deleted afterwards. With the
  real key only the signature changes, and `release.sh` checks it.
- The whole app, with `Scripts/update-rehearsal.sh`: “Install and Reopen” and “Install When I Quit”, several times each, all good. From opening 0.2.0 to 0.2.1 being open, between 1.1 and 1.7 seconds.
- The window in Spanish, in the seven cases that the preview has, at 100 % and 200 % of text size: nothing is cut off, and at 200 % the three buttons go one under another. The notice in the sidebar at both sizes, and the section in Settings at 100 %. The notes of
  a version are always in English, as they come from `CHANGELOG.md`.
- What VoiceOver receives: the title and the titles of the notes are headings, the notes have a name, the progress has a name and a value, and every button has its text. Not how it sounds.
- The keyboard: the window opens with no button chosen, Tab goes through them in reading order, Return presses the highlighted one (with music on, the one that does not stop it) and Escape closes the window. Space on a button could
  not be tried: macOS only attends to it in a window that has the keyboard, and the test ones stay behind.

Noticed in passing, and not caused by the updater: `swift test -Xswiftc -DPRESTO_PUBLICA` does not compile for the whole package (`MetricsTests`, `UIPreview` and `EngineProbe` use things that the
published build leaves out). `UpdatesTests` was run in that variant from a copy without them.
