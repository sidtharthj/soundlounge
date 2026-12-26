<div align="center">

<img src="app/assets/icon.png" width="120" alt="The PhonL logo: a slender music player with P and L on its screen">

# PhonL

**Your playlists are mixtapes.**

A pocket player with a real click wheel, playlists that go into a cassette deck, and a hi-fi stereo when you fill the screen.
All of YouTube's music behind it. Free, for Windows, Android and Mac.

**[⬇ Download the latest version](https://github.com/sidtharthj/PhonL/releases/latest)**

![Three PhonL players: a song, a mixtape in the deck, and a search](docs/device.png)

</div>

## Spin it

The wheel is the whole player. Turn it to scroll, change the volume or seek; press the middle to choose. It ticks under
your finger on a phone, follows your mouse on a computer, and every key you would expect works too.

On your desktop there is no window around it, just the player. Drag it anywhere, make it any size.

## Your playlists have two sides

<img align="right" width="300" src="docs/tape.gif" alt="A cassette goes into the deck, plays, and is turned over">

There are no ordinary playlists here. There are mixtapes: put on as many songs as you like, over side A and side B, and
give each one a name, a note and a color.

Press play and the cassette slides into the deck, the door shuts, and the reels start to turn. They really do fill and
empty as the side plays. When side A is over, the tape turns itself over and side B begins.

- **Swap sides** at any moment, or **rewind** to the first song
- **Shuffle** it, or let it go round and round
- **Bring your playlists along** from YouTube, Spotify or a file, see below
- **Share a mixtape** as a code that a friend can paste into theirs

<br clear="right">

## Bring your playlists along

**Mixtapes > Bring in a playlist** turns what you already have into a mixtape:

- a **YouTube link** to any public or unlisted playlist
- the file you get from **Google Takeout** or from Spotify's **Download your data**, just as it is
- a **CSV, M3U or text file** from anywhere else, or a list of songs you type or paste

PhonL looks for each song on YouTube, takes the version with the right artist and length, and asks you about the ones it is
not sure of. It does so calmly, so that YouTube keeps answering: a long list takes a while. Listen to something meanwhile, or
close the app and go on tomorrow.

## The same on every device

Sign in with Google once on your computer and once on your phone, and both have the same mixtapes, likes and settings from
then on. Add a song on one while the other is offline: both changes count. It all stays in your own Google account, in a
folder that belongs to PhonL alone.

*The sync needs a build with its owner's own keys, which are free: see [Keys](docs/KEYS.md).*

## Fill the screen. Now it is a stereo.

![PhonL as a stereo with a tape in the deck](docs/stereo.png)

One key turns the pocket player into a full hi-fi, without missing a beat of the song. A tuning dial that follows the
music and can be dragged, heavy knobs for volume and lists, a key for every page, and what plays next always in view.

![The stereo with a list of liked songs](docs/stereo_song.png)

## Find anything

Start typing and the top songs appear as you go. Or paste a YouTube link. A whole playlist behind it
can be kept as a mixtape.

## Six colors

![Field blue, Putty, Tomato, Night, Tuxedo and Sailor](docs/colors.png)

**Field blue, Putty, Tomato, Night, Tuxedo** and **Sailor**. The player, the wheel, the screen and every cover change along,
and the covers are redrawn dot by dot to match.

## And everything else you want from a player

| | |
|---|---|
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
| **Private** | No tracking and no adverts of its own. Your library stays on your devices, and in your own Google account if you sync |

## Get it

| | |
|---|---|
| **Windows** | [Download](https://github.com/sidtharthj/PhonL/releases/latest) the `setup.exe` and open it. If Windows asks: **More info > Run anyway** |
| **Android** | [Download](https://github.com/sidtharthj/PhonL/releases/latest) the `.apk` on your phone and open it |
| **Mac** | [Download](https://github.com/sidtharthj/PhonL/releases/latest) the `.dmg`, drag the app to Applications, and allow it once under **System Settings > Privacy & Security** |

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
- [Keys](docs/KEYS.md): how a build gets its sync, and can read playlists from YouTube and Spotify
- `docs/`: [product idea](docs/PRODUCT.md), [design](docs/DESIGN.md), [current state](docs/SUMMARY.md)
- `packaging/`: the Windows installer script and the pictures on this page
- [SECURITY.md](SECURITY.md): what the app protects, and how to report a problem

PhonL was called SoundLounge up to version 2.4. The original Python and React version is in the git history up to commit `3ab709c`.

</details>

PhonL is not connected with YouTube, Google or Spotify.

Made with AI assistance.
