# Security

## Reporting a problem

Please use **Report a vulnerability** under this repository's Security tab. It opens a private report that only
the maintainer can read. Do not put the details in a public issue. Only the latest version gets fixes.

**SoundLounge 1.0 to 1.2 are not safe to run any more.** They were another program, which other devices in the same network
can reach. A newer version does not remove them: uninstall "Sound Lounge" in Windows' settings. That can also delete the music
it downloaded, so copy `%LOCALAPPDATA%\SoundLounge\downloads` first if you want to keep it.

## What the app protects

- **Your Google account.** You sign in on Google's own page. PhonL never sees the password, and it does
  not read or send the cookies. They stay in the app's own browser data on this device, and Android leaves them
  out of backups and moves to a new phone. Signing out deletes them, and says so when it could not.
- **Your playlists.** In builds that have [keys](docs/KEYS.md) for it, you can sign in to have your YouTube or Spotify playlists
  read. You do that in your own browser. PhonL may only read them, keeps the sign-in in memory and never on disk, and
  forgets it when it closes; signing out also ends it at Google. Playlist files are read on the device and sent nowhere;
  to find a song, its title and artist are searched for on YouTube.
- **Your files.** The app only reads the songs you add. Backups and mixtape codes do not contain where they are.
- **What others send you.** Mixtape codes, backups and playlist files are checked for size and content. The app rebuilds the
  addresses in them from the video's id, so they cannot send you, or the app, anywhere else. A backup sets only looks,
  sounds and past searches. A file that calls itself a song but does not begin like one is not opened.
- **The connection.** HTTPS only, except for the page on your own computer that Spotify's sign-in comes back to. The app itself talks to YouTube, to GitHub to ask for a newer version, which can be turned off,
  and to Google's or Spotify's interface only after you sign in to read your playlists. It has no usage statistics or adverts of its own. YouTube's player sees what Google's player sees on any website.

- **Updates.** The app only takes a new version from this repository's releases, over HTTPS, and only when the file
  has the length and the SHA-256 that GitHub gives for it, looked at again right before it is installed. Nothing is installed until you press the button. Android
  also insists on the same signing key. Whoever can publish releases here can reach every copy that is updated.

## What it does not protect

- Anybody who can use your account on the computer can read the app's library and its browser data. Neither is
  encrypted beyond what the system does.
- YouTube's player shows YouTube's adverts and follows Google's privacy policy. An advert you click opens in
  your own browser.
- Your own songs are read by the system's decoders, or by mpv on Windows. A prepared file could abuse a mistake
  in them, so add files from people you trust. The mpv in the Windows version is from 2023, the newest that its
  package has, so PhonL keeps every kind of file from it except the kinds of songs it knows.
- The Windows and Mac downloads are not signed, so the system warns about them and cannot tell a changed copy
  from the real one. Only download them from this repository's releases.

## Signing the Android app

The releases so far are signed with the debug key of the computer that built them. To make a key of its own,
run this and keep the file and its password somewhere safe, outside the repository:

    keytool -genkeypair -v -keystore phonl.jks -alias phonl -keyalg RSA -keysize 4096 -validity 10000

Then create `app/android/key.properties`, which Git ignores. Use forward slashes in the path:

    storeFile=C:/safe/place/phonl.jks
    storePassword=...
    keyAlias=phonl
    keyPassword=...

Android only updates an app that was signed with the same key. Whoever has an older version must save a backup,
remove the app and install the new one.
