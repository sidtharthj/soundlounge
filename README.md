# SoundLounge

A pocket YouTube music player that sits on your desktop or in your phone, with a click wheel you actually turn.
For Windows, Android and Mac. No adverts of its own, no tracking.

![SoundLounge on the desktop](docs/device.png)

## What it does

- **Click wheel.** Spin to scroll, change the volume or seek. Touch, mouse and keyboard work too.
- **No window frame.** On Windows and Mac you only see the device. It opens in a
  quarter of the screen; drag its body to move it, pull an edge to resize it.
- **Playlists and mixtapes.** Ordinary playlists without limits, or a 60 or 90 minute cassette with two sides.
- **Your own files, likes, queue, sleep timer and backups.**
- **Four colours**, with cover art redrawn in dots.

## Where the music comes from

Everything you search for comes from YouTube, and you can play as a guest or sign in under **YouTube account** on the
home screen. You sign in on Google's own page, on Windows in a browser window beside the app;
SoundLounge never sees your password.

- Songs play in YouTube's own small player. It has to stay visible, so they pause when the app is hidden or minimised.
- YouTube's adverts stay, unless the account you signed in with is free of them.
- Songs cannot be downloaded.
- Signing in does not bring your YouTube playlists or likes into SoundLounge.

Audio files of your own can be added under **My files**. Those also play in the background: on Windows and Mac, closing
the app during such a song leaves it playing from the tray or menu bar.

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
SoundLounge is not connected with YouTube or Google.

Made with AI assistance.
