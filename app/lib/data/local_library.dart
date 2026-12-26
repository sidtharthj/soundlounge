import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/contracts.dart';
import '../core/models.dart';
import '../sync/shared_state.dart';
import 'codec.dart';
import 'file_tags.dart';
import 'json_store.dart';
import 'share_code.dart';
import 'tape_rules.dart';

/// The on-device library.
///
/// A change is visible and announced at once; the returned future completes when it is on disk and
/// throws an [AppFailure] ([FailureKind.storage]) if it could not be written. The change then stays
/// in memory and goes out with the next save or [flush].
///
/// Earlier versions also had playlists, in a document of their own. [open] turns them into mixtapes.
class LocalLibrary extends ChangeNotifier implements Library {
  LocalLibrary._(this._dir) {
    bool list(Object? x) => x is List;
    Object tracks(List<Track> l) => [for (final t in l) t.toJson()];
    _likedStore = JsonStore(_dir, 'liked', () => tracks(_liked), isValid: list);
    _recentStore = JsonStore(_dir, 'recent', () => tracks(_recent), isValid: list);
    _filesStore = JsonStore(_dir, 'files', () => tracks(_files), isValid: list);
    _tapesStore = JsonStore(_dir, 'mixtapes', () => [for (final m in _tapes) tapeToJson(m)], isValid: list);
    _settingsStore = JsonStore(_dir, 'settings', () => _settings, isValid: (x) => x is Map);
    _bringingStore = JsonStore(_dir, 'bringing', () => _bringing ?? const <String, Object?>{}, isValid: (x) => x is Map);
    _playlistsStore = JsonStore(_dir, 'playlists', () => const <Object>[], isValid: list); // only ever read
  }

  static const maxRecent = 200;

  /// 2 since mixtapes have no length. Versions before that would call such a backup damaged, and now say that it is newer.
  static const backupVersion = 2;
  static const _maxBackup = 50 * 1024 * 1024, _maxBackupSongs = 100000, _maxBackupTapes = 5000;

  final Directory _dir;
  late final JsonStore _likedStore, _recentStore, _filesStore, _tapesStore, _settingsStore, _bringingStore, _playlistsStore;
  List<JsonStore> get _stores => [_likedStore, _recentStore, _filesStore, _tapesStore, _settingsStore, _bringingStore];

  // Lists are replaced, never changed in place, so callers can hold on to what a getter returned.
  List<Track> _liked = const [];
  Set<String> _likedIds = const {};
  List<Track> _recent = const [];
  List<Track> _files = const [];
  List<Mixtape> _tapes = const [];
  Map<String, Object> _settings = {};
  Map<String, Object?>? _bringing;

  bool _closed = false;

  /// The playlists are among [_tapes], but their document is still in its place.
  bool _playlistsWait = false;

  /// Songs left out of what was just read, because earlier versions had more services.
  int _leftOut = 0;

  /// Opens the library in [dir]. Damaged files are set aside and never stop the app from starting. Throws [AppFailure] only when [dir] itself
  /// cannot be used.
  static Future<LocalLibrary> open({required Directory dir}) async {
    final library = LocalLibrary._(dir.absolute);
    try {
      await dir.create(recursive: true);
      await library._load();
    } on FileSystemException catch (e) {
      throw AppFailure(FailureKind.storage, 'The music library on this device could not be opened.', e);
    }
    return library;
  }

  Track? _known(Track t) {
    if (t.isKnown) return t;
    _leftOut++;
    return null;
  }

  Future<void> _load() async {
    Track? track(Object? x) => _known(storedTrack(x));
    await _loadList(_likedStore, track, _setLiked);
    await _loadList(_recentStore, track, (l) => _recent = l);
    await _loadList(_filesStore, track, (l) => _files = l);
    await _loadList(_tapesStore, (x) => tapeFromJson(x, track), (l) => _tapes = l);
    await _movePlaylists();

    final half = (await _bringingStore.load()).items as Map?;
    _bringing = half == null || half.isEmpty ? null : half.cast<String, Object?>();

    final settings = await _settingsStore.load();
    for (final e in (settings.items as Map? ?? const {}).entries) {
      if (_isSetting(e.value)) _settings[e.key as String] = e.value as Object;
    }
    if (_switchesToLevels(_settings) || settings.items != null && !settings.clean) _settingsStore.save().ignore();
  }

  /// One bad entry costs that entry, not the list. The file as it was is kept beside the new one.
  /// Hands the list to [keep] first, because the repair writes what the library holds by then.
  Future<void> _loadList<T extends Object>(
      JsonStore store, T? Function(Object?) parse, void Function(List<T>) keep) async {
    final doc = await store.load();
    final out = <T>[];
    var complete = true;
    _leftOut = 0;
    for (final item in doc.items as List? ?? const []) {
      try {
        if (parse(item) case final x?) out.add(x);
      } catch (_) {
        complete = false;
      }
    }
    if (!complete) store.lost = true;
    keep(List.unmodifiable(out));
    await _repair(store, doc, complete && _leftOut == 0);
  }

  /// Writes the document again after a fallback or after dropping entries, keeping the original.
  Future<void> _repair(JsonStore store, LoadedDocument doc, bool complete) async {
    if (doc.items == null || doc.clean && complete) return;
    if (doc.clean) await store.setAside(store.main, copy: true);
    store.save().ignore();
  }

  /// Turns the playlists of earlier versions into mixtapes. Their document stays in its place until those are on
  /// disk, so a crash or a full disk only means that this is done again. It is kept under another name, which
  /// also keeps whatever could not be read, and a mixtape deleted later does not come back from it.
  Future<void> _movePlaylists() async {
    final doc = await _playlistsStore.load();
    if (doc.items == null) return;
    Track? track(Object? x) {
      try {
        return _known(storedTrack(x));
      } catch (_) {
        return null; // costs this song, not the whole list
      }
    }

    final lists = <Mixtape>[];
    for (final (i, item) in (doc.items as List).indexed) {
      try {
        lists.add(tapeFromPlaylist(item, track, i));
      } catch (_) {
        continue;
      }
    }
    final before = _tapes.length;
    _addTapes(lists);
    _playlistsWait = true;
    try {
      _tapes.length > before ? await _saveTapes() : await _retirePlaylists();
    } on AppFailure {
      // The next save that works finishes this, or the next start does it again.
    }
  }

  Future<void> _saveTapes() async {
    await _tapesStore.save();
    await _retirePlaylists();
  }

  /// Only after [_tapes] has been saved.
  Future<void> _retirePlaylists() async {
    if (!_playlistsWait) return;
    _playlistsWait = false;
    if (!await _playlistsStore.retire()) _playlistsWait = true;
  }

  void _notify() {
    if (_closed) return;
    notifyListeners();
  }

  /// Waits until every change is on disk.
  Future<void> flush() async {
    await Future.wait(_stores.map((s) => s.flush()));
    await _retirePlaylists();
  }

  /// Saves everything and disposes the notifier.
  /// The library cannot be used afterwards.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await flush();
    } finally {
      dispose();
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
    _setLiked(isLiked(t.id) ? [..._liked.where((x) => x != t)] : [t, ..._liked]);
    _notify();
    await _likedStore.save();
  }

  @override
  List<Track> get recent => _recent;

  @override
  Future<void> addRecent(Track t) async {
    _recent = List.unmodifiable([t, ..._recent.where((x) => x != t)].take(maxRecent));
    _notify();
    await _recentStore.save();
  }

  // Mixtapes

  @override
  List<Mixtape> get mixtapes => _tapes;

  @override
  Mixtape? mixtape(String id) => _tapes.where((m) => m.id == id).firstOrNull;

  @override
  Future<Mixtape> createMixtape(
      {required String title, int labelColor = 0, String note = '', List<Track> songs = const []}) async {
    final (:a, :b) = Mixtape.halves(songs);
    final tape = Mixtape(
      id: _newId(),
      createdAt: DateTime.now(),
      title: tapeTitle(title),
      labelColor: labelColor,
      note: note,
      sideA: a,
      sideB: b,
    );
    await saveMixtape(tape);
    return tape;
  }

  /// Refuses what breaks the rules of [whyNotATape] with [FailureKind.storage] and that sentence.
  @override
  Future<void> saveMixtape(Mixtape m) async {
    final problem = whyNotATape(m);
    if (problem != null) throw AppFailure(FailureKind.storage, problem);
    final own = m.copyWith(sideA: List.unmodifiable(m.sideA), sideB: List.unmodifiable(m.sideB));
    final at = _tapes.indexWhere((x) => x.id == m.id);
    _tapes = at < 0 ? _byAge([own, ..._tapes]) : List.unmodifiable([..._tapes]..[at] = own);
    _notify();
    await _saveTapes();
  }

  @override
  Future<void> deleteMixtape(String id) async {
    if (mixtape(id) == null) return;
    _tapes = List.unmodifiable(_tapes.where((m) => m.id != id));
    _notify();
    await _saveTapes();
  }

  /// Also returns false when the mixtape is gone.
  @override
  Future<bool> addToMixtape(String id, TapeSide side, Track t) async {
    final m = mixtape(id);
    if (m == null || whyNotOnSide(m, side, t) != null) return false;
    await saveMixtape(m.withSide(side, [...m.side(side), t]));
    return true;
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
  static List<Mixtape> _byAge(List<Mixtape> tapes) {
    final order = {for (final (i, m) in tapes.indexed) m.id: i};
    return List.unmodifiable([...tapes]..sort((a, b) {
        final age = b.createdAt.compareTo(a.createdAt);
        return age != 0 ? age : order[a.id]! - order[b.id]!;
      }));
  }

  /// Without those whose id is already here.
  void _addTapes(Iterable<Mixtape> more) {
    final ids = {for (final m in _tapes) m.id};
    _tapes = _byAge([..._tapes, for (final m in more) if (ids.add(m.id)) m]);
  }

  // The user's own files. They are only ever opened for reading.

  @override
  List<Track> get files => _files;

  /// Skips files that are missing, already listed, or not one of [audioExtensions].
  ///
  /// Most files do not state their length, so [Track.duration] is zero until the player has opened
  /// the file and reported it through [updateFileDuration].
  @override
  Future<int> addFiles(List<String> paths) async {
    final added = <Track>[];
    final known = {for (final t in _files) t.id};
    for (final raw in paths) {
      final path = p.normalize(p.absolute(raw));
      if (!audioExtensions.contains(p.extension(path).toLowerCase())) continue;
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

  /// For the player: call this once it knows how long a song really is. Updates the track wherever it is stored.
  /// The length of a YouTube song is only filled in where it was not known.
  Future<void> updateFileDuration(String trackId, Duration duration) async {
    if (duration <= Duration.zero) return;
    final isFile = trackId.startsWith('file:');
    bool wrong(Track t) => t.id == trackId && (isFile ? t.duration != duration : t.duration == Duration.zero);
    final stores = <JsonStore>{};
    List<Track> update(List<Track> list, JsonStore store) {
      if (!list.any(wrong)) return list;
      stores.add(store);
      return List.unmodifiable([
        for (final t in list)
          !wrong(t)
              ? t
              : Track(
                  id: t.id, title: t.title, artist: t.artist, duration: duration, //
                  album: t.album, artUrl: t.artUrl, link: t.link, license: t.license),
      ]);
    }

    _files = update(_files, _filesStore);
    _setLiked(update(_liked, _likedStore));
    _recent = update(_recent, _recentStore);
    _tapes = List.unmodifiable(
        _tapes.map((m) => m.copyWith(sideA: update(m.sideA, _tapesStore), sideB: update(m.sideB, _tapesStore))));
    if (stores.isEmpty) return;
    _notify();
    await Future.wait(stores.map((s) => s.save()));
  }

  /// Folder next to the library with copies of picked files, for systems where the original path
  /// does not last. These copies belong to the app.
  static const importedFolder = 'imported';

  /// Likes and mixtapes keep their entry, which plays again once the same file is added back.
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

  /// Only files listed in [files] count, never a path that came with a backup or from another device. The same song
  /// has another path and so another id there, and is known by its name and length.
  @override
  String? localPath(String trackId) {
    Track? file = _files.where((t) => t.id == trackId).firstOrNull;
    if (file == null) {
      final far = [..._liked, ..._recent, for (final m in _tapes) ...m.songs].where((t) => t.id == trackId).firstOrNull;
      if (far != null) file = _files.where((t) => _sameSong(t, far)).firstOrNull;
    }
    final path = file?.link;
    return path != null && File(path).existsSync() ? path : null;
  }

  static bool _sameSong(Track a, Track b) =>
      a.title.toLowerCase() == b.title.toLowerCase() &&
      a.artist.toLowerCase() == b.artist.toLowerCase() &&
      (a.duration == Duration.zero ||
          b.duration == Duration.zero ||
          (a.duration - b.duration).abs() < const Duration(seconds: 3));

  // Shared with the user's other devices

  /// These are the same everywhere. How loud the sounds are, and what only some devices have, is shared among phones
  /// and among computers: a phone is quiet at first and buzzes instead.
  static const _everywhere = {'skin', 'pixelArt', 'searches'};
  static final _kind = Platform.isAndroid ? 'phone.' : 'computer.';
  static String? _sharedName(String key) {
    if (_everywhere.contains(key)) return key;
    return key.startsWith('level_') || key == 'haptics' ? '$_kind$key' : null;
  }

  static String? _ownName(String shared) {
    final key = shared.startsWith(_kind) ? shared.substring(_kind.length) : shared;
    return _sharedName(key) == shared ? key : null;
  }

  /// Whether something is missing that the user did not remove, which must not look like that to other devices.
  bool lostSince(SharedState then) =>
      _likedStore.lost && then.hasLiked || _tapesStore.lost && then.hasTapes;

  SharedView get shared => SharedView(
        liked: _liked,
        recent: _recent,
        tapes: _tapes,
        settings: {for (final e in _settings.entries) ?_sharedName(e.key): e.value},
      );

  /// Makes the library what the devices have agreed on. Visible at once; completes when it is on disk.
  Future<void> takeShared(SharedView v) async {
    // Said aloud: whoever asks takes it for done otherwise.
    if (_closed) throw const AppFailure(FailureKind.storage, 'The library is closed.');
    // What is known here stays, above all where the user's own files are.
    final here = <String, Track>{
      for (final m in _tapes) for (final t in m.songs) t.id: t,
      for (final t in [..._recent, ..._liked, ..._files]) t.id: t,
    };
    Track own(Track t) {
      final mine = here[t.id];
      if (mine == null) return t;
      return mine.duration > Duration.zero || t.duration == Duration.zero
          ? mine
          : Track.fromJson({...mine.toJson(), 'ms': t.duration.inMilliseconds});
    }

    List<Track> all(List<Track> l) => [...l.map(own)];
    Object text(List<Track> l) => [...l.map(trackToJson)];
    final saves = <JsonStore>{};
    void change(Object before, Object after, JsonStore store, void Function() act) {
      if (jsonEncode(before) == jsonEncode(after)) return;
      act();
      saves.add(store);
    }

    final liked = all(v.liked), recent = all(v.recent);
    final tapes = _byAge([
      for (final m in v.tapes)
        if (whyNotATape(m) == null)
          m.copyWith(sideA: List.unmodifiable(all(m.sideA)), sideB: List.unmodifiable(all(m.sideB))),
    ]);
    final settings = {..._settings, for (final e in v.settings.entries) ?_ownName(e.key): e.value};
    change(text(_liked), text(liked), _likedStore, () => _setLiked(liked));
    change(text(_recent), text(recent), _recentStore, () => _recent = List.unmodifiable(recent));
    change([..._tapes.map(tapeToJson)], [...tapes.map(tapeToJson)], _tapesStore, () => _tapes = tapes);
    change(_settings, settings, _settingsStore, () => _settings = settings);
    for (final s in [_likedStore, _tapesStore]) {
      s.lost = false;
    }
    if (saves.isEmpty) return;
    _notify();
    await Future.wait(saves.map((s) => s == _tapesStore ? _saveTapes() : s.save()));
  }

  // Settings

  /// Up to 2.5.0 the sounds had two switches besides their levels. What was off is a level of 0 now, and what was
  /// on is on where it would be off at first, as on phones. Tells whether there was a switch.
  static bool _switchesToLevels(Map<String, Object> settings) {
    final presses = settings.remove('click'), tape = settings.remove('tapeSound');
    for (final part in const ['wheel', 'press', 'volume', 'scroll', 'key']) {
      if (presses == false) settings['level_$part'] = 0;
      if (presses == true) settings.putIfAbsent('level_$part', () => 6);
    }
    if (tape == false) settings['level_tape'] = 0;
    return presses != null || tape != null;
  }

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

  @override
  Map<String, Object?>? get bringing => _bringing;

  @override
  Future<void> keepBringing(Map<String, Object?>? list) async {
    if (list == null && _bringing == null) return;
    _bringing = list;
    await _bringingStore.save();
  }

  // Backup

  /// Settings about this device only: its account, window and tray, and the queue it was playing.
  static bool _staysHere(String key) => const ['account.', 'window', 'tray', 'player', 'update'].any(key.startsWith);

  /// All that a backup may set. It can come from anybody, so it must not reach, say, the search for newer versions.
  static bool _comesAlong(String key) =>
      key.startsWith('level_') ||
      const ['skin', 'haptics', 'pixelArt', 'volume', 'onTop', 'searches', 'click', 'tapeSound'].contains(key);

  @override
  String exportBackup() => jsonEncode({
        'app': 'soundlounge', // the app's earlier name, which every version looks for
        'version': backupVersion,
        'liked': [..._liked.map(trackToBackup)],
        'recent': [..._recent.map(trackToBackup)],
        'mixtapes': [for (final m in _tapes) tapeToJson(m, trackToBackup)],
        'settings': {
          for (final e in _settings.entries)
            if (!_staysHere(e.key)) e.key: e.value,
        },
      });

  static const _tooLarge =
      AppFailure(FailureKind.badLink, 'This file is too large to be a backup. Nothing was changed.');

  /// What is already here wins: mixtapes with the same id and settings that were set stay as they are, and
  /// imported likes and history go after the existing ones. Importing twice changes nothing.
  @override
  Future<int> importBackup(String json) async {
    const notABackup = 'This file is not a PhonL backup, or it is damaged. Nothing was changed.';
    if (json.length > _maxBackup) {
      throw _tooLarge;
    }
    final List<Track> liked, recent;
    final List<Mixtape> tapes, lists;
    final Map<String, Object> settings;
    _leftOut = 0;
    var songs = 0;
    Track? track(Object? x) {
      if (++songs > _maxBackupSongs) throw _tooLarge;
      return _known(foreignTrack(x));
    }

    try {
      if (isDeep(json)) throw const FormatException('lists within lists');
      final j = jsonDecode(json) as Map;
      if (j['app'] != 'soundlounge') throw const FormatException('not a backup');
      if ((j['version'] as int) > backupVersion) {
        throw const AppFailure(
            FailureKind.badLink, 'This backup was made by a newer version of the app. Update the app and try again.');
      }
      liked = [for (final t in j['liked'] as List) ?track(t)];
      recent = [for (final t in j['recent'] as List) ?track(t)];
      final most = _maxBackupTapes - (j['playlists'] as List? ?? const []).length;
      if ((j['mixtapes'] as List).length > most) throw _tooLarge;
      tapes = [for (final m in j['mixtapes'] as List) tapeFromJson(m, track)];
      for (final m in tapes) {
        final problem = whyNotATape(m);
        if (problem != null) throw FormatException(problem);
      }
      // Only in backups of earlier versions, which had playlists.
      lists = [
        for (final (i, l) in (j['playlists'] as List? ?? const []).indexed) tapeFromPlaylist(l, track, i),
      ];
      // First without what belongs to one device: older backups hold a whole queue there.
      settings = (j['settings'] as Map).cast<String, Object>().map(MapEntry.new)..removeWhere((key, _) => _staysHere(key));
      if (settings.length > 100 || !settings.values.every(_isSetting) || '$settings'.length > 100000) {
        throw const FormatException('bad setting');
      }
      settings.removeWhere((key, _) => !_comesAlong(key));
      _switchesToLevels(settings);
    } on AppFailure {
      rethrow;
    } catch (e) {
      throw AppFailure(FailureKind.badLink, notABackup, e);
    }

    final leftOut = _leftOut;
    _setLiked({..._liked, ...liked}.toList());
    _recent = List.unmodifiable({..._recent, ...recent}.take(maxRecent));
    _addTapes([...tapes, ...lists]);
    _settings = {...settings, ..._settings};
    _notify();
    await Future.wait([_saveTapes(), ...[_likedStore, _recentStore, _settingsStore].map((s) => s.save())]);
    return leftOut;
  }
}
