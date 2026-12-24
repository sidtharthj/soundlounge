# SoundLounge Pocket: summary
Last updated: 25 Dec 2026. Status: version 2.0.0 works on Windows and in the Android emulator. macOS is not built.

## Where things are
- Code: this repository, app in `app/`. It replaced SoundLounge 1.x, which stays in git history up to `3ab709c`.
- Installers: `packaging/out/` (Windows setup, Android APK for 64-bit ARM phones).
- Product idea: `docs/PRODUCT.md`. Design: `docs/DESIGN.md`.

## Decisions
- One Flutter app for Android, Windows and macOS. Audio only: anything that is not `audio/*` is rejected.
- Niche: a pocket device with a real click wheel, and mixtapes with a Side A and B that run out of tape.
- Sources: Audius (default), Internet Archive, own files, YouTube (off by default).
- YouTube: search works, playback was refused (403, or "confirm you're not a bot") on this machine. No workaround is built.
- Downloads from Audius need the artist's permission, which many songs lack.
- No Google login or sync: it needs a Google Cloud project created by the owner. Backup is export/import to a file.

## Checked
- 246 automated tests pass, analyzer clean. Independent review: 11 findings, all fixed.
- Windows, real app: search, play, like, mixtape, download, play a download, resume after restart, one copy at a time, install and uninstall (library kept).
- Graphics: 7 launches out of 7 opened in under a second, 4 forced onto Intel (`--gpu=low`), 2 left to Windows (it chose Intel), 1 on NVIDIA (`--gpu=high`). An earlier hang on Intel could not be reproduced; the display was probably asleep then.
- Android emulator, release build: search, play, 100 s with the screen off, next with the screen off, notification controls, resume after a forced stop.

## Not checked
- A real phone, headphones being unplugged, calls, vibration. File picker and own files in the running app. Backup and tape codes in the running app.
- A PC that has only Intel graphics.
- macOS: project is set up, never built.

## Before sharing beyond personal use
- The APK is signed with this computer's debug key. An update must be signed with the same key, so make a proper one first.
- The Windows installer is unsigned, so SmartScreen may warn.

## Building
- Windows: in `app/`, `flutter build windows --release`, then `ISCC packaging/windows.iss`. Needs Developer Mode and Visual Studio Build Tools with "Desktop development with C++".
- Android: `flutter build apk --release --split-per-abi --target-platform android-arm64`
- Memory is tight: run one build or the emulator at a time.
- Windows stops drawing apps while the display sleeps, so screenshots come out white. Wake the display before UI tests.
