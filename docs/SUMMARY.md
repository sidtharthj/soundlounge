# SoundLounge Pocket: summary
Last updated: 25 Dec 2026. Version 2.2.0.

## Where things are
- The app is in `app/`. It replaced SoundLounge 1.x, which stays in the git history up to `3ab709c`.
- Installers land in `packaging/out/` (not in git). The Mac app is built by GitHub: `.github/workflows/mac.yml`.
- Product idea and rules: `docs/PRODUCT.md`. Design: `docs/DESIGN.md`.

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
- `lib/desktop/`: window and tray. `lib/screens/account.dart`: signing in.

## Decisions
- YouTube songs are never downloaded and their sound is never extracted.
- The user's own files stay, because they are no online source. They are the only thing that plays in the background.
- The Mac app keeps the system's sandbox.

## Open points
- YouTube sign-in: Google may refuse to sign in inside an app. The app then says so. Not tried with a real account.
- Windows: a web page inside the app was blank in a few of many starts. Signing in no longer depends on that; songs did not show it.
- Mac: the system may keep the sign-in from YouTube's player, which would then play as a guest.
- Signing in does not bring YouTube playlists or likes over. That needs Google's YouTube Data API and a Google Cloud project.
- Widescreen videos have black bars in a small window: YouTube's player may not be less than 200 pixels high.
- No sync between devices. It needs a Google Cloud project made by the owner. Until then: export and import a file.

## Checked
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
- 2.1, Mac, on GitHub's computer: builds for Intel and Apple Silicon, starts without a frame, menu bar and Dock icons show.

## Not checked
- 2.2 on the Mac. GitHub builds it once this is pushed.
- A real phone, unplugging headphones, calls, vibration, battery use.
- Mac: playing music, dragging and resizing, menu bar icon, sign-in, own files.
- Windows: clicking through the tray menu, other display scalings, a second monitor.

## Before sharing beyond personal use
- The APK is signed with this computer's debug key. An update must be signed with the same key, so make a proper one first.
- The Windows installer is unsigned, so SmartScreen may warn. The Mac app is not notarised.

## Building
- See the README. Memory was tight on the first computer: run one build or the emulator at a time.
- `app/tool/youtube_check.dart` plays 20 well-known songs silently to see whether YouTube's player still works.
