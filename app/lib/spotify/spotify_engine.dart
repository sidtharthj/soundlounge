/// Plays songs in the user's Spotify app or speaker through Spotify Connect. The sound never
/// passes through this app: it sends commands and asks from time to time how things stand.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../audio/engine.dart';
import '../core/models.dart';
import 'spotify_api.dart';
import 'spotify_auth.dart';
import 'spotify_link.dart';

List<SpotifyDevice> spotifyDevices(Map<String, Object?>? answer) => [
      for (final d in (answer?['devices'] as List? ?? const []).whereType<Map<String, Object?>>())
        if (d['id'] is String && d['is_restricted'] != true)
          SpotifyDevice(
            id: d['id']! as String,
            name: '${d['name'] ?? 'Unnamed device'}',
            type: '${d['type'] ?? ''}',
            active: d['is_active'] == true,
          ),
    ];

class SpotifyEngine implements AudioEngine {
  SpotifyEngine({
    required SpotifyApi api,
    required Future<bool> Function() openSpotify,
    required this.localType,
    Duration Function()? elapsed,
  })  : _api = api,
        _openSpotify = openSpotify,
        _elapsed = elapsed ?? _stopwatch();

  static Duration Function() _stopwatch() {
    final w = Stopwatch()..start();
    return () => w.elapsed;
  }

  static const _every = Duration(seconds: 5);
  static const _soon = Duration(milliseconds: 700);

  /// How near the end still counts as the end, given that the position is partly guessed.
  static const _nearEnd = Duration(milliseconds: 2500);
  static const _startLimit = Duration(seconds: 12);
  static const _deviceLimit = Duration(seconds: 20);

  final SpotifyApi _api;
  final Future<bool> Function() _openSpotify;

  /// The kind of Spotify device this is: 'Computer' or 'Smartphone'.
  final String localType;

  /// Time that only moves forward.
  final Duration Function() _elapsed;

  final _phases = StreamController<EnginePhase>.broadcast(sync: true);
  final _durations = StreamController<Duration>.broadcast(sync: true);
  final _errors = StreamController<Object>.broadcast(sync: true);
  @override
  Stream<EnginePhase> get phases => _phases.stream;
  @override
  Stream<Duration> get durations => _durations.stream;
  @override
  Stream<Object> get errors => _errors.stream;

  /// The user's choice. Null follows Spotify.
  SpotifyDevice? _chosen;

  /// Where the last song played, tried first for the next one.
  String? _device;

  Track? _track;

  /// Spotify may play another release of the same song under another id.
  String? _playingId;
  Duration _length = Duration.zero;

  /// Position at [_since]; it moves by itself while [_moving].
  Duration _at = Duration.zero, _since = Duration.zero;
  bool _moving = false;

  /// Something we started may be heard. Only then is there anything to pause.
  bool _ours = false;

  /// Spotify has said that our song is playing.
  bool _confirmed = false;

  /// Paused from the Spotify app, where the song may have been moved or resumed since.
  bool _pausedThere = false;
  Duration _askedAt = Duration.zero;
  int _failedChecks = 0;

  /// Nothing came back about any song; asked once more before believing it.
  bool _blank = false;

  /// Raised by every command. Answers to questions asked before it are out of date.
  int _turn = 0;

  /// Raised by every load and play. Older plans are dropped.
  int _job = 0;

  /// The user wants sound. A pause may come while a play is still on its way.
  bool _want = false;
  Timer? _next;
  Future<void> _line = Future.value();
  bool _disposed = false;

  @override
  Duration get position {
    final p = _moving ? _at + (_elapsed() - _since) : _at;
    return _length > Duration.zero && p > _length ? _length : p;
  }

  void _put(Duration at, {required bool moving}) {
    _at = at < Duration.zero ? Duration.zero : at;
    _since = _elapsed();
    _moving = moving;
  }

  void _say(EnginePhase p) {
    if (!_disposed) _phases.add(p);
  }

  /// Commands go out one after another; Spotify does not promise to keep their order otherwise.
  Future<void> _command(Future<void> Function() work) {
    final done = _line.then((_) => work());
    _line = done.then((_) {}, onError: (_) {});
    return done;
  }

  SpotifyDevice? get chosen => _chosen;

  /// Takes effect at once when a song is playing.
  Future<void> choose(SpotifyDevice? d) async {
    _chosen = d;
    if (d == null) {
      if (!_ours) _device = null;
      return;
    }
    _device = d.id;
    if (!_ours || !_confirmed) return;
    await _nudge(() => _api.put('/me/player', body: {'device_ids': [d.id], 'play': true}));
  }

  /// Changes how our song plays, then looks again once Spotify has caught up with the change.
  Future<void> _nudge(Future<void> Function() send) async {
    final turn = ++_turn, job = _job;
    _next?.cancel();
    try {
      await _command(() async => turn == _turn && job == _job ? send() : null);
    } finally {
      if (turn == _turn) _checkIn(const Duration(milliseconds: 1500));
    }
  }

  // ---- Loading and playing ----------------------------------------------------

  @override
  Future<Duration?> load(EngineSource source, {Duration at = Duration.zero}) async {
    final track = (source as RemoteSource).track, job = ++_job;
    _turn++;
    _next?.cancel();
    _track = track;
    _playingId = track.nativeId;
    _length = track.duration;
    _confirmed = _pausedThere = _blank = false;
    _put(at, moving: false);
    _say(EnginePhase.buffering);
    if (_device == null) {
      final d = await _findDevice(() => job != _job);
      if (job == _job) _device = d;
    }
    if (job != _job) throw const _Replaced();
    return track.duration > Duration.zero ? track.duration : null;
  }

  @override
  Future<void> play() async {
    final track = _track;
    if (track == null || _disposed) return;
    final job = ++_job;
    bool dropped() => job != _job || !_want;
    _want = true;
    _turn++;
    _next?.cancel();
    _say(EnginePhase.buffering);
    if (_pausedThere) {
      _pausedThere = false;
      if (await _rejoin(dropped) || dropped()) return;
    }
    // Always the song itself, never just "carry on": something else may have been played meanwhile.
    Future<void> send() => _api.put('/me/player/play', query: {
          'device_id': ?_device,
        }, body: {
          'uris': ['spotify:track:${track.nativeId}'],
          'position_ms': position.inMilliseconds,
        });
    _confirmed = false;
    try {
      await _command(() async {
        if (dropped()) return;
        _ours = true;
        try {
          await send();
        } on AppFailure catch (e) {
          if (!_deviceGone(e)) rethrow;
          // Devices come and go; look once more before giving up.
          if (job == _job) _device = null;
          _device = await _findDevice(dropped);
          await send();
        }
      });
    } on _Replaced {
      return;
    } on AppFailure catch (e) {
      throw _explain(e);
    }
    if (dropped()) return;
    _askedAt = _elapsed();
    _failedChecks = 0;
    _checkIn(_soon);
  }

  /// After a pause in the Spotify app the song may have been moved or resumed there. True when it is
  /// already playing again.
  Future<bool> _rejoin(bool Function() dropped) async {
    try {
      final s = await _api.get('/me/player');
      if (dropped() || !_isOurs(s?['item'])) return false;
      _put(_progress(s!), moving: false);
      if (s['is_playing'] != true) return false;
      _ours = true;
      _confirmed = false;
      _digest(s);
      return true;
    } on AppFailure {
      return false; // playing meets the same trouble and reports it
    }
  }

  @override
  Future<void> pause() async {
    _want = false;
    // An earlier pause may still be on its way, and the next player waits for this one to be silent.
    if (!_ours) return _line;
    final at = position;
    _turn++;
    _next?.cancel();
    _ours = _confirmed = false;
    _put(at, moving: false);
    await _command(() async {
      try {
        await _api.put('/me/player/pause', query: {'device_id': ?_device});
      } on AppFailure catch (e) {
        // Refused when nothing is playing any more, which is what was wanted.
        if (e.cause is! SpotifyRefusal) rethrow;
      }
    });
  }

  @override
  Future<void> seek(Duration to) async {
    _put(to, moving: _moving);
    if (!_ours) {
      _pausedThere = false; // the place chosen here wins
      return;
    }
    await _nudge(() =>
        _api.put('/me/player/seek', query: {'position_ms': '${to.inMilliseconds}', 'device_id': ?_device}));
  }

  bool _deviceGone(AppFailure e) => switch (e.cause) {
        SpotifyRefusal(:final status, :final reason) => status == 404 || reason == 'NO_ACTIVE_DEVICE',
        _ => false,
      };

  AppFailure _explain(AppFailure e) {
    if (_deviceGone(e)) {
      return AppFailure(
          FailureKind.unavailable, 'No Spotify device is ready. Open Spotify, play any song there once, then try again.', e.cause);
    }
    if (e.message == SpotifyApi.refused) {
      return AppFailure(FailureKind.blocked, 'Spotify refused to play this song here. Try it in the Spotify app.', e.cause);
    }
    return e;
  }

  // ---- Devices ----------------------------------------------------------------

  Future<List<SpotifyDevice>> devices() async => spotifyDevices(await _api.get('/me/player/devices'));

  SpotifyDevice? _pick(List<SpotifyDevice> all) {
    if (_chosen case final c?) {
      // Ids can change when Spotify is reinstalled.
      return all.where((d) => d.id == c.id).firstOrNull ??
          all.where((d) => d.name == c.name && d.type == c.type).firstOrNull;
    }
    // A sleeping television in another room should not start by itself, so only this kind of device.
    return all.where((d) => d.active).firstOrNull ?? all.where((d) => d.type == localType).firstOrNull;
  }

  /// Opens the Spotify app and waits for it when nothing is there to play on.
  Future<String> _findDevice(bool Function() dropped) async {
    var all = await devices();
    var found = _pick(all);
    if (found != null) return found.id;
    if (!await _openSpotify()) {
      throw const AppFailure(FailureKind.unavailable,
          'Spotify is not open anywhere. Install or open the Spotify app, or pick a device under Play on.');
    }
    final start = _elapsed();
    while (_elapsed() - start < _deviceLimit) {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      if (dropped()) throw const _Replaced();
      all = await devices();
      found = _pick(all);
      if (dropped()) throw const _Replaced();
      if (found != null) return found.id;
    }
    throw AppFailure(
        FailureKind.unavailable,
        _chosen != null
            ? '${_chosen!.name} is not available. Pick another device under Play on.'
            : 'Spotify is not ready yet. Open it, sign in there, then try again.');
  }

  // ---- Keeping up -------------------------------------------------------------

  void _checkIn(Duration wait) {
    _next?.cancel();
    if (!_disposed) _next = Timer(wait, _check);
  }

  void _planNext() {
    if (!_confirmed) return _checkIn(const Duration(seconds: 1));
    final left = _length - (_at + (_elapsed() - _since));
    if (_length <= Duration.zero || left > _every + const Duration(seconds: 1)) return _checkIn(_every);
    // Just after the end, so that the next song follows closely.
    if (left > Duration.zero) return _checkIn(left + const Duration(milliseconds: 300));
    _checkIn(left < const Duration(seconds: -15) ? _every : const Duration(seconds: 1));
  }

  Future<void> _check() async {
    final turn = _turn;
    try {
      final s = await _api.get('/me/player');
      if (turn != _turn || _disposed) return;
      _failedChecks = 0;
      _digest(s);
    } on AppFailure catch (e) {
      if (turn != _turn || _disposed) return;
      // The music goes on without us for a while; only lasting trouble is worth interrupting for.
      if (e.cause case RetryAfter(:final wait) when _confirmed) return _checkIn(wait + const Duration(seconds: 1));
      final passing = e.kind == FailureKind.offline || e.kind == FailureKind.unavailable;
      if (passing && ++_failedChecks < 5) return _checkIn(_every);
      _fail(e);
    }
  }

  void _fail(AppFailure e) {
    if (_disposed) return;
    _put(position, moving: false);
    _errors.add(e);
  }

  static Duration _progress(Map<String, Object?> s) => Duration(milliseconds: (s['progress_ms'] as num?)?.toInt() ?? 0);

  bool _isOurs(Object? item) {
    final t = _track;
    if (item is! Map || t == null) return false;
    if (item['id'] == _playingId || item['id'] == t.nativeId) return true;
    final ms = (item['duration_ms'] as num?)?.toInt() ?? 0;
    return '${item['name']}'.toLowerCase() == t.title.toLowerCase() && (ms - t.duration.inMilliseconds).abs() < 4000;
  }

  void _digest(Map<String, Object?>? s) {
    final item = s?['item'], playing = s?['is_playing'] == true, ours = _isOurs(item);
    if (!_confirmed) {
      if (!ours || !playing) {
        if (_elapsed() - _askedAt < _startLimit) return _planNext();
        return _fail(const AppFailure(
            FailureKind.unavailable, 'Spotify did not start the song. Look at the Spotify app, then try again.'));
      }
      _confirmed = true;
      _playingId = (item! as Map)['id'] as String?;
      final ms = (item as Map)['duration_ms'];
      if (ms is num && ms > 0) {
        _length = Duration(milliseconds: ms.toInt());
        _durations.add(_length);
      }
      _put(_progress(s!), moving: true);
      _follow(s);
      _say(EnginePhase.ready);
      return _planNext();
    }

    if (item == null && !_blank) {
      _blank = true;
      return _checkIn(const Duration(seconds: 1));
    }
    _blank = false;
    // After the computer has slept, the guessed position means nothing.
    final fresh = _elapsed() - _since < const Duration(seconds: 45);
    final atEnd = fresh && _length > Duration.zero && position >= _length - _nearEnd;
    final now = s == null ? Duration.zero : _progress(s);
    if (ours && playing && !(atEnd && now < const Duration(seconds: 4) && _length > const Duration(seconds: 8))) {
      _put(now, moving: true);
      _follow(s!);
      return _planNext();
    }
    // Past here our song is no longer playing: it ended, or somebody stopped it over there.
    if (atEnd || (ours && _length > Duration.zero && now >= _length - const Duration(seconds: 1))) {
      _put(_length, moving: false);
      // Spotify may have gone on with a song of its own choice, which the next command has to stop.
      _ours = playing;
      _confirmed = false;
      return _say(EnginePhase.completed);
    }
    _put(ours ? now : position, moving: false);
    _ours = _confirmed = false;
    _pausedThere = ours;
    _say(EnginePhase.idle);
  }

  // ---- Device and volume --------------------------------------------------------

  /// The volume Spotify last reported, and ours at that time. Null when it cannot be set.
  ({double here, int there})? _level;
  int? _sentVolume;
  double _volume = 1;
  Timer? _volumeTimer;

  void _follow(Map<String, Object?> s) {
    final d = s['device'];
    if (d is! Map) return;
    if (d['id'] case final String id) _device = id; // moved to another device in Spotify
    final v = d['volume_percent'];
    if (d['supports_volume'] == false || v is! num) {
      _level = null;
    } else if (_volumeTimer == null && (_level == null || v.toInt() != (_sentVolume ?? _level!.there))) {
      _level = (here: _volume, there: v.toInt());
      _sentVolume = null;
    }
  }

  /// Turning the wheel changes Spotify's volume from where it is. It never jumps to ours: a speaker
  /// at 20 percent must not leap to full because this app was.
  @override
  Future<void> setVolume(double v) async {
    _volume = v;
    if (!_ours || !_confirmed || _level == null) {
      _level = null; // measured again with the next answer
      return;
    }
    _volumeTimer?.cancel();
    _volumeTimer = Timer(const Duration(milliseconds: 250), () async {
      _volumeTimer = null;
      final l = _level;
      if (l == null || !_ours) return;
      final to = v <= l.here
          ? (l.here <= 0 ? 0 : l.there * v / l.here)
          : l.there + (100 - l.there) * (v - l.here) / (1 - l.here);
      final percent = to.round().clamp(0, 100);
      if (percent == (_sentVolume ?? l.there)) return;
      _sentVolume = percent;
      try {
        await _command(() => _api.put('/me/player/volume', query: {'volume_percent': '$percent', 'device_id': ?_device}));
      } on AppFailure catch (e) {
        debugPrint('Spotify volume: $e');
      }
    });
  }

  /// Stops and forgets, for disconnecting.
  Future<void> reset() async {
    try {
      await pause();
    } on AppFailure catch (e) {
      debugPrint('Spotify: $e');
    }
    _turn++;
    _job++;
    _next?.cancel();
    _track = null;
    _device = _playingId = null;
    _chosen = null;
    _level = null;
    _pausedThere = false;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    // Closing the player stops the music, as with every other song.
    await reset().timeout(const Duration(milliseconds: 1500), onTimeout: () {});
    _disposed = true;
    _next?.cancel();
    _volumeTimer?.cancel();
    await _phases.close();
    await _durations.close();
    await _errors.close();
  }
}

/// A newer request took the place of this one.
class _Replaced implements Exception {
  const _Replaced();
}
