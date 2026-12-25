/// Interfaces between layers. Implementations live in source/, data/ and audio/.
library;

import 'package:flutter/foundation.dart';

import 'models.dart';

/// Finds songs on YouTube. Throws [AppFailure] only.
abstract interface class MusicSource {
  Future<List<Track>> search(String query, {int limit = 25});

  /// Whether a pasted link belongs to this source. Asks nobody.
  bool ownsLink(Uri uri);

  /// Accepts a song or playlist link; badLink otherwise.
  Future<({String title, List<Track> tracks})> openLink(String link);

  /// Tracks similar to [seed], without [seed] itself.
  Future<List<Track>> related(Track seed);

  void close();
}

/// On-device library. Notifies on every change; getters are synchronous.
abstract interface class Library implements Listenable {
  List<Track> get liked; // newest first
  bool isLiked(String trackId);
  Future<void> toggleLike(Track t);

  List<Track> get recent; // newest first, unique, at most 200
  Future<void> addRecent(Track t);

  List<Playlist> get playlists; // newest first
  Playlist? playlist(String id);
  Future<Playlist> createPlaylist(String title, {List<Track> tracks = const []});

  /// Replaces title and songs of the playlist with the same id.
  Future<void> savePlaylist(Playlist p);
  Future<void> deletePlaylist(String id);

  /// Adds to the end. Returns false and changes nothing when the song is already there.
  Future<bool> addToPlaylist(String id, Track t);

  List<Mixtape> get mixtapes; // newest first
  Mixtape? mixtape(String id);
  Future<Mixtape> createMixtape({required String title, int minutes = 60, int labelColor = 0, String note = ''});

  /// Rejects a tape whose side is longer than the tape with [FailureKind.storage].
  Future<void> saveMixtape(Mixtape m);
  Future<void> deleteMixtape(String id);

  /// Returns false and changes nothing when the track does not fit on that side.
  Future<bool> addToMixtape(String id, TapeSide side, Track t);

  /// Compact text code holding the whole tape, and its reverse (saves as a new tape).
  String shareCode(Mixtape m);
  Future<Mixtape> importShareCode(String code);

  /// The user's own audio files, referenced in place and never modified or deleted.
  List<Track> get files;
  Future<int> addFiles(List<String> paths); // returns how many were added
  Future<void> removeFile(String trackId); // forgets the entry only

  /// The path of one of [files], when it is still there.
  String? localPath(String trackId);

  /// Settings: 'searches' (String), 'skin' (int), 'click' (bool), 'haptics' (bool), 'pixelArt' (bool), 'tapeSound' (bool), 'volume' (double),
  /// 'level_' and the name of a SoundPart (int), 'updateLook' (bool), 'updateTold' (String).
  T setting<T extends Object>(String key, T fallback);
  Future<void> setSetting(String key, Object value);

  /// Likes, recent, playlists, tapes and settings as JSON. Audio files are not included.
  String exportBackup();

  /// Merges; never deletes existing items. Validates everything before writing anything. Returns how
  /// many songs were left out because they come from a service this app no longer has.
  Future<int> importBackup(String json);
}

enum PlayerStatus { idle, loading, playing, paused, failed }

enum LoopMode { off, all, one }

@immutable
class PlayerSnapshot {
  const PlayerSnapshot({
    this.queue = const [],
    this.index = -1,
    this.status = PlayerStatus.idle,
    this.loop = LoopMode.off,
    this.shuffle = false,
    this.volume = 1,
    this.sourceLabel,
    this.failure,
    this.ended = false,
  });
  final List<Track> queue;
  final int index;
  final PlayerStatus status;
  final LoopMode loop;
  final bool shuffle;
  final double volume;

  /// Where the queue came from, for example a tape name and side.
  final String? sourceLabel;
  final AppFailure? failure;

  /// Stopped by itself after the last song.
  final bool ended;
  Track? get current => index >= 0 && index < queue.length ? queue[index] : null;
}

/// Playback: YouTube songs in YouTube's own player, the user's files directly.
/// A failed track sets status failed with a message; it must never skip in an endless loop.
abstract interface class Player {
  ValueListenable<PlayerSnapshot> get state;
  ValueListenable<Duration> get position;
  ValueListenable<Duration> get duration;

  Future<void> playAll(List<Track> tracks, {int start = 0, String? label});
  Future<void> addToQueue(Track t);
  Future<void> playNext(Track t);
  Future<void> removeAt(int index);
  Future<void> jumpTo(int index);
  Future<void> toggle();
  Future<void> next();

  /// Restarts the track when more than 3 seconds in, otherwise goes back one.
  Future<void> previous();
  Future<void> seek(Duration to);
  Future<void> setVolume(double v);
  Future<void> setLoop(LoopMode m);
  Future<void> setShuffle(bool on);

  /// Asked when the queue has ended and is about to start again. The first song waits for the answer, if there is one.
  set beforeRepeat(Future<void>? Function()? ask);

  /// Stops playback after the given time; null cancels.
  void setSleepTimer(Duration? d);
  ValueListenable<Duration?> get sleepRemaining;

  Future<void> retry();
  Future<void> dispose();
}
