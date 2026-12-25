<div align="center">

# SoundLounge

**The music player you turn, not scroll.**

A pocket player with a real click wheel, mixtapes that go into a cassette deck, and a hi-fi stereo when you fill the screen.
All of YouTube's music behind it. Free, for Windows, Android and Mac.

**[⬇ Download the latest version](https://github.com/sidtharthj/soundlounge/releases/latest)**

![Three SoundLounge players: a song, a mixtape in the deck, and a search](docs/device.png)

</div>

## Spin it

The wheel is the whole player. Turn it to scroll, change the volume or seek; press the middle to choose. It ticks under
your finger on a phone, follows your mouse on a computer, and every key you would expect works too.

On your desktop there is no window around it, just the player. Drag it anywhere, make it any size.

## Make a mixtape. Then play it like one.

<img align="right" width="300" src="docs/tape.gif" alt="A cassette goes into the deck, plays, and is turned over">

Pick 60 or 90 minutes, fill side A and side B, give it a name, a note and a color.

Press play and the cassette slides into the deck, the door shuts, and the reels start to turn. They really do fill and
empty as the side plays.

- **Swap sides** at any moment, right where you are
- **Rewind** when a side ends, or turn repeat on and the tape rewinds itself
- **Share a tape** as a short code that a friend can paste into theirs

<br clear="right">

## Fill the screen. Now it is a stereo.

![SoundLounge as a stereo with a tape in the deck](docs/stereo.png)

One key turns the pocket player into a full hi-fi, without missing a beat of the song. A tuning dial that follows the
music and can be dragged, heavy knobs for volume and lists, a key for every page, and what plays next always in view.

![The stereo with a list of liked songs](docs/stereo_song.png)

## Find anything

Start typing and the top songs appear as you go. Or paste a YouTube link, a song or a whole playlist, and it opens.

## Six colors

![Field blue, Putty, Tomato, Night, Tuxedo and Sailor](docs/colors.png)

**Field blue, Putty, Tomato, Night, Tuxedo** and **Sailor**. The player, the wheel, the screen and every cover change along,
and the covers are redrawn dot by dot to match.

## And everything else you want from a player

| | |
|---|---|
| **Playlists** | As many as you like, as long as you like |
| **Liked songs and history** | One press on the heart, and it is there tomorrow |
| **Your own files** | Add the music you have. It plays on in the background |
| **Queue** | Play next, add to the end, jump, remove |
| **Similar songs** | One song leads to the next |
| **Sleep timer** | 10 to 90 minutes, and the music stops |
| **Your account, or none** | Play as a guest, or sign in with YouTube on Google's own page |
| **Media keys** | Headset buttons, lock screen and keyboard all work |
| **Real buttons** | The wheel, the knobs and every key have a sound and a volume of their own |
| **Updates** | A new version is found, fetched and installed from inside the app |
| **Backup** | Everything you made, in one file, to take along |
| **Private** | No tracking and no adverts of its own. Your library stays on your device |

## Get it

| | |
|---|---|
| **Windows** | [Download](https://github.com/sidtharthj/soundlounge/releases/latest) the `setup.exe` and open it. If Windows asks: **More info > Run anyway** |
| **Android** | [Download](https://github.com/sidtharthj/soundlounge/releases/latest) the `.apk` on your phone and open it |
| **Mac** | [Download](https://github.com/sidtharthj/soundlounge/releases/latest) the `.dmg`, drag the app to Applications, and allow it once under **System Settings > Privacy & Security** |

From 2.5 on, new versions come through **Settings > Updates**.

<details>
<summary><b>Keys</b></summary>

| Key | Does |
|---|---|
| Up, Down, Enter | Turn and press the wheel |
| Esc or Backspace | Back |
| Space | Play or pause |
| Left, Right | Previous or next song |
| + and - | Volume |
| / | Search |
| F11, or Ctrl+Cmd+F on a Mac | Pocket player or stereo |

</details>

<details>
<summary><b>For developers</b></summary>

Built with [Flutter 3.50](https://docs.flutter.dev/get-started/install). One code base for all three systems.

```
cd app
flutter test
flutter build windows --release                                     # then: ISCC packaging/windows.iss
flutter build apk --release --split-per-abi --target-platform android-arm64
flutter build macos --release                                       # on a Mac
```

Windows also needs Developer Mode and the Visual Studio Build Tools with "Desktop development with C++".
GitHub builds the Mac app on every push to `main`, and plays music in it.

- `app/`: the app
- `docs/`: [product idea](docs/PRODUCT.md), [design](docs/DESIGN.md), [current state](docs/SUMMARY.md)
- `packaging/`: the Windows installer script and the pictures on this page
- [SECURITY.md](SECURITY.md): what the app protects, and how to report a problem

SoundLounge 1.x, the original Python and React version, is in the git history up to commit `3ab709c`.

</details>

SoundLounge is not connected with YouTube or Google.

Made with AI assistance.
