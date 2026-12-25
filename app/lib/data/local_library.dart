import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/contracts.dart';
import '../core/models.dart';
import 'codec.dart';
import 'downloads.dart';
import 'file_tags.dart';
import 'json_store.dart';
import 'share_code.dart';
import 'tape_rules.dart';

export 'downloads.dart' show TrackDownloadRule;

/// The on-device library.
///
/// A change is visible and announced at once; the returned future completes when it is on disk and
/// throws an [AppFailure] ([FailureKind.storage]) if it could not be written. The change then stays
/// in memory and goes out with the next save or [flush].
class LocalLibrary extends ChangeNotifier implements Library {
  LocalLibrary._(this._dir, SourceRegistry sources, Duration stallTimeout) {
    bool list(Object? x) => x is List;
    Object tracks(List<Track> l) => [for (final t in l) t.toJson()];
    _likedStore = JsonStore(_dir, 'liked', () => tracks(_liked), isValid: list);
    _recentStore = JsonStore(_dir, 'recent', () => tracks(_recent), isValid: list);
    _filesStore = JsonStore(_dir, 'files', () => tracks(_files), isValid: list);
    _playlistsStore =
        JsonStore(_dir, 'playlists', () => [for (final l in _playlists) playlistToJson(l)], isValid: list);
    _tapesStore = JsonStore(_dir, 'mixtapes', () => [for (final m in _tapes) tapeToJson(m)], isValid: list);
    _settingsStore = JsonStore(_dir, 'settings', () => _settings, isValid: (x) => x is Map);
    _downloadsStore = JsonStore(_dir, 'downloads', () => _downloads.toJson(), isValid: list);
    _downloads = DownloadQueue(
      dir: Directory(p.join(_dir.path, 'audio')),
      sources: sources,
      save: _downloadsStore.save,
      changed: _notify,
      progressed: _notifySoon,
      stallTimeout: stallTimeout,
    );
  }

  static const maxRecent = 200;
  static const _notifyEvery = Duration(milliseconds: 200);
  static const _maxBackup = 50 * 1024 * 1024;

  final Directory _dir;
  late final JsonStore _likedStore, _recentStore, _filesStore, _playlistsStore, _tapesStore, _settingsStore, _downloadsStore;
  late final DownloadQueue _downloads;
  List<JsonStore> get _stores =>
      [_likedStore, _recentStore, _filesStore, _playlistsStore, _tapesStore, _settingsStore, _downloadsStore];

  // Lists are replaced, never changed in place, so callers can hold on to what a getter returned.
  List<Track> _liked = const [];
  Set<String> _likedIds = const {};
  List<Track> _recent = const [];
  List<Track> _files = const [];
  List<Playlist> _playlists = const [];
  List<Mixtape> _tapes = const [];
  Map<String, Object> _settings = {};

  Timer? _notifyTimer;
  final _sinceProgress = Stopwatch()..start();
  bool _closed = false;

  /// Opens the library in [dir] and carries on with downloads that were waiting. Damaged files are
  /// set aside and never stop the app from starting. Throws [AppFailure] only when [dir] itself
  /// cannot be used.
  static Future<LocalLibrary> open({
    required Directory dir,
    required SourceRegistry sources,
    @visibleForTesting Duration stallTimeout = const Duration(seconds: 30),
  }) async {
    final library = LocalLibrary._(dir.absolute, sources, stallTimeout);
    try {
      await dir.create(recursive: true);
      await library._load();
    } on FileSystemException catch (e) {
      throw AppFailure(FailureKind.storage, 'The music library on this device could not be opened.', e);
    }
    library._downloads.pump();
    return library;
  }

  Future<void> _load() async {
    _setLiked(await _loadList(_likedStore, storedTrack));
    _recent = await _loadList(_recentStore, storedTrack);
    _files = await _loadList(_filesStore, storedTrack);
    _playlists = await _loadList(_playlistsStore, (x) => playlistFromJson(x, storedTrack));
    _tapes = await _loadList(_tapesStore, (x) => tapeFromJson(x, storedTrack));

    final settings = await _settingsStore.load();
    for (final e in (settings.items as Map? ?? const {}).entries) {
      if (_isSetting(e.value)) _settings[e.key as String] = e.value as Object;
    }
    if (settings.items != null && !settings.clean) _settingsStore.save().ignore();

    final downloads = await _downloadsStore.load();
    final complete = await _downloads.restore(downloads.items as List? ?? const [], clean: downloads.clean);
    await _repair(_downloadsStore, downloads, complete);
  }

  /// One bad entry costs that entry, not the list.
  Future<List<T>> _loadList<T>(JsonStore store, T Function(Object?) parse) async {
    final doc = await store.load();
    final out = <T>[];
    var complete = true;
    for (final item in doc.items as List? ?? const []) {
      try {
        out.add(parse(item));
      } catch (_) {
        complete = false;
      }
    }
    await _repair(store, doc, complete);
    return List.unmodifiable(out);
  }

  /// Writes the document again after a fallback or after dropping entries, keeping the original.
  Future<void> _repair(JsonStore store, LoadedDocument doc, bool complete) async {
    if (doc.items == null || doc.clean && complete) return;
    if (doc.clean) await store.setAside(store.main, copy: true);
    store.save().ignore();
  }

  void _notify() {
    if (_closed) return;
    _notifyTimer?.cancel();
    _notifyTimer = null;
    notifyListeners();
  }

  /// For download progress: at most about five times a second, and the last value always arrives.
  void _notifySoon() {
    if (_closed || _notifyTimer != null) return;
    final wait = _notifyEvery - _sinceProgress.elapsed;
    void fire() {
      _sinceProgress.reset();
      _notify();
    }

    if (wait <= Duration.zero) return fire();
    _notifyTimer = Timer(wait, fire);
  }

  /// Waits until every change is on disk.
  Future<void> flush() => Future.wait(_stores.map((s) => s.flush()));

  /// Stops downloads (they resume on the next start), saves everything and disposes the notifier.
  /// The library cannot be used afterwards.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _notifyTimer?.cancel();
    await _downloads.close();
    try {
      await flush();
    } finally {
      dispose();
    }
  }

  /// Spotify's data may not be kept here for good, and its songs may not share a list with others.
  static void _refuseSpotify(Iterable<Track> tracks) {
    if (tracks.any((t) => t.source == 'spotify')) {
      throw const AppFailure(FailureKind.storage,
          'Spotify songs cannot be kept in your own lists. They stay in the Spotify section.');
    }
  }

  // Likes and history

  @override
  List<Track> get liked => _liked;

  @override
  bool isLiked(String trackId) => _likedIds.contains(trackId);

  void _setLiked(List<Track> tracks) {
    _liked = List.unmodifiable(tracks);
    _likedIds = {for (final t in tracks) t.id};
  }

  @override
  Future<void> toggleLike(Track t) async {
    if (!isLiked(t.id)) _refuseSpotify([t]);
    _setLiked(isLiked(t.id) ? [..._liked.where((x) => x != t)] : [t, ..._liked]);
    _notify();
    await _likedStore.save();
  }

  @override
  List<Track> get recent => _recent;

  @override
  Future<void> addRecent(Track t) async {
    _refuseSpotify([t]);
    _recent = List.unmodifiable([t, ..._recent.where((x) => x != t)].take(maxRecent));
    _notify();
    await _recentStore.save();
  }

  // Playlists

  @override
  List<Playlist> get playlists => _playlists;

  @override
  Playlist? playlist(String id) => _playlists.where((l) => l.id == id).firstOrNull;

  @override
  Future<Playlist> createPlaylist(String title, {List<Track> tracks = const []}) async {
    _refuseSpotify(tracks);
    final list = _tidy(Playlist(id: _newId(), title: title, createdAt: DateTime.now(), tracks: tracks));
    _playlists = _byAge([list, ..._playlists], (l) => (l.id, l.createdAt));
    _notify();
    await _playlistsStore.save();
    return list;
  }

  /// A song that is in there twice is kept once, at its first place.
  @override
  Future<void> savePlaylist(Playlist p) async {
    _refuseSpotify(p.tracks);
    final at = _playlists.indexWhere((l) => l.id == p.id);
    if (at < 0) throw _noPlaylist;
    _playlists = List.unmodifiable([..._playlists]..[at] = _tidy(p));
    _notify();
    await _playlistsStore.save();
  }

  @override
  Future<void> deletePlaylist(String id) async {
    if (playlist(id) == null) return;
    _playlists = List.unmodifiable(_playlists.where((l) => l.id != id));
    _notify();
    await _playlistsStore.save();
  }

  @override
  Future<bool> addToPlaylist(String id, Track t) async {
    _refuseSpotify([t]);
    final list = playlist(id) ?? (throw _noPlaylist);
    if (list.tracks.contains(t)) return false;
    await savePlaylist(list.copyWith(tracks: [...list.tracks, t]));
    return true;
  }

  static const _noPlaylist = AppFailure(FailureKind.storage, 'That playlist no longer exists.');

  static Playlist _tidy(Playlist l) {
    final title = cleanText(l.title).trim();
    return l.copyWith(title: title.isEmpty ? 'Untitled playlist' : title, tracks: List.unmodifiable({...l.tracks}));
  }

  // Mixtapes

  @override
  List<Mixtape> get mixtapes => _tapes;

  @override
  Mixtape? mixtape(String id) => _tapes.where((m) => m.id == id).firstOrNull;

  @override
  Future<Mixtape> createMixtape(
      {required String title, int minutes = 60, int labelColor = 0, String note = ''}) async {
    final tape = Mixtape(
      id: _newId(),
      createdAt: DateTime.now(),
      title: title.trim().isEmpty ? 'Untitled tape' : title.trim(),
      minutes: minutes,
      labelColor: labelColor,
      note: note,
    );
    await saveMixtape(tape);
    return tape;
  }

  /// Adds the tape or replaces the one with the same id. Besides the side length it refuses the same
  /// song twice on a side and songs of unknown length, with [FailureKind.storage] and a sentence.
  @override
  Future<void> saveMixtape(Mixtape m) async {
    final problem = whyNotATape(m);
    if (problem != null) throw AppFailure(FailureKind.storage, problem);
    final own = m.copyWith(sideA: List.unmodifiable(m.sideA), sideB: List.unmodifiable(m.sideB));
    final at = _tapes.indexWhere((x) => x.id == m.id);
    _tapes = at < 0 ? _byAge([own, ..._tapes], _tapeAge) : List.unmodifiable([..._tapes]..[at] = own);
    _notify();
    await _tapesStore.save();
  }

  @override
  Future<void> deleteMixtape(String id) async {
    if (mixtape(id) == null) return;
    _tapes = List.unmodifiable(_tapes.where((m) => m.id != id));
    _notify();
    await _tapesStore.save();
  }

  /// Also returns false when the song is already on that side, its length is unknown or the tape is
  /// gone; [whyNotOnTape] gives the sentence to show.
  @override
  Future<bool> addToMixtape(String id, TapeSide side, Track t) async {
    if (whyNotOnTape(id, side, t) != null) return false;
    final m = mixtape(id)!;
    final tracks = [...m.side(side), t];
    await saveMixtape(side == TapeSide.a ? m.copyWith(sideA: tracks) : m.copyWith(sideB: tracks));
    return true;
  }

  /// Why [addToMixtape] would return false, as one plain sentence, or null when the song can go on.
  String? whyNotOnTape(String id, TapeSide side, Track t) {
    final m = mixtape(id);
    return m == null ? 'That tape no longer exists.' : whyNotOnSide(m, side, t);
  }

  /// `file:` tracks exist only on this device and are left out of the code.
  @override
  String shareCode(Mixtape m) => encodeShareCode(m);

  @override
  Future<Mixtape> importShareCode(String code) async {
    final tape = decodeShareCode(code, id: _newId(), createdAt: DateTime.now());
    await saveMixtape(tape);
    return tape;
  }

  static String _newId() {
    final random = Random.secure();
    return [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  }

  /// Newest first; equal times keep their order.
  static List<T> _byAge<T>(List<T> items, (String, DateTime) Function(T) of) {
    final order = {for (final (i, x) in items.indexed) of(x).$1: i};
    return List.unmodifiable([...items]..sort((a, b) {
        final ((idA, madeA), (idB, madeB)) = (of(a), of(b));
        final age = madeB.compareTo(madeA);
        return age != 0 ? age : order[idA]! - order[idB]!;
      }));
  }

  static (String, DateTime) _tapeAge(Mixtape m) => (m.id, m.createdAt);

  // The user's own files. They are only ever opened for reading.

  @override
  List<Track> get files => _files;

  /// Skips files that are missing, already listed, not one of [audioExtensions], or saved by this app.
  ///
  /// Most files do not state their length, so [Track.duration] is zero until the player has opened
  /// the file and reported it through [updateFileDuration]. Until then it cannot go on a tape.
  @override
  Future<int> addFiles(List<String> paths) async {
    final added = <Track>[];
    final known = {for (final t in _files) t.id};
    for (final raw in paths) {
      final path = p.normalize(p.absolute(raw));
      if (!audioExtensions.contains(p.extension(path).toLowerCase())) continue;
      if (p.isWithin(_downloads.dir.path, path)) continue;
      final id = 'file:${sha1.convert(utf8.encode(Platform.isWindows ? path.toLowerCase() : path))}';
      if (known.contains(id)) continue;
      try {
        final file = File(path);
        if (!await file.exists()) continue;
        final tags = await readFileTags(file);
        added.add(Track(
            id: id, title: tags.title, artist: tags.artist, album: tags.album, duration: tags.duration, link: path));
        known.add(id);
      } on FileSystemException {
        continue; // not readable, so not added
      }
    }
    // Another call may have added the same files while the tags were read.
    final listed = {for (final t in _files) t.id};
    added.removeWhere((t) => listed.contains(t.id));
    if (added.isEmpty) return 0;
    _files = List.unmodifiable([..._files, ...added]);
    _notify();
    await _filesStore.save();
    return added.length;
  }

  /// For the player: call this once it knows how long a `file:` track really is. Updates the track
  /// wherever it is stored. A tape keeps the old length if the new one would no longer fit.
  Future<void> updateFileDuration(String trackId, Duration duration) async {
    if (!trackId.startsWith('file:') || duration <= Duration.zero) return;
    final stores = <JsonStore>{};
    List<Track> update(List<Track> list, JsonStore store) {
      if (!list.any((t) => t.id == trackId && t.duration != duration)) return list;
      stores.add(store);
      return List.unmodifiable([
        for (final t in list)
          t.id != trackId
              ? t
              : Track(
                  id: t.id, title: t.title, artist: t.artist, duration: duration, //
                  album: t.album, artUrl: t.artUrl, link: t.link, license: t.license),
      ]);
    }

    _files = update(_files, _filesStore);
    _setLiked(update(_liked, _likedStore));
    _recent = update(_recent, _recentStore);
    _playlists = List.unmodifiable(_playlists.map((l) => l.copyWith(tracks: update(l.tracks, _playlistsStore))));
    _tapes = List.unmodifiable(_tapes.map((m) {
      final changed = m.copyWith(sideA: update(m.sideA, _tapesStore), sideB: update(m.sideB, _tapesStore));
      return whyNotATape(changed) == null ? changed : m;
    }));
    if (stores.isEmpty) return;
    _notify();
    await Future.wait(stores.map((s) => s.save()));
  }

  /// Folder next to the library with copies of picked files, for systems where the original path
  /// does not last. These copies belong to the app.
  static const importedFolder = 'imported';

  /// Likes, playlists and tapes keep their entry, which plays again once the same file is added back.
  /// Only a copy made by this app is deleted, never the user's own file.
  @override
  Future<void> removeFile(String trackId) async {
    final path = _files.where((t) => t.id == trackId).firstOrNull?.link;
    if (path == null) return;
    _files = List.unmodifiable(_files.where((t) => t.id != trackId));
    _notify();
    await _filesStore.save();
    if (p.isWithin(p.join(p.dirname(_dir.path), importedFolder), path)) {
      try {
        await File(path).delete();
      } on FileSystemException {
        // In use or already gone. It is only a leftover copy.
      }
    }
  }

  // Downloads

  @override
  List<Track> get downloaded => _downloads.downloaded;

  @override
  DownloadState download(String trackId) => _downloads.state(trackId);

  /// For `file:` tracks, the user's own file, as long as it is listed in [files] and still there.
  @override
  String? localPath(String trackId) {
    if (!trackId.startsWith('file:')) return _downloads.path(trackId);
    final path = _files.where((t) => t.id == trackId).firstOrNull?.link;
    return path != null && File(path).existsSync() ? path : null;
  }

  /// Completes when the track is in the queue; follow it with [download]. Some sources are asked about
  /// the track first, which can take a moment. Throws [AppFailure] when a copy is not allowed or the
  /// source cannot be reached.
  @override
  Future<void> startDownload(Track t) => _downloads.start(t);

  @override
  Future<void> removeDownload(String trackId) => _downloads.remove(trackId);

  @override
  int get downloadedBytes => _downloads.bytes;

  // Settings

  static bool _isSetting(Object? v) => v is bool || v is String || v is int || v is double && v.isFinite;

  @override
  T setting<T extends Object>(String key, T fallback) {
    final v = _settings[key];
    if (v is T) return v;
    if (v is int && fallback is double) return v.toDouble() as T;
    return fallback;
  }

  /// Takes a bool, int, finite double or String.
  @override
  Future<void> setSetting(String key, Object value) async {
    if (!_isSetting(value)) {
      throw AppFailure(FailureKind.storage, 'That setting could not be saved.', '$key: ${value.runtimeType}');
    }
    if (_settings[key] == value) return;
    _settings = {..._settings, key: value};
    _notify();
    await _settingsStore.save();
  }

  // Backup

  @override
  String exportBackup() => jsonEncode({
        'app': 'soundlounge',
        'version': JsonStore.schemaVersion,
        'liked': [for (final t in _liked) t.toJson()],
        'recent': [for (final t in _recent) t.toJson()],
        'playlists': [for (final l in _playlists) playlistToJson(l)],
        'mixtapes': [for (final m in _tapes) tapeToJson(m)],
        'settings': _settings,
      });

  /// What is already here wins: playlists and tapes with the same id and settings that were set stay as they are,
  /// and imported likes and history go after the existing ones. Importing twice changes nothing.
  @override
  Future<void> importBackup(String json) async {
    const notABackup = 'This file is not a SoundLounge backup, or it is damaged. Nothing was changed.';
    if (json.length > _maxBackup) {
      throw const AppFailure(FailureKind.badLink, 'This file is too large to be a backup. Nothing was changed.');
    }
    final List<Track> liked, recent;
    final List<Playlist> playlists;
    final List<Mixtape> tapes;
    final Map<String, Object> settings;
    try {
      final j = jsonDecode(json) as Map;
      if (j['app'] != 'soundlounge') throw const FormatException('not a backup');
      if ((j['version'] as int) > JsonStore.schemaVersion) {
        throw const AppFailure(
            FailureKind.badLink, 'This backup was made by a newer version of the app. Update the app and try again.');
      }
      liked = [for (final t in j['liked'] as List) foreignTrack(t)];
      recent = [for (final t in j['recent'] as List) foreignTrack(t)];
      // Backups made before there were playlists do not have this part.
      playlists = [
        for (final l in j['playlists'] as List? ?? const []) _tidy(playlistFromJson(l, foreignTrack)),
      ];
      if (playlists.any((l) => l.id.isEmpty)) throw const FormatException('playlist without id');
      tapes = [for (final m in j['mixtapes'] as List) tapeFromJson(m, foreignTrack)];
      for (final m in tapes) {
        final problem = whyNotATape(m);
        if (problem != null) throw FormatException(problem);
      }
      settings = (j['settings'] as Map).cast<String, Object>().map(MapEntry.new);
      if (!settings.values.every(_isSetting)) throw const FormatException('bad setting');
    } on AppFailure {
      rethrow;
    } catch (e) {
      throw AppFailure(FailureKind.badLink, notABackup, e);
    }

    _setLiked({..._liked, ...liked}.toList());
    _recent = List.unmodifiable({..._recent, ...recent}.take(maxRecent));
    _tapes = _byAge({
      for (final m in tapes) m.id: m,
      for (final m in _tapes) m.id: m,
    }.values.toList(), _tapeAge);
    _playlists = _byAge({
      for (final l in playlists) l.id: l,
      for (final l in _playlists) l.id: l,
    }.values.toList(), (l) => (l.id, l.createdAt));
    _settings = {...settings, ..._settings};
    _notify();
    await Future.wait([_likedStore, _recentStore, _playlistsStore, _tapesStore, _settingsStore].map((s) => s.save()));
  }
}
