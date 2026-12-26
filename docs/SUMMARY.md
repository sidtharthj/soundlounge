# PhonL: summary
Last updated: 26 Dec 2026. Version 2.7.0.

## Where things are
- The app is in `app/`. The app was called SoundLounge up to version 2.4. Version 1.x was another program, which stays in the git history up to `3ab709c`.
- Installers land in `packaging/out/` (not in git). The Mac app is built by GitHub: `.github/workflows/mac.yml`.
- Product idea and rules: `docs/PRODUCT.md`. Design: `docs/DESIGN.md`.

## New in 2.7
- **Google sync** (`lib/sync/`, page in `lib/screens/sync.dart`), in builds with keys: mixtapes, likes, recent songs, past searches and
  settings are the same on every device that is signed in. Volume, queue, window and the YouTube sign-in stay on each device;
  sound levels are shared among phones and among computers.
- Each device writes one file of its own into the app's hidden folder in the user's Drive and reads those of the others, because Drive
  cannot refuse a write that would overwrite somebody else's. `shared_state.dart` merges them: every like, song and mixtape carries the
  time it was last added or taken away, and the later one counts. Whatever order the files are read in, all devices end up the same.
- A device that joins, or whose library was damaged, only adds: what is missing there was never deleted by anybody.
- It syncs at the start, 8 seconds after a change, every 5 minutes, and before closing. Times of changes are noted at once, also offline.
- The sign-in is kept in `sync/pass` beside the library, on Windows locked to the Windows account (`pass_store.dart`).
- Signing out of the playlists no longer ends the sign-in at Google, as that would end the sync everywhere.
- **Windows plays files with its own build of mpv 0.42 and FFmpeg 9.1** instead of one from 2023: `packaging/decoder/`, `app/windows/mpv/`.
  Windows' own player was tried first and turned down: it showed wrong lengths and hung on a damaged file.
- On a Mac the player is told to be exact about lengths. Left to guess, it was off by almost two seconds in a minute of OGG.
- `app/tool/player_check.dart` now plays every kind of file, an odd name, a damaged file, and syncs two libraries over a pretend Google.
  GitHub runs it on a Mac with every push and on an Android emulator when asked (`android.yml`).
- The Mac run used to call itself a success although a check had failed: its test for that never stopped it. Now it does.

## New in 2.6
- **Bringing in playlists** (`lib/bring/`, pages in `lib/screens/bring.dart`), under Mixtapes. Files: Google Takeout, Spotify's data, CSV,
  M3U, text, also zipped (`list_files.dart`). Typed or pasted songs. The user's own playlists after a sign-in, in builds with keys.
- **Finding the songs** (`finder.dart`, `match.dart`). One after the other, and a doubtful one is shown as such. Without an account the app
  searches YouTube's site every 7 seconds: at one every 3 seconds YouTube asked for a robot check after five songs. Such a check is a
  refusal: the app stops, says so, and goes on only when the user says so. The list is kept in `bringing.json` until it is saved or dropped.
- **The official way** (`google_lists.dart`): signed in with Google, songs are searched with the YouTube Data API, 100 a day per project,
  and videos that are known by their id come 50 at a time. Google's sign-in for small devices: a code typed on Google's page.
- **Spotify** (`spotify_lists.dart`) only reads the user's own playlists. Its rules allow people to take their own playlists elsewhere.
- Neither sign-in is written to disk. The keys are not in the repository: `docs/KEYS.md`.
- YouTube's check for robots used to be reported as a missing connection. Now it is recognised and not followed.
- Playlist links bring up to 1000 songs, before 200. A YouTube song without a length gets it when it is played.

## New in 2.5
- **The app is called PhonL**, with a new logo (`app/assets/icon/make_icon.py`): a slender player with P and L on its screen.
  Some names stay on purpose, because the systems find the library or the app by them: `com.soundlounge.soundlounge` (Android and Mac),
  the setup's `AppId`, `SLP` in front of mixtape codes, and `soundlounge` inside backups.
- On Windows the library moves from `%APPDATA%\SoundLounge` to `%APPDATA%\PhonL` at the first start (`lib/data/app_folder.dart`), and the
  setup runs the old app's uninstaller, which leaves the library alone.
- **Mixtapes are the only playlists.** A `Mixtape` is a playlist with two sides and no limit on songs or minutes. When a side is over
  the deck turns the tape and the other side plays (`Player.onward`); repeat covers both sides. Shuffle is set once for the whole mixtape
  and mixes each side by itself: the songs of the two never mingle.
- **Playlists from before** become mixtapes at the first start, half of the songs on each side. `playlists.json` is kept beside the
  library under another name. Old backups and mixtape codes are still read. New codes are version 2, which 2.4 politely refuses,
  and so are new backups.
- A list rescued from its spare copy used to be written back empty, and was gone at the start after. Fixed, with tests.
- **Updates in the app** (`lib/update/`). It asks GitHub for the newest release after the start and once a day, says so once, and
  **Settings > Updates** fetches, checks and installs it. Windows: the setup waits for the app to close, replaces it and opens it again.
  Android: the system asks. Mac: the sandboxed app may not replace itself, so it opens the disk image and the user drags the app over.
  Only release builds look. Every release needs its three files, named as before, or that system finds no update.
- **Sounds** for the wheel, the knobs, the stereo's keys and presses (`app/assets/make_presses.py`), each with a level in
  **Settings > Sound volume**, where a level of 0 is off; there are no other switches. On at first on computers, off on
  phones. The loudest level is half of what the files hold (`SoundPart.loudness`). Windows plays several at once (`windows_voices.dart`).
- Putting a tape in and turning it over sound like a real deck: separate touches of plastic, measured from a recording and rebuilt.
- A tape fills its holder in every window size. In 2.4 it was drawn too small at most of them, and sat in a corner.
- The stereo's right-hand knob is called Scroll. Keys, knob names and MENU are printed in Righteous, with its letters set apart.

## New in 2.4
- **The cassette deck** (`lib/screens/deck.dart`, drawn by `deck_view.dart`). Playing a tape puts it in the deck: it slides in, the door
  shuts, the reels wind while it plays. Side swap and rewind are on Now playing, on the stereo beside the deck, and next to a video.
  With repeat on, the player waits while the tape rewinds.
- The deck's sounds are made by `app/assets/make_tape.py`; nothing is recorded. **Settings > Sound volume > Tape deck** sets them.
- YouTube's picture makes way for the deck while the tape is handled and once a side has ended. Nothing plays then.
- **Search while typing:** five songs, 0.45 s after the last letter. After YouTube refuses one, it waits until the user presses Enter.
- **Back** is in the title strip of every page and the last row of every list. Choosing something no longer leaves the page.
- Stereo: the station and the pages each have a screen of their own; picture and next songs share one.
- The tape's color covers the whole label. The themes Black and silver and Blue and white are now Tuxedo and Sailor.
- The smallest window is 250x336, so that the player starts within a quarter of a 1024x768 screen as well.
- Gradle 9.9.4, Android plugin 9.5.3, Kotlin 2.5.0, and newer steps for GitHub's build.

## New in 2.3
- **The stereo.** Filling the screen of a computer, the pocket player becomes a hi-fi receiver: tuning dial, two knobs, keys for
  every page, the queue in view, and the picture always top right. F11 or the middle window button switches; it always starts small.
- Two new colors, now called Tuxedo and Sailor. + and - change the volume.
- **Security round**, described in `SECURITY.md`: signing out is checked, backups hold no file paths, files that are really
  lists of addresses are refused, addresses in tapes and backups are rebuilt, tighter rules for the web view, Android, the
  installer, the Windows program itself and GitHub's build.

## New in 2.2
- YouTube is the only online source. Spotify, Audius, the Internet Archive and all downloading are gone.
- **YouTube account** on the home screen: sign in, sign out, or stay a guest.
- Android: the sign-in now reaches YouTube's player. Before, the system kept its cookies from it.
- Windows and Mac: the window opens within a quarter of the screen. The size 2.1 remembered is ignored once.
  The smallest size is 260x400, because YouTube's picture needs 200x200 pixels.
- In a small window the wheel gives up some room only while a YouTube picture shows; the title moves to the top line.
- Windows: signing in opens a browser window of its own, which shares its sign-in with the player. The user's normal
  browser cannot do that. On the Mac the page is in the app, whose window is larger meanwhile. On Android it fills the screen.
- A YouTube song that stopped because its picture was hidden goes on when the picture is back.
- Songs from removed services are left out of the library. The original files are kept beside it as `.corrupt-...`.

## How it fits together
- `lib/audio/device_player.dart` owns the queue. `routing_engine.dart` sends a song to the local engine or the YouTube player.
- `lib/youtube/`: the official IFrame player in a web view. It pauses when it is hidden or smaller than 200x200 pixels.
- `lib/stereo/`: the full-screen face. `lib/screens/device_app.dart` chooses between it and `lib/device/device_shell.dart`.
- `lib/desktop/`: window and tray. `lib/screens/account.dart`: signing in.

## Good to know about YouTube
- Songs play in YouTube's own small player. It has to stay visible, so they pause when the app is hidden or minimised.
- YouTube's adverts stay, unless the account signed in is free of them. Songs cannot be downloaded.
- Signing in happens on Google's page, on Windows in a browser window beside the app. PhonL never sees the password.
- The user's own files also play in the background, on Windows and Mac from the tray or menu bar.

## Decisions
- YouTube songs are never downloaded and their sound is never extracted.
- The user's own files stay, because they are no online source. They are the only thing that plays in the background.
- The Mac app keeps the system's sandbox.

## Open points
- YouTube sign-in: Google may refuse to sign in inside an app. The app then says so. Not tried with a real account.
- Windows: a web page inside the app was blank in a few of many starts. Signing in no longer depends on that; songs did not show it.
- Mac: the system may keep the sign-in from YouTube's player, which would then play as a guest.
- The sync and the two sign-ins for playlists were only tried against stand-ins. They need the owner's keys, see `docs/KEYS.md`.
- YouTube Music's private library songs and Watch later cannot be read through Google's interface.
- Widescreen videos have black bars in a small window: YouTube's player may not be less than 200 pixels high.
- The web version waits, as decided in December 2026.

## Checked
- 2.7.0: 777 automated tests pass, analyzer clean. An independent review of the sync found ten faults, three of which could have lost
  songs: closing during a round, a failed save, and dropping a song that was picked up. All are fixed, each of the three with a test.
- 2.7.0 on Windows, the real app: MP3, AAC, ALAC, FLAC, OGG, Opus and WAV play, know their length, seek and end; an odd file name; a damaged
  file says so; a mixtape with all its moves; two libraries in sync over a pretend Google; a playlist from a file; a YouTube song.
- 2.7.0, Mac, on GitHub's computer: the same songs, mixtape and sync, all with exact lengths. YouTube's song stays on loading there.
- 2.7.0, Android emulator, release build: the same, and a YouTube song, here and at GitHub. There the released APK also took the place of 2.6.0 and opened.
- The Windows setup and the APK of 2.7.0 were built from `fc6c69c`. What came after it changes only the Mac app and the checks.
- 2.6.0: 703 automated tests pass, analyzer clean. Two independent security reviews, of the app and of everything around it: nothing
  that lets others run programs, read files or take over an account. What they did find in the app is fixed: a prepared backup could
  break the Search page or turn off the search for updates, an old browser folder could keep a sign-in, and smaller things. None of
  the 130 packages has a known vulnerability (OSV), but mpv on Windows is from 2023, so only known kinds of songs get to it.
- 2.6.0 on Windows, the real app: files, a mixtape with all its moves, the sounds, a playlist from a file whose songs are found
  on YouTube, search, a YouTube song.
- 2.6.0, Android emulator, release build: update from 2.5.1 with the color kept; two typed songs are found, become a mixtape,
  play, and are there after a forced stop.
- 2.6.0, Mac, on GitHub's computer: the same as on Windows, but its YouTube song may not be played outside YouTube, so a song on a
  Mac is still to be heard. An update is fetched and its window opens.
- 2.5.1, Mac, on GitHub's computer: the app fetched 2.5.1 from inside itself and opened its window.
- 2.5.1: 574 automated tests pass, analyzer clean.
- 2.5.1 on Windows, the real app: files, a mixtape with all its moves, the sounds, search, a YouTube song. On GitHub's Mac the same,
  but its YouTube song stayed on loading.
- 2.5.0: 570 automated tests pass, analyzer clean.
- 2.5 on Windows, the real app: an old playlist becomes a mixtape with its songs; files play, pause and end; side B follows by
  itself; swapped, rewound and repeated by hand; the sounds; search; a YouTube song.
- 2.5, taking over from SoundLounge on Windows, with stand-ins for both programs: the old program, folder and shortcuts go, the
  choice of a desktop icon stays, installing again and uninstalling work.
- 2.5, Mac, on GitHub's computer: the same with files and a mixtape; the window and the stereo; an update is fetched and its window
  opens. YouTube's player answered there, but refused the song it was given, so a song on a Mac is still to be heard.
- 2.5, Android emulator, release build: update from 2.4 with a playlist, which is a mixtape afterwards and plays a YouTube song.
- 2.4: 448 automated tests pass, analyzer clean.
- 2.4 on Windows, the real app: files play, pause and end; a tape loads, is swapped, rewound by hand and by repeat; search; a YouTube
  song. About 250 MB of memory. The last small changes before the release were checked by the automated tests only.
- 2.4, Mac, on GitHub's computer: the same with files and a tape, and search. YouTube's player opened with the right song but stayed on
  loading there; whether that is the data centre or the app is not known.
- 2.4, Android emulator, release build: update from 2.3 with a tape kept, search while typing.
- 2.3: 410 automated tests pass, analyzer clean. An independent review found 11 faults; all are fixed.
- 2.3 on Windows, 1920x1080 at 125%, in the real window (debug build): filling the screen and back to the same place by key,
  button and system shortcut, minimised, hidden and closed while large. A YouTube song played on through six switches.
- 2.3 on Windows, release build: a YouTube song played on into the stereo and back, and the window returned to its place.
- 2.3, Android emulator, release build: update from 2.2 with the library kept, a YouTube song, an own file in the background,
  headset and media keys, and the notification's pause button.
- 2.2: 299 automated tests pass, analyzer clean. Tests of removed features went with them.
- 2.2 on Windows, 1920x1080 at 125%: starts at 261x408, remembers its place.
- 2.2, YouTube on Windows: all 20 well-known songs played at the starting size.
- 2.2, signing in on Windows: Google's window opens with the player's profile, and the app notices when nobody signed in.
- 2.2, Android emulator: update from 2.1 with the library kept, a YouTube song plays, and pauses on leaving the app.
- 2.1, not repeated since: YouTube pauses when minimised, and a song chosen while minimised does not start.
- 2.1, Windows, real window: start, smallest and wide shapes, see-through corners, dragging, resizing, minimising, closing to the tray, second start.
  Playing in the tray takes about 2% of one processor core and no graphics.
- 2.1, Android emulator, release build: update from 2.0.0 with the library kept, 40 s with the screen off, next with the screen off,
  YouTube (plays, docks, pauses on leaving), a new playlist after a forced stop. Screen off: about 2.5% of one core. Paused: nothing.
- 2.3, Mac, on GitHub's computer: builds, starts, fills the screen as the stereo and goes back to its place.
- 2.1, Mac, on GitHub's computer: builds for Intel and Apple Silicon, starts without a frame, menu bar and Dock icons show.

## Not checked
- 2.7.0: running the Windows setup over an older version, and whether a library is kept through Android's update; neither has changed.
- 2.7.0: the sync with the real Google. It needs the owner's key.
- 2.6.0: signing in to Google or Spotify for playlists, and the way back into the Android app from Spotify's page.
- 2.5.1 on Android: only its signature, version and contents were looked at.
- 2.3 on the Mac: the full screen's animation, switching during a song, and typing after coming back.
- A real phone, unplugging headphones, calls, vibration, battery use.
- Mac: a YouTube song playing to the end, how the music and the tape sounds are heard, dragging and resizing, menu bar icon, sign-in, own files.
- Windows: clicking through the tray menu, other display scalings, a second monitor.

## Before sharing beyond personal use
- The APK is signed with this computer's debug key. An update must be signed with the same key, so make a proper one first.
- The Windows installer is unsigned, so SmartScreen may warn. The Mac app is not notarised.
  Without warnings: Windows through the Microsoft Store as MSIX (Microsoft signs it), Mac with a paid Apple developer membership.
  Free signing for open source (SignPath) needs an open source licence here, and Windows still warns until the name is known.

## Building
- See the README. Every version becomes a GitHub release with the Windows setup, the APK and the Mac disk image.
- A build contains the path of its folder. For a release, build a clean copy (`git archive`) in a folder that names nobody, for
  example through a `subst` drive. Android then needs `kotlin.incremental=false` in the copy's `gradle.properties`.
- Memory was tight on the first computer: run one build or the emulator at a time.
- Gradle's download can time out when one of GitHub's servers is unreachable. Fetching the zip into its folder under
  `~/.gradle/wrapper/dists` with curl helps; Gradle checks it.
- The README's pictures: `flutter test test/stereo/store_shots_test.dart`, then `python packaging/pictures.py`.
- `app/tool/youtube_check.dart` plays 20 well-known songs silently to see whether YouTube's player still works.
