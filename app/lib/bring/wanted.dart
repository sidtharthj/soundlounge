/// Playlists on their way in from somewhere else: what was read of them, before their songs are found on YouTube.
library;

import '../core/models.dart';

/// A song as another place names it.
class WantedSong {
  const WantedSong({this.title = '', this.artist = '', this.duration = Duration.zero, this.videoId, this.track});

  /// Empty when only [videoId] is known.
  final String title, artist;

  /// Zero when it is not known.
  final Duration duration;

  /// The YouTube video it is, when the playlist came from YouTube.
  final String? videoId;

  /// Everything about it is known already, so nothing needs to be looked for.
  final Track? track;

  /// For the screen: 'Title, Artist', or what little there is.
  String get words => title.isEmpty ? 'youtu.be/${videoId ?? ''}' : [title, if (artist.isNotEmpty) artist].join(', ');
}

class WantedList {
  const WantedList({required this.title, required this.songs, this.leftOut = 0});
  final String title;
  final List<WantedSong> songs;

  /// Entries that are no songs, or no longer there: podcasts, files of the user, deleted videos.
  final int leftOut;
}

/// A playlist in an account, before its songs are asked for.
class AccountList {
  const AccountList({required this.id, required this.title, this.count});
  final String id, title;

  /// Null when the service does not say.
  final int? count;
}

/// YouTube's official search. It has a number of searches a day, and does not mind many of them in a row.
abstract interface class SongLookup {
  /// Whether it can be used now: somebody is signed in, and there are searches left.
  bool get canLook;
  Future<List<Track>> look(String words);

  /// The videos that are there, among at most 50.
  Future<Map<String, Track>> videos(Set<String> ids);
}

/// What the user has to do to sign in.
class SignInTask {
  const SignInTask({required this.page, this.code});
  final Uri page;

  /// To be typed on [page]. Null when the page opens by itself and brings the user back.
  final String? code;
}

/// Reads the user's own playlists from an account, once. Nothing about the account is kept: the sign-in is in memory
/// only and is gone when [forget] is called or the app closes. Throws [AppFailure] only.
abstract interface class ListAccount {
  /// 'YouTube' or 'Spotify'.
  String get service;
  bool get signedIn;

  /// Completes with true once the user has agreed, and with false when they refused or [cancel] was called.
  /// [show] is told what to do meanwhile.
  Future<bool> signIn(void Function(SignInTask task) show);
  void cancel();

  /// Playlists the user made, and their liked songs as the first when the service has them.
  Future<List<AccountList>> lists();

  /// [progress] hears how many of the songs are here.
  Future<WantedList> songs(AccountList list, {void Function(int done)? progress});

  /// Ends the sign-in, at the service as well where that is possible. Never throws.
  Future<void> forget();
  void close();
}
