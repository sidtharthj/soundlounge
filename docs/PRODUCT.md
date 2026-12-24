# SoundLounge Pocket

A pocket music player for Android, Windows and macOS. Personal, free, no ads, no accounts required.

## Idea
Other clients are streaming apps with every feature. This is a *device*: one screen, one wheel, and
mixtapes that run out of tape. Everything can be done with the wheel; touch, mouse and keyboard also work.

## What makes it different
1. **The wheel is the interface.** Spin to scroll, seek or change volume; every detent ticks and buzzes.
2. **Mixtapes.** A tape is 60 or 90 minutes, split into Side A and Side B. A song that does not fit does not go on.
   A tape has a name, a handwritten-style note and a label colour. Tapes are shared as a text code; no server.
3. **Dot-screen artwork.** Covers are reduced to the screen's own palette. Pressing the cover shows the real one.
4. **Local first.** Likes, tapes, history and downloads live on the device, with export/import to a file.

## Hard rules
- AUDIO ONLY. Never request, decode, render, save or offer video or muxed streams. The source layer must refuse
  any stream whose mime type is not `audio/*`. No code path or setting may show video.
- Sources: Audius (default), Internet Archive, the user's own files, and YouTube (off until switched on in settings).
- YouTube uses youtube_explode_dart exactly as published, with its default client. When YouTube answers with a
  sign-in, bot or 403 check, report `needsVerification` / `blocked` and stop. Never add client impersonation,
  PO tokens, visitor-id or client rotation, cookies, proxies or automatic retries to get past a check.
- Always credit the artist and link the original page. Show the licence when there is one.
- Radio-style live streams are out of scope for the first version.
- No Google login, cookies or account tokens in the app. No telemetry.
- Never add DRM circumvention.
- No Apple, Sony or Nintendo names, logos, sounds or copied artwork anywhere. The nod is in the feel only.
- Every failure (offline, blocked stream, unavailable song) shows a plain sentence and a way forward.
  Never a dead control: if a button exists, it works.
