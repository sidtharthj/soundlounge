/// Interfaces between layers. Implementations live in source/, data/ and audio/.
library;

import 'package:flutter/foundation.dart';

import 'models.dart';

/// Finds music and resolves audio-only streams. Throws [AppFailure] only.
abstract interface class MusicSource {
  /// Prefix used in track ids: 'audius', 'archive', 'youtube', 'file'.
  String get key;

  /// Shown in the source picker, for example 'Audius'.
  String get name;

  /// False when the source's terms or the platform rule out keeping a copy.
  bool get canDownload;

  Future<List<Track>> search(String query, {int limit = 25});

  /// Accepts a track, album or playlist link belonging to this source; badLink otherwise.
  Future<({String title, List<Track> tracks})> openLink(String link);

  /// Tracks similar to [seed], without [seed] itself.
  Future<List<Track>> related(Track seed);

  Future<AudioStreamRef> resolveAudio(String trackId);

  /// Audio bytes for [start, end) of a resolved stream.
  Stream<List<int>> readAudio(AudioStreamRef ref, {int start = 0, int? end});

  void close();
}

/// Routes by track id prefix. Search goes to one source, chosen by the user.
abstract interface class SourceRegistry {
  List<MusicSource> get all;
  MusicSource of(String trackId);
  MusicSource? forLink(String link);
}

enum DownloadStatus { none, queued, running, done, failed }

class DownloadState {
  const DownloadState(this.status, [this.progress = 0, this.error]);
  final DownloadStatus status;

  /// 0..1
  final double progress;
  final String? error;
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
  /// Spotify songs are refused with [FailureKind.storage]; they live in the Spotify section.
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

  List<Track> get downloaded; // newest first
  DownloadState download(String trackId);
  String? localPath(String trackId); // only when complete and present on disk
  Future<void> startDownload(Track t);

  /// Cancels if running, deletes the file if done.
  Future<void> removeDownload(String trackId);
  int get downloadedBytes;

  /// Settings: 'youtube' (bool), 'searches' (String), 'skin' (int), 'click' (bool), 'haptics' (bool), 'pixelArt' (bool), 'volume' (double),
  /// 'source' (String, last used search source).
  T setting<T extends Object>(String key, T fallback);
  Future<void> setSetting(String key, Object value);

  /// Likes, recent, playlists, tapes and settings as JSON. Audio files are not included.
  String exportBackup();

  /// Merges; never deletes existing items. Validates everything before writing anything.
  Future<void> importBackup(String json);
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
  Track? get current => index >= 0 && index < queue.length ? queue[index] : null;
}

/// Playback. Plays the local file when there is one, otherwise streams.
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

  /// Stops playback after the given time; null cancels.
  void setSleepTimer(Duration? d);
  ValueListenable<Duration?> get sleepRemaining;

  Future<void> retry();
  Future<void> dispose();
}
