# SoundLounge Pocket: summary
Last updated: 25 Dec 2026. Version 2.1.0.

## Where things are
- The app is in `app/`. It replaced SoundLounge 1.x, which stays in the git history up to `3ab709c`.
- Installers land in `packaging/out/` (not in git). The Mac app is built by GitHub: `.github/workflows/mac.yml`.
- Product idea and rules: `docs/PRODUCT.md`. Design: `docs/DESIGN.md`.

## New in 2.1
- Playlists without limits, next to mixtapes. Included in the backup file.
- YouTube through YouTube's own player, on by default, with optional sign-in.
- Spotify: linking, import of liked songs, own playlists and recently played songs, search, and playback through Spotify Connect.
- Windows and Mac: no window frame. You see only the device; it can be resized from 220x390 up.
- Closing the window while music plays keeps it playing from the tray; closing it while paused quits.
- Fixed: a song whose download finished just as the app closed was deleted at the next start.

## How it fits together
- `lib/audio/device_player.dart` owns the queue. `routing_engine.dart` sends a song to the local engine, the YouTube player or Spotify.
- `lib/youtube/`: the official IFrame player in a web view. It pauses when it is hidden or smaller than 200x200 pixels.
- `lib/spotify/`: sign-in (PKCE), import, encrypted cache, playback. `lib/desktop/`: window and tray.
- `app/packages/flutter_secure_storage_windows` is a copy without its C++ part; its README says why.

## Decisions
- YouTube and Spotify songs are never downloaded and their sound is never extracted. Downloads come from Audius (if the artist allows it) and the Internet Archive.
- Spotify songs never share a list, queue, mixtape or backup with songs from elsewhere, and their covers are shown unaltered: Spotify's terms.
- Spotify needs a client ID made by each user, because an app without Spotify's approval may have only a few users.
- The Mac app keeps the system's sandbox.

## Open points
- Spotify has only been tested against a stand-in server, never with a real account.
- Spotify's terms restrict apps that also offer other services. Keeping it separate follows the rules we read, but Spotify may still see it differently and switch off a client ID.
- Spotify asks for its logo next to its content. The app says "From Spotify" in words; the logo has to come from Spotify's design page.
- If Spotify refuses a pause (offline, or too many requests), the app shows paused while the music goes on.
- Pressing play in Spotify itself while SoundLounge is paused is not noticed.
- Android may stop a Spotify queue from advancing while the app is in the background.
- YouTube sign-in: Google may refuse to sign in inside an app. The app then says so. Not tried with a real account.
- No sync between devices. It needs a Google Cloud project made by the owner. Until then: export and import a file.

## Checked
- 424 automated tests pass, analyzer clean. An independent review found 12 bugs; all are fixed.
- YouTube on Windows: 20 of 20 well-known songs played. It pauses when minimised, and a song chosen while minimised does not start.
- Windows, real window: start, smallest and wide shapes, see-through corners, dragging, resizing, minimising, closing to the tray, second start.
  Playing in the tray takes about 2% of one processor core and no graphics.
- Android emulator, release build: update from 2.0.0 with the library kept, 40 s with the screen off, next with the screen off,
  YouTube (plays, docks, pauses on leaving), a new playlist after a forced stop. Screen off: about 2.5% of one core. Paused: nothing.
- Mac, on GitHub's computer: builds for Intel and Apple Silicon, starts without a frame, menu bar and Dock icons show.

## Not checked
- A real phone, unplugging headphones, calls, vibration, battery use.
- Mac: playing music, dragging and resizing, menu bar icon, sign-in, own files.
- Windows: clicking through the tray menu, other display scalings, a second monitor.

## Before sharing beyond personal use
- The APK is signed with this computer's debug key. An update must be signed with the same key, so make a proper one first.
- The Windows installer is unsigned, so SmartScreen may warn. The Mac app is not notarised.

## Building
- See the README. Memory was tight on the first computer: run one build or the emulator at a time.
- `app/tool/youtube_check.dart` plays 20 well-known songs silently to see whether YouTube's player still works.
