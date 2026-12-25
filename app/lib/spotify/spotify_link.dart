/// The user's Spotify account: signing in, their playlists and liked songs, and playing them.
library;

import 'package:flutter/foundation.dart';

import '../audio/engine.dart';
import '../core/models.dart';

/// The addresses to register for the user's own Spotify app, exactly as Spotify needs them.
const spotifyDesktopAddress = 'http://127.0.0.1:8934/callback';
const spotifyAndroidAddress = 'soundlounge://spotify-callback';

class SpotifyPlaylist {
  const SpotifyPlaylist({
    required this.id,
    required this.title,
    required this.owner,
    required this.shared,
    this.total = 0,
    this.skipped = 0,
    this.arrived = false,
  });
  final String id, title, owner;

  /// False for playlists the user only follows: Spotify keeps their songs to itself.
  final bool shared;

  /// Songs on Spotify, or once [arrived], songs here.
  final int total;
  final int skipped;

  /// The songs are on this device.
  final bool arrived;
  Uri get link => Uri.parse('https://open.spotify.com/playlist/$id');
}

class SpotifyDevice {
  const SpotifyDevice({required this.id, required this.name, required this.type, this.active = false});
  final String id, name;

  /// Spotify's word for it: Computer, Smartphone, Speaker and so on.
  final String type;
  final bool active;
}

class SpotifyProgress {
  const SpotifyProgress(this.what, {this.done = 0, this.total = 0, this.resting = false});

  /// What is being fetched, for example 'liked songs'.
  final String what;
  final int done, total;

  /// Spotify asked for a short break; the update carries on by itself.
  final bool resting;
}

abstract class SpotifyLink extends ChangeNotifier {
  /// Plays tracks whose source is 'spotify'.
  AudioEngine get engine;

  /// False until what was kept from last time has been read. When that failed, [trouble] says why
  /// and [refreshIfOld] tries again.
  bool get isReady;

  /// Identifies the user's own app at Spotify. Not a secret.
  String? get clientId;
  Future<void> setClientId(String id);

  bool get isLinked;
  String? get userName;
  bool get signingIn;

  /// Opens the browser and returns once the user is back, or has cancelled.
  Future<void> signIn();
  void cancelSignIn();

  /// Forgets the sign-in and deletes everything that came from Spotify.
  Future<void> disconnect();

  int get likedCount;
  int get recentCount;

  /// Podcasts, local files and withdrawn songs left out of the lists.
  int get skipped;
  List<SpotifyPlaylist> get playlists;
  Future<List<Track>> liked();
  Future<List<Track>> recent();
  Future<List<Track>> playlistSongs(String id);

  /// Changes whenever the songs of a list may have.
  int get version;

  /// The last time everything arrived.
  DateTime? get updatedAt;
  SpotifyProgress? get progress;

  /// Why the last update stopped early. [update] carries on where it was.
  AppFailure? get trouble;

  /// Never throws; see [trouble].
  Future<void> update();
  void stopUpdate();

  /// Fetches again when a day has passed, and deletes what has become too old to keep.
  Future<void> refreshIfOld();

  Future<List<Track>> search(String query);

  Future<List<SpotifyDevice>> devices();

  /// Null when Spotify's active device is used.
  SpotifyDevice? get device;
  Future<void> chooseDevice(SpotifyDevice? d);

  /// Opens the Spotify app at [page], or its web page when there is no app. Without a page, just the app.
  Future<bool> openInSpotify([Uri? page]);
}
