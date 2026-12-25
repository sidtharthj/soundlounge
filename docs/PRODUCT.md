# SoundLounge Pocket

A pocket music player for Android, Windows and macOS. Personal, free, no ads, no accounts required.

## Idea
Other clients are streaming apps with every feature. This is a *device*: one screen, one wheel, and
mixtapes that run out of tape. Everything can be done with the wheel; touch, mouse and keyboard also work.

## What makes it different
1. **The wheel is the interface.** Spin to scroll, seek or change volume; every detent ticks and buzzes.
2. **Playlists and mixtapes.** Playlists are ordinary and unlimited. A tape is 60 or 90 minutes, split into Side A and Side B. A song that does not fit does not go on.
   A tape has a name, a handwritten-style note and a label colour. Tapes are shared as a text code; no server.
3. **Dot-screen artwork.** Covers are reduced to the screen's own palette. Pressing the cover shows the real one.
4. **Local first.** Likes, tapes, history and downloads live on the device, with export/import to a file.

## Hard rules
- AUDIO ONLY for everything the app plays itself: the source layer refuses any stream whose type is not `audio/*`.
  The one exception is YouTube's own embedded player, whose picture has to be visible while it plays.
- Sources: Audius (default), Internet Archive, the user's own files, YouTube and Spotify.
- YouTube songs play only in YouTube's official IFrame player: visible, at least 200x200 real pixels, nothing over it,
  adverts untouched, paused whenever it is hidden, minimised or in the background. Never fetch, save or extract its audio.
  Never add client impersonation, PO tokens, copied cookies, user-agent changes or proxies to get past a check.
- Spotify is used only through its official API with the user's own client id and Premium account. Its songs stay in
  their own section, lists and queue, never mixed with other services. Covers are shown unaltered with a link back.
  Imported data is encrypted, refreshed, and deleted on disconnect. Never download or record it.
- Downloads exist for Audius (when the artist allows it) and the Internet Archive only.
- Always credit the artist and link the original page. Show the licence when there is one.
- Radio-style live streams are out of scope for the first version.
- Account tokens live only in the system's secure storage. No telemetry.
- Never add DRM circumvention.
- No Apple, Sony or Nintendo names, logos, sounds or copied artwork anywhere. The nod is in the feel only.
- Every failure (offline, blocked stream, unavailable song) shows a plain sentence and a way forward.
  Never a dead control: if a button exists, it works.
