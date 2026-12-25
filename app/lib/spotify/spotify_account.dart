/// The real [SpotifyLink]. Brings the user's lists over page by page and keeps them encrypted.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../core/models.dart';
import '../source/source_http.dart';
import 'doorway.dart';
import 'secrets.dart';
import 'spotify_api.dart';
import 'spotify_auth.dart';
import 'spotify_engine.dart';
import 'spotify_link.dart';
import 'vault.dart';

/// One update from start to finish. Stopping keeps what has arrived; [dead] keeps nothing.
class _Run {
  final _stop = Completer<void>();
  bool get stopped => _stop.isCompleted;
  bool dead = false;
  void stop() => stopped ? null : _stop.complete();
  Future<void> rest(Duration d) => Future.any([Future<void>.delayed(d), _stop.future]);
  void check() {
    if (stopped) throw const _Stopped();
  }
}

class _Stopped implements Exception {
  const _Stopped();
}

/// A playlist as remembered between updates.
class _Entry {
  _Entry(this.list, this.snapshot, {this.here});
  final SpotifyPlaylist list;

  /// Changes when the playlist does. [here] is the one whose songs are on this device.
  final String snapshot;
  final String? here;

  Map<String, Object?> toJson() => {
        'id': list.id, 'title': list.title, 'owner': list.owner, 'shared': list.shared, //
        'total': list.total, 'skipped': list.skipped, 'snapshot': snapshot, 'here': here,
      };
  factory _Entry.fromJson(Map<String, Object?> j) => _Entry(
        SpotifyPlaylist(
          id: j['id']! as String,
          title: j['title']! as String,
          owner: j['owner']! as String,
          shared: j['shared']! as bool,
          total: j['total']! as int,
          skipped: j['skipped']! as int,
          arrived: j['here'] != null,
        ),
        j['snapshot']! as String,
        here: j['here'] as String?,
      );

  _Entry _with({bool shared = true, int total = 0, int skipped = 0, String? here}) => _Entry(
        SpotifyPlaylist(
          id: list.id,
          title: list.title,
          owner: list.owner,
          shared: shared,
          total: total,
          skipped: skipped,
          arrived: here != null,
        ),
        snapshot,
        here: here,
      );
  _Entry closed() => _with(shared: false);
  _Entry lost() => _with(total: list.total);
  _Entry filled(int total, int skipped) => _with(total: total, skipped: skipped, here: snapshot);
}

typedef _Songs = ({List<Track> tracks, int skipped, int total, String head});

class SpotifyAccount extends SpotifyLink {
  SpotifyAccount({
    required Directory dir,
    Secrets secrets = const DeviceSecrets(),
    http.Client? client,
    Doorway Function()? doorway,
    Future<bool> Function(Uri)? launch,
    Uri? accounts,
    Uri? api,
    DateTime Function()? now,
    this.pace = const Duration(milliseconds: 100),
  })  : _vault = Vault(dir, secrets),
        _launch = launch ?? _launchOutside,
        _now = now ?? DateTime.now {
    final c = client ?? http.Client();
    _auth = SpotifyAuth(
      secrets: secrets,
      client: c,
      doorway: doorway ?? () => Platform.isAndroid ? AppLinkDoorway() : LoopbackDoorway(),
      openBrowser: _launch,
      accounts: accounts,
      now: now,
    )..onExpired = notifyListeners;
    _api = SpotifyApi(_auth, c, base: api, now: now);
    engine = SpotifyEngine(
      api: _api,
      openSpotify: openInSpotify,
      localType: Platform.isAndroid ? 'Smartphone' : 'Computer',
    );
  }

  static const refreshAfter = Duration(days: 1), dropAfter = Duration(days: 30);
  static const _index = 'index', _liked = 'liked', _recent = 'recent', _part = 'part';
  static String _list(String id) => 'list:$id';

  /// A pause between requests, so that a large library does not use up Spotify's patience.
  final Duration pace;
  final Vault _vault;
  final Future<bool> Function(Uri) _launch;
  final DateTime Function() _now;
  late final SpotifyAuth _auth;
  late final SpotifyApi _api;
  @override
  late final SpotifyEngine engine;

  static Future<bool> _launchOutside(Uri u) async {
    try {
      return await launchUrl(u, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false; // nothing here opens such an address
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  bool _disposed = false;

  // ---- Start-up and sign-in ---------------------------------------------------

  bool _ready = false;
  Future<void>? _opening;

  /// Reads what was kept. Trouble here must not stop the rest of the app; [refreshIfOld] tries again.
  Future<void> open() => _opening ??= () async {
        try {
          await _auth.restore();
          await _readIndex();
        } on AppFailure catch (e) {
          // Not ready: it would look as if nothing had ever been set up.
          _trouble = e;
          _opening = null;
          return _changed();
        }
        _ready = true;
        _changed();
        unawaited(refreshIfOld());
      }();

  @override
  bool get isReady => _ready;
  @override
  String? get clientId => _auth.clientId;
  @override
  bool get isLinked => _auth.signedIn;
  @override
  bool get signingIn => _auth.signingIn;
  String? _userId;
  @override
  String? userName;

  @override
  Future<void> setClientId(String id) async {
    if (id.trim() != clientId && isLinked) await disconnect();
    await _auth.setClientId(id);
    _changed();
  }

  @override
  Future<void> signIn() async {
    final done = _auth.signIn();
    _changed();
    try {
      if (await done) {
        _trouble = null;
        unawaited(update());
      }
    } finally {
      _changed();
    }
  }

  @override
  void cancelSignIn() {
    _auth.cancelSignIn();
    _changed();
  }

  @override
  Future<void> disconnect() async {
    void endUpdate() {
      _run
        ?..dead = true
        ..stop();
      _run = null;
    }

    endUpdate();
    await engine.reset();
    endUpdate(); // one may have begun meanwhile
    AppFailure? failed;
    // Each step runs even when another one fails.
    for (final step in [_auth.forget, _vault.wipe]) {
      try {
        await step();
      } on AppFailure catch (e) {
        failed = e;
      }
    }
    _clear();
    _changed();
    if (failed != null) throw failed;
  }

  void _clear() {
    _userId = userName = null;
    _entries = [];
    _likedCount = _likedSkipped = _likedTotal = _recentCount = 0;
    _likedHead = '';
    _updatedAt = _since = null;
    _trouble = null;
    _progress = null;
    version++;
  }

  // ---- What is here -----------------------------------------------------------

  List<_Entry> _entries = [];
  int _likedCount = 0, _likedSkipped = 0, _likedTotal = 0, _recentCount = 0;

  /// The newest liked songs, to notice cheaply that nothing has changed.
  String _likedHead = '';
  DateTime? _updatedAt, _since;

  @override
  int version = 0;
  @override
  int get likedCount => _likedCount;
  @override
  int get recentCount => _recentCount;
  @override
  int get skipped => _entries.fold(_likedSkipped, (n, e) => n + e.list.skipped);
  @override
  List<SpotifyPlaylist> get playlists => [for (final e in _entries) e.list];
  @override
  DateTime? get updatedAt => _updatedAt;

  @override
  Future<List<Track>> liked() => _read(_liked);
  @override
  Future<List<Track>> recent() => _read(_recent);
  @override
  Future<List<Track>> playlistSongs(String id) => _read(_list(id));

  Future<List<Track>> _read(String name) async {
    final doc = await _vault.read(name);
    if (doc == null) {
      // Missing or damaged: the next update must not take it for up to date.
      if (name == _liked) _likedHead = '';
      _entries = [for (final e in _entries) _list(e.list.id) == name && e.here != null ? e.lost() : e];
    }
    return _tracksIn(doc);
  }

  static List<Track> _tracksIn(Map<String, Object?>? doc) =>
      [for (final t in objectsIn(doc?['tracks'])) Track.fromJson(t)];

  Future<void> _readIndex() async {
    final j = await _vault.read(_index);
    if (j == null) return;
    try {
      DateTime? time(String k) => j[k] == null ? null : DateTime.fromMillisecondsSinceEpoch(j[k]! as int);
      _userId = j['user'] as String?;
      userName = j['name'] as String?;
      _entries = [for (final e in objectsIn(j['lists'])) _Entry.fromJson(e)];
      _likedCount = j['liked']! as int;
      _likedSkipped = j['likedSkipped']! as int;
      _likedTotal = j['likedTotal']! as int;
      _likedHead = j['likedHead']! as String;
      _recentCount = j['recent']! as int;
      _updatedAt = time('updated');
      _since = time('since');
      if (j['device'] case final Map<String, Object?> d) {
        await engine.choose(SpotifyDevice(id: d['id']! as String, name: d['name']! as String, type: d['type']! as String));
      }
    } catch (e) {
      debugPrint('Spotify: the list of lists was not readable');
      _clear();
    }
  }

  Future<void> _writeIndex() {
    final d = engine.chosen;
    return _vault.write(_index, {
      'user': _userId,
      'name': userName,
      'lists': [for (final e in _entries) e.toJson()],
      'liked': _likedCount,
      'likedSkipped': _likedSkipped,
      'likedTotal': _likedTotal,
      'likedHead': _likedHead,
      'recent': _recentCount,
      'updated': _updatedAt?.millisecondsSinceEpoch,
      'since': (_since ??= _now()).millisecondsSinceEpoch,
      if (d != null) 'device': {'id': d.id, 'name': d.name, 'type': d.type},
    });
  }

  // ---- Updating ---------------------------------------------------------------

  _Run? _run;
  Future<void>? _running;
  SpotifyProgress? _progress;
  AppFailure? _trouble;
  @override
  SpotifyProgress? get progress => _progress;
  @override
  AppFailure? get trouble => _trouble;

  void _show(_Run run, SpotifyProgress p) {
    if (run.stopped) return;
    _progress = p;
    _changed();
  }

  @override
  Future<void> refreshIfOld() async {
    if (!_ready && _opening == null) {
      _trouble = null;
      _changed();
      return open();
    }
    if (!_ready || _run != null || _halted) return;
    final last = _updatedAt ?? _since;
    if (last != null && _now().difference(last) > dropAfter) {
      try {
        await _vault.wipe();
        _clear();
        _changed();
      } on AppFailure catch (e) {
        debugPrint('Spotify: $e');
      }
    }
    if (!isLinked) return;
    final at = _updatedAt;
    if (at == null || _now().difference(at) > refreshAfter) await update();
  }

  @override
  void stopUpdate() {
    _halted = true;
    _run?.stop();
  }

  /// Stopped by the user, so it does not start again by itself.
  bool _halted = false;

  @override
  Future<void> update() async {
    if (_run != null) return _running;
    if (!isLinked) return;
    _halted = false;
    final run = _run = _Run();
    _trouble = null;
    await (_running = _update(run));
  }

  Future<void> _update(_Run run) async {
    AppFailure? failed;
    _show(run, const SpotifyProgress('your account'));
    try {
      await _bring(run);
    } on _Stopped {
      // The user's choice.
    } on AppFailure catch (e) {
      failed = e;
    } catch (e, st) {
      debugPrint('Spotify update: $e\n$st');
      failed = AppFailure(FailureKind.unknown, 'Spotify sent something unexpected, so the update stopped.', e);
    }
    if (run.dead) return;
    try {
      await _writeIndex();
    } on AppFailure catch (e) {
      failed ??= e;
    }
    if (run.dead) return;
    _run = null;
    _progress = null;
    _trouble = failed;
    _changed();
  }

  Future<void> _bring(_Run run) async {
    final me = await _ask(run, '/me');
    final id = textOf(me['id']);
    if (id == null) throw const AppFailure(FailureKind.unknown, 'Spotify did not say whose account this is.');
    if (_userId != null && _userId != id) {
      // Somebody else signed in: nothing of the other person stays.
      await _vault.wipe();
      run.check();
      _clear();
    }
    _userId = id;
    userName = textOf(me['display_name']) ?? id;

    await _bringLists(run, id);
    await _bringRecent(run);
    await _bringLiked(run);
    var wrote = _now();
    for (var i = 0; i < _entries.length; i++) {
      final e = _entries[i];
      if (!e.list.shared || e.here == e.snapshot) continue;
      final got = await _bringSongs(run, e, i);
      final at = _entries.indexOf(e);
      if (at >= 0) _entries[at] = got;
      version++;
      if (_now().difference(wrote) > const Duration(seconds: 3)) {
        await _save(run, _writeIndex);
        wrote = _now();
      }
      _changed();
    }
    await _save(run, () => _vault.keepOnly([_index, _liked, _recent, for (final e in _entries) _list(e.list.id)]));
    _updatedAt = _now();
  }

  /// Nothing may be written once the account has been disconnected.
  Future<void> _save(_Run run, Future<void> Function() write) async {
    if (!run.dead) await write();
    if (run.dead) throw const _Stopped();
  }

  Future<void> _bringLists(_Run run, String me) async {
    final old = {for (final e in _entries) e.list.id: e};
    final found = <String, _Entry>{};
    for (var offset = 0;;) {
      _show(run, SpotifyProgress('playlists', done: found.length));
      final page = await _ask(run, '/me/playlists', {'limit': '50', 'offset': '$offset'});
      final raw = page['items'] as List? ?? const [];
      for (final p in objectsIn(raw)) {
        final id = textOf(p['id']);
        if (id == null || !RegExp(r'^\w+$').hasMatch(id)) continue;
        final owner = p['owner'] is Map<String, Object?> ? p['owner']! as Map<String, Object?> : const <String, Object?>{};
        final songs = p['items'] ?? p['tracks'];
        final before = old[id], snapshot = textOf(p['snapshot_id']) ?? '';
        final shared = owner['id'] == me || p['collaborative'] == true;
        // A list that turned out to be closed stays closed until it changes.
        final same = before != null && before.snapshot == snapshot && snapshot.isNotEmpty;
        found[id] = _Entry(
          SpotifyPlaylist(
            id: id,
            title: textOf(p['name']) ?? 'Untitled',
            owner: textOf(owner['display_name']) ?? 'Spotify',
            shared: same ? before.list.shared : shared,
            total: before?.here != null
                ? before!.list.total
                : ((songs is Map ? songs['total'] : null) as num?)?.toInt() ?? 0,
            skipped: before?.list.skipped ?? 0,
            arrived: before?.here != null,
          ),
          snapshot,
          here: before?.here,
        );
      }
      offset += raw.length;
      if (raw.isEmpty || offset >= ((page['total'] as num?)?.toInt() ?? 0)) break;
    }
    _entries = found.values.toList();
    version++;
    _changed();
  }

  Future<void> _bringRecent(_Run run) async {
    _show(run, const SpotifyProgress('recently played songs'));
    final page = await _ask(run, '/me/player/recently-played', {'limit': '50'});
    // Newest first, each song once.
    final tracks = {for (final e in objectsIn(page['items'])) ?spotifyTrack(e['track'] ?? e['item'])}.toList();
    await _save(run, () => _vault.write(_recent, _doc(tracks)));
    _recentCount = tracks.length;
    version++;
  }

  Future<void> _bringLiked(_Run run) async {
    final got = await _collect(run, _liked, '/me/tracks', 50, 'liked songs', unlessHead: (_likedHead, _likedTotal));
    if (got == null) return;
    await _save(run, () => _vault.write(_liked, _doc(got.tracks)));
    _likedCount = got.tracks.length;
    _likedSkipped = got.skipped;
    _likedTotal = got.total;
    _likedHead = got.head;
    version++;
  }

  Future<_Entry> _bringSongs(_Run run, _Entry e, int index) async {
    final _Songs got;
    try {
      got = (await _collect(run, '${_list(e.list.id)}@${e.snapshot}', '/playlists/${e.list.id}/items', 100,
          'playlist ${index + 1} of ${_entries.length}'))!;
    } on AppFailure catch (f) {
      // Not one of the user's own after all. The others still are.
      if (f.cause case SpotifyRefusal(status: 403 || 404) when f.kind == FailureKind.unavailable || f.message == SpotifyApi.refused) {
        return e.closed();
      }
      rethrow;
    }
    await _save(run, () => _vault.write(_list(e.list.id), _doc(got.tracks)));
    return e.filled(got.tracks.length, got.skipped);
  }

  static Map<String, Object?> _doc(List<Track> tracks) => {
        'tracks': [for (final t in tracks) t.toJson()],
      };

  /// Fetches a whole list. When it is interrupted, the pages so far are kept under [key] and the next
  /// attempt goes on from there. Null when the first page equals [unlessHead]: nothing has changed.
  Future<_Songs?> _collect(_Run run, String key, String path, int limit, String what, {(String, int)? unlessHead}) async {
    var tracks = <Track>[], skipped = 0, offset = 0, head = '', restarts = 0;
    int? total;
    final kept = await _vault.read(_part);
    if (kept != null && kept['key'] == key && kept['at'] is int &&
        _now().millisecondsSinceEpoch - (kept['at']! as int) < refreshAfter.inMilliseconds) {
      tracks = _tracksIn(kept);
      skipped = kept['skipped']! as int;
      offset = kept['offset']! as int;
      total = kept['total']! as int;
      head = kept['head']! as String;
    }
    Future<void> keep() => _save(
        run,
        () => _vault.write(_part, {
              ..._doc(tracks), 'key': key, 'skipped': skipped, 'offset': offset, 'total': total, 'head': head, //
              'at': _now().millisecondsSinceEpoch,
            }));
    var unsaved = 0;
    try {
      while (true) {
        _show(run, SpotifyProgress(what, done: offset, total: total ?? 0));
        final page = await _ask(run, path, {'limit': '$limit', 'offset': '$offset'});
        final raw = page['items'] as List? ?? const [], now = (page['total'] as num?)?.toInt() ?? 0;
        if (offset > 0 && now != total && restarts < 2) {
          // The list changed meanwhile, so the places no longer match.
          restarts++;
          tracks = [];
          skipped = offset = 0;
          total = null;
          continue;
        }
        total = now;
        final songs = [for (final e in raw) e is Map<String, Object?> ? spotifyTrack(e['item'] ?? e['track']) : null];
        if (offset == 0) {
          head = [for (final t in songs) t?.nativeId ?? '-'].join(',');
          if (unlessHead == (head, now) && now > 0) return null;
        }
        for (final t in songs) {
          t == null ? skipped++ : tracks.add(t);
        }
        offset += raw.length;
        if (raw.isEmpty || offset >= now) break;
        if (++unsaved >= 10) {
          unsaved = 0;
          await keep();
        }
      }
    } catch (_) {
      if (offset > 0) await keep();
      rethrow;
    }
    return (tracks: tracks, skipped: skipped, total: total, head: head);
  }

  /// One request. Waits out a short break that Spotify asks for; a long one ends the update.
  Future<Map<String, Object?>> _ask(_Run run, String path, [Map<String, String> query = const {}]) async {
    for (var tries = 0;; tries++) {
      run.check();
      await run.rest(pace);
      run.check();
      try {
        final got = await _api.get(path, query);
        run.check();
        return got ?? const {};
      } on AppFailure catch (e) {
        run.check();
        final cause = e.cause;
        if (cause is! RetryAfter || cause.wait > const Duration(seconds: 90) || tries >= 5) rethrow;
        final p = _progress;
        if (p != null) _show(run, SpotifyProgress(p.what, done: p.done, total: p.total, resting: true));
        await run.rest(cause.wait + const Duration(seconds: 1));
      }
    }
  }

  // ---- Search, devices, links ---------------------------------------------------

  /// Ten is the most Spotify gives at once, and twenty the most it wants shown.
  @override
  Future<List<Track>> search(String query) async {
    final out = <Track>{};
    for (var offset = 0; offset < 20; offset += 10) {
      final j = await _api.get('/search', {'q': query, 'type': 'track', 'limit': '10', 'offset': '$offset'});
      final tracks = j?['tracks'];
      final raw = tracks is Map ? tracks['items'] as List? ?? const [] : const [];
      out.addAll([for (final t in raw) ?spotifyTrack(t)]);
      if (raw.length < 10) break;
    }
    return out.toList();
  }

  @override
  Future<List<SpotifyDevice>> devices() => engine.devices();
  @override
  SpotifyDevice? get device => engine.chosen;

  @override
  Future<void> chooseDevice(SpotifyDevice? d) async {
    try {
      await engine.choose(d);
    } finally {
      _changed();
      await _writeIndex();
    }
  }

  @override
  Future<bool> openInSpotify([Uri? page]) async {
    if (page != null && (page.scheme != 'https' || page.host != 'open.spotify.com')) return false;
    // open.spotify.com/track/ID is spotify:track:ID in the app. A search may hold any character.
    final inApp = Uri.parse('spotify:${page?.pathSegments.map(Uri.encodeComponent).join(':') ?? ''}');
    return await _launch(inApp) || (page != null && await _launch(page));
  }

  @override
  void dispose() {
    _disposed = true;
    _run?.stop();
    super.dispose();
  }
}
