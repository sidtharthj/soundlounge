# Security

## Reporting a problem

Please use **Report a vulnerability** under this repository's Security tab. It opens a private report that only
the maintainer can read. Do not put the details in a public issue. Only the latest version gets fixes.

## What the app protects

- **Your Google account.** You sign in on Google's own page. SoundLounge never sees the password, and it does
  not read or send the cookies. They stay in the app's own browser data on this device, and Android leaves them
  out of backups and moves to a new phone. Signing out deletes them, and says so when it could not.
- **Your files.** The app only reads the songs you add. Backups and mixtape codes do not contain where they are.
- **What others send you.** Mixtape codes and backups are checked for size and content. The app rebuilds the
  addresses in them from the video's id, so they cannot send you, or the app, anywhere else. A file that calls
  itself a song but is a list of addresses is not opened.
- **The connection.** HTTPS only. The app itself talks to YouTube, and to GitHub to ask for a newer version, which can be
  turned off. It has no usage statistics or adverts of its own. YouTube's player sees what Google's player sees on any website.

- **Updates.** The app only takes a new version from this repository's releases, over HTTPS, and only when the file
  has the length and the SHA-256 that GitHub gives for it. Nothing is installed until you press the button. Android
  also insists on the same signing key. Whoever can publish releases here can reach every copy that is updated.

## What it does not protect

- Anybody who can use your account on the computer can read the app's library and its browser data. Neither is
  encrypted beyond what the system does.
- YouTube's player shows YouTube's adverts and follows Google's privacy policy. An advert you click opens in
  your own browser.
- Your own songs are read by the system's decoders, or by mpv on Windows. A prepared file could abuse a mistake
  in them, so add files from people you trust.
- The Windows and Mac downloads are not signed, so the system warns about them and cannot tell a changed copy
  from the real one. Only download them from this repository's releases.

## Signing the Android app

Without a key of its own, a release is signed with the debug key of the computer that built it. To make a key,
run this and keep the file and its password somewhere safe, outside the repository:

    keytool -genkeypair -v -keystore soundlounge.jks -alias soundlounge -keyalg RSA -keysize 4096 -validity 10000

Then create `app/android/key.properties`, which Git ignores. Use forward slashes in the path:

    storeFile=C:/safe/place/soundlounge.jks
    storePassword=...
    keyAlias=soundlounge
    keyPassword=...

Android only updates an app that was signed with the same key. Whoever has an older version must save a backup,
remove the app and install the new one.
