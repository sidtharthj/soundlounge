# SoundLounge

A pocket music player that sits on your desktop or in your phone, with a click wheel you actually turn.
For Windows, Android and Mac. No adverts of its own, no tracking.

![SoundLounge on the desktop](docs/device.png)

## What it does

- **Click wheel.** Spin to scroll, change the volume or seek. Touch, mouse and keyboard work too.
- **No window frame.** On Windows and Mac you only see the device. Drag its body to move it, pull an edge to resize it.
- **Keeps playing in the background.** On Windows and Mac, closing it during a song leaves it playing from the tray or menu bar.
- **Playlists and mixtapes.** Ordinary playlists without limits, or a 60 or 90 minute cassette with two sides.
- **Your own files, likes, queue, sleep timer and backups.**
- **Four colours**, with cover art redrawn in dots.

## Where the music comes from

| Source | What you need | Downloads |
|---|---|---|
| Audius | Nothing | When the artist allows it |
| Internet Archive | Nothing | Yes |
| Your own files | The files | They are already yours |
| YouTube | Nothing; signing in is optional | No |
| Spotify | Spotify Premium and a free client ID | No |

YouTube songs play in YouTube's own small player. It has to stay visible, so they pause when the app is hidden,
and YouTube's adverts stay unless your account is free of them.

Spotify songs keep their own section and queue, because Spotify does not allow mixing them with other services.

## Linking Spotify

1. Open the [Spotify developer dashboard](https://developer.spotify.com/dashboard) and create an app.
2. Add the redirect addresses that SoundLounge shows under **Spotify** on the home screen, and tick **Web API**.
3. Paste the client ID into SoundLounge and sign in. Your browser opens for this; SoundLounge never sees your password.

Your liked songs, your own playlists and recently played songs are then brought over. Spotify does not share the songs
of playlists you only follow. **Disconnect** removes everything again.

## Building it

You need [Flutter 3.50](https://docs.flutter.dev/get-started/install).

```
cd app
flutter test
flutter build windows --release                                     # then: ISCC packaging/windows.iss
flutter build apk --release --split-per-abi --target-platform android-arm64
flutter build macos --release                                       # on a Mac
```

Windows also needs Developer Mode and the Visual Studio Build Tools with "Desktop development with C++".
GitHub builds the Mac app on every push to `main`; it is under **Actions > Mac app > Artifacts**. The Mac app is not
signed by Apple, so the first time you have to allow it under **System Settings > Privacy & Security**.

## Finding your way

- `app/`: the app
- `docs/`: [product idea](docs/PRODUCT.md), [design](docs/DESIGN.md), [current state](docs/SUMMARY.md)
- `packaging/`: the Windows installer script

SoundLounge 1.x, the original Python and React version, is in the git history up to commit `3ab709c`.
SoundLounge is not connected with Spotify, YouTube, Audius or the Internet Archive.
