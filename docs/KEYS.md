# Keys for your own playlists

PhonL can read the playlists in your YouTube and Spotify accounts, and search with Google's official interface. For that it
needs keys that only the owner of a Google and a Spotify account can make. Without them everything else works, and the
sign-in rows are not shown. Google's are free; Spotify wants you to have Premium. Neither gives anybody access to your account: you still sign in yourself, on
Google's or Spotify's own page, each time PhonL is opened.

## Google (YouTube)

1. Open [console.cloud.google.com](https://console.cloud.google.com), sign in, and make a new project. Name it `PhonL`.
2. Open **APIs & Services > Library**, look for **YouTube Data API v3** and press **Enable**.
3. Open **Google Auth Platform** (in some places it is called *OAuth consent screen*) and press **Get started**.
   App name `PhonL`, your e-mail twice, audience **External**.
4. Under **Audience**, leave it on **Testing**. Under **Test users**, add your own e-mail address, and those of friends who
   should be able to sign in. Everybody else is turned away.
5. Under **Clients**, press **Create client** and choose the type **TVs and Limited Input devices**.
6. Copy the **Client ID** and the **Client secret**.

Google allows 100 searches a day for the whole project. Reading playlists that are on YouTube already needs none of them.

## Spotify

Spotify gives keys to accounts with Premium, for up to five people.

1. Open [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard), sign in and press **Create app**. Name `PhonL`.
2. Add both redirect addresses, exactly like this:
   - `http://127.0.0.1:8934/callback`
   - `phonl://spotify-callback`
3. Tick **Web API** and save.
4. Copy the **Client ID**. The secret is not needed.

## Using them

Make a file `app/keys.json`. Git ignores it. Leave out what you do not have.

```json
{
  "GOOGLE_CLIENT_ID": "...apps.googleusercontent.com",
  "GOOGLE_CLIENT_SECRET": "...",
  "SPOTIFY_CLIENT_ID": "..."
}
```

Then add `--dart-define-from-file=keys.json` to `flutter run` or `flutter build`. For the Mac app that GitHub builds, put the
same three names under **Settings > Secrets and variables > Actions** of the repository.

A key in an app can be read by anybody who takes the app apart. That is expected for this kind of key: it says which app is
asking, and opens nothing by itself. Somebody could use up its 100 searches of the day, though.
