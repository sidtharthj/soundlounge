/// Plays YouTube songs in YouTube's own player and speaks for it as an [AudioEngine].
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../audio/engine.dart';
import '../core/models.dart';
import '../data/codec.dart' show isYouTubeId;
import 'web_view.dart';
import 'youtube_stage.dart';

/// YouTube's own numbers for what its player is doing.
abstract final class _Yt {
  static const unstarted = -1, ended = 0, playing = 1, paused = 2, cued = 5;
}

class YouTubePlayer implements YouTubeStage, AudioEngine {
  YouTubePlayer({OpenPlayerWeb open = SystemPlayerWeb.open}) : _open = open;

  /// A browser is large. It goes when no song has played for this long.
  static const restAfter = Duration(minutes: 3);
  static const _openLimit = Duration(seconds: 20);
  static const _screenLimit = Duration(seconds: 1);

  /// Answers to our own commands arrive within this time.
  static const _echo = Duration(seconds: 2);

  /// Seeking and the end of a song pass through 'paused' as well.
  static const _pauseSettles = Duration(milliseconds: 400);

  final OpenPlayerWeb _open;
  final _phases = StreamController<EnginePhase>.broadcast(sync: true);
  final _durations = StreamController<Duration>.broadcast(sync: true);
  final _errors = StreamController<Object>.broadcast(sync: true);
  final _active = ValueNotifier(false);

  PlayerWeb? _web;
  Future<void>? _opening;
  Completer<void>? _ready, _cued;
  int _gen = 0;
  String? _id;
  int _state = _Yt.unstarted;
  double _volume = 1;

  /// Counts play and pause, so that a slow play does not outlive a later pause.
  int _asked = 0;

  /// What was last asked for, by us or on YouTube's own controls.
  bool _want = false;

  /// The player has done what we last asked. Any change after that is the user's.
  bool _settled = true;
  Timer? _echoing, _pausing, _rest;

  bool _visible = false;
  Completer<void>? _seen;

  Duration _spot = Duration.zero;
  bool _moving = false;
  final _since = Stopwatch();

  @override
  AudioEngine get engine => this;
  @override
  ValueListenable<bool> get active => _active;
  @override
  Stream<EnginePhase> get phases => _phases.stream;
  @override
  Stream<Duration> get durations => _durations.stream;
  @override
  Stream<Object> get errors => _errors.stream;

  /// The page reports twice a second; in between the song is assumed to go on.
  @override
  Duration get position {
    if (!_moving) return _spot;
    final extra = _since.elapsed;
    return _spot + (extra < const Duration(milliseconds: 700) ? extra : const Duration(milliseconds: 700));
  }

  void _at(Duration to, {bool moving = false}) {
    _spot = to;
    _moving = moving;
    _since
      ..reset()
      ..start();
  }

  @override
  Widget build(BuildContext context) => _StageView(this);
  final _mounted = ValueNotifier<PlayerWeb?>(null);

  // ---- Commands ---------------------------------------------------------------

  static const _replaced = AppFailure(FailureKind.unknown, 'Another song was chosen.');

  @override
  Future<Duration?> load(EngineSource source, {Duration at = Duration.zero}) async {
    final id = source is RemoteSource ? source.track.nativeId : '';
    // Ids also come from backups and shared tapes, and this one ends up in a script.
    if (!isYouTubeId(id)) {
      throw const AppFailure(FailureKind.unavailable, 'This song could not be found.');
    }
    _id = id;
    _at(at);
    await _cue();
    return null;
  }

  /// Gets the current song ready at the current spot. Throws, and takes the picture away, when it cannot.
  Future<void> _cue() async {
    final gen = ++_gen;
    _want = false;
    _hush();
    if (_cued case final c? when !c.isCompleted) c.completeError(_replaced);
    final cued = _cued = Completer<void>()..future.ignore();
    try {
      if (!_active.value) {
        _seen = Completer();
        _active.value = true;
      }
      // YouTube must not be asked to play before the picture has its place.
      await _seen?.future.timeout(_screenLimit, onTimeout: () {});
      await (_opening ??= _openWeb());
      if (gen != _gen) throw _replaced;
      _run('cue($gen, "$_id", ${_spot.inMilliseconds / 1000})');
      await cued.future.timeout(_openLimit);
    } catch (e) {
      if (gen != _gen) throw _replaced;
      _active.value = false;
      if (e is TimeoutException) {
        _close();
        throw AppFailure(FailureKind.offline, 'YouTube is taking too long to answer. Check your connection and try again.', e);
      }
      if (e is AppFailure) rethrow;
      throw AppFailure(FailureKind.unknown, 'YouTube\'s player could not be opened. Try again in a moment.', e);
    } finally {
      if (gen == _gen) _restSoon();
    }
  }

  Future<void> _openWeb() async {
    final ready = _ready = Completer<void>()..future.ignore();
    try {
      final web = await _open((e) => ready == _ready ? _onEvent(e) : null);
      if (ready != _ready) {
        web.close().ignore();
        throw _replaced;
      }
      _web = _mounted.value = web;
      await ready.future.timeout(_openLimit);
    } catch (_) {
      if (ready == _ready) _close();
      rethrow;
    }
  }

  @override
  Future<void> play() async {
    if (_id == null) return;
    final asked = ++_asked;
    if (!_visible && _web != null) {
      // Nothing may play out of sight. The song stays paused.
      _phases.add(EnginePhase.idle);
      return;
    }
    if (_web == null) {
      _phases.add(EnginePhase.buffering);
      await _cue();
      if (asked != _asked) return;
      if (!_visible) return _phases.add(EnginePhase.idle);
    }
    _rest?.cancel();
    if (_want && _state == _Yt.playing) return;
    _want = true;
    _expect();
    _run('p.playVideo()');
  }

  @override
  Future<void> pause() async {
    _asked++;
    _pausing?.cancel();
    if (!_want) return;
    _want = false;
    _at(position);
    _expect();
    _run('p.pauseVideo()');
    _restSoon();
  }

  @override
  Future<void> seek(Duration to) async {
    _at(to);
    _run('seek(${to.inMilliseconds / 1000})');
  }

  @override
  Future<void> setVolume(double v) async {
    _volume = v;
    _run('volume(${(v * 100).round()})');
  }

  @override
  set visible(bool value) {
    _visible = value;
    if (value && _seen?.isCompleted == false) _seen!.complete();
    if (value || !_want) return;
    pause();
    _phases.add(EnginePhase.idle);
  }

  void _run(String script) {
    final ready = _ready;
    if (ready == null || !ready.isCompleted) return;
    _web?.run(script).catchError((Object e) => debugPrint('YouTube: $e'));
  }

  void _expect() {
    _settled = false;
    _echoing?.cancel();
    _echoing = Timer(_echo, () => _settled = true);
  }

  void _hush() {
    _echoing?.cancel();
    _pausing?.cancel();
    _rest?.cancel();
    _settled = true;
    _moving = false;
  }

  void _restSoon() {
    _rest?.cancel();
    if (_web != null && !_want) _rest = Timer(restAfter, _sleep);
  }

  /// Lets the browser go. The song and its spot are kept, so play still works.
  void _sleep() {
    _at(position);
    _close();
    _active.value = false;
  }

  void _close() {
    _hush();
    final web = _web;
    _web = _mounted.value = null;
    _ready = null;
    _opening = null;
    _state = _Yt.unstarted;
    // The widget lets go of it first.
    if (web != null) Timer.run(() => web.close().catchError((Object e) => debugPrint('YouTube: $e')));
  }

  // ---- News from the page -------------------------------------------------------

  void _onEvent(Map<String, Object?> e) {
    switch (e['e']) {
      case 'ready':
        final r = _ready;
        if (r != null && !r.isCompleted) r.complete();
        _run('volume(${(_volume * 100).round()})');
      case 'offline':
        _fail(const AppFailure(FailureKind.offline, 'YouTube could not be reached, so check your internet connection.'));
      case 'crash':
        _fail(const AppFailure(FailureKind.unknown, 'YouTube\'s player stopped working. Try again.'));
        _close();
      case _ when e['g'] != _gen:
        return;
      case 'error':
        _fail(youTubeFailure(e['c']));
      case 'blocked':
        // The user can still press play on the picture.
        if (_want) _stoppedThere();
      case 'state':
        if (e case {'s': final int s, 't': final num t, 'd': final num d} when _isTime(t) && _isTime(d)) {
          _onState(s, Duration(milliseconds: (t * 1000).round()), Duration(milliseconds: (d * 1000).round()));
        }
    }
  }

  /// Live streams count up to months. Infinity cannot be rounded.
  static bool _isTime(num seconds) => seconds >= 0 && seconds < 1e9;

  void _onState(int s, Duration at, Duration length) {
    if (_cued case final c? when !c.isCompleted) {
      // Until the new song is ready, everything still concerns the old one.
      if (s == _Yt.cued) {
        _state = s;
        c.complete();
      }
      return;
    }
    if (s != _Yt.paused) _pausing?.cancel();
    var changed = s != _state;
    _state = s;
    switch (s) {
      case _Yt.playing:
        if (!_want) {
          if (!_settled || !_visible) return _run('p.pauseVideo()');
          _want = true;
          _rest?.cancel();
          changed = true;
        } else {
          _settled = true;
        }
        _at(at, moving: at > _spot);
        if (length > Duration.zero) _durations.add(length);
        if (changed) _phases.add(EnginePhase.ready);
      case _Yt.paused:
        _at(at);
        if (!_want) {
          _settled = true;
        } else if (_settled) {
          _pausing = Timer(_pauseSettles, _stoppedThere);
        }
      case _Yt.ended:
        _moving = false;
        if (!_want) return;
        _want = false;
        _settled = true;
        _restSoon();
        _phases.add(EnginePhase.completed);
      default:
        // Buffering, and the time an advert takes before the song.
        _moving = false;
        if (_want && changed) _phases.add(EnginePhase.buffering);
    }
  }

  /// Paused on YouTube's own controls, or by YouTube.
  void _stoppedThere() {
    _want = false;
    _settled = true;
    _restSoon();
    _phases.add(EnginePhase.idle);
  }

  void _fail(AppFailure f) {
    for (final c in [_ready, _cued]) {
      if (c != null && !c.isCompleted) return c.completeError(f);
    }
    _want = false;
    _hush();
    _restSoon();
    _active.value = false;
    _errors.add(f);
  }

  // ---- Account ------------------------------------------------------------------

  @override
  Widget signInPage({required ValueChanged<bool?> onDone}) => SignInView(onDone: (ok) {
        // The open player still belongs to nobody.
        if (ok ?? false) _drop();
        onDone(ok);
      });

  @override
  SignInWindow? signInWindow() => Platform.isWindows ? BrowserSignIn(onSignedIn: _drop) : null;

  @override
  Future<void> signOut() async {
    _drop();
    await forgetWebsites();
  }

  void _drop() {
    final playing = _want;
    _want = false;
    _gen++;
    _sleep();
    if (playing) _phases.add(EnginePhase.idle);
  }

  @override
  Future<void> dispose() async {
    _want = false;
    _gen++;
    _close();
    await _phases.close();
    await _durations.close();
    await _errors.close();
  }
}

/// YouTube's error numbers in plain words.
AppFailure youTubeFailure(Object? code) => switch (code) {
      2 => const AppFailure(FailureKind.unavailable, 'YouTube does not know this song.', 2),
      5 => const AppFailure(FailureKind.unknown, 'YouTube\'s player had trouble with this song. Try again.', 5),
      100 => const AppFailure(FailureKind.unavailable, 'This song was removed from YouTube, or is private.', 100),
      101 || 150 => AppFailure(FailureKind.unavailable, 'The owner lets this song play only on YouTube itself.', code),
      153 => const AppFailure(FailureKind.blocked, 'YouTube could not tell which app is asking, so it did not play.', 153),
      _ => AppFailure(FailureKind.unknown, 'YouTube could not play this song.', code),
    };

class _StageView extends StatelessWidget {
  const _StageView(this.player);
  final YouTubePlayer player;
  @override
  Widget build(BuildContext context) => ColoredBox(
        color: const Color(0xFF000000),
        child: ValueListenableBuilder(
          valueListenable: player._mounted,
          builder: (_, web, _) => web == null ? const SizedBox.expand() : web.build(),
        ),
      );
}
