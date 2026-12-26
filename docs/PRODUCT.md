# PhonL

A pocket music player for Android, Windows and macOS. Personal, free, no ads of its own. A YouTube account is optional.

## Idea
Other clients are streaming apps with every feature. This is a *device*: one screen, one wheel, and
playlists that are mixtapes. Everything can be done with the wheel; touch, mouse and keyboard also work.

## What makes it different
1. **The wheel is the interface.** Spin to scroll, seek or change volume; every detent ticks and buzzes.
2. **Mixtapes are the playlists.** There is no other kind. A mixtape is a playlist with two sides, as many as you like, as long as you like.
   Playlists from elsewhere come in as mixtapes, and are never changed where they are.
   Everything a playlist can do, it can: play through, shuffle, repeat, reorder, add from anywhere. The words on screen make that plain.
   It has a name, a handwritten-style note and a color. Playing one puts it in the deck, which turns it over after side A. Mixtapes are shared as a text code; no server.
3. **Dot-screen artwork.** Covers are reduced to the screen's own palette. Pressing the cover shows the real one.
4. **Local first.** Likes, mixtapes, history and own files live on the device, with export/import to a file.

## Hard rules
- AUDIO ONLY for everything the app plays itself: the source layer refuses any stream whose type is not `audio/*`.
  The one exception is YouTube's own embedded player, whose picture has to be visible while it plays.
- YouTube is the only online source. The user's own files are the only other thing it plays.
- YouTube songs play only in YouTube's official IFrame player: visible, at least 200x200 real pixels, nothing over it,
  adverts untouched, paused whenever it is hidden, minimised or in the background. Never fetch, save or extract its audio.
  Never add client impersonation, PO tokens, copied cookies, user-agent changes or proxies to get past a check.
- Nothing can be downloaded.
- Always credit the artist and link the original page.
- Radio-style live streams are out of scope for the first version.
- Signing in happens on Google's page. The app never sees or stores the password. No telemetry.
- Never add DRM circumvention.
- No Apple, Sony or Nintendo names, logos, sounds or copied artwork anywhere. The nod is in the feel only.
- Every failure (offline, blocked stream, unavailable song) shows a plain sentence and a way forward.
  Never a dead control: if a button exists, it works.
