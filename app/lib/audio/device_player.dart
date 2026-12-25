library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, AppLifecycleState, WidgetsBinding;

import '../core/contracts.dart';
import '../core/models.dart';
import '../data/local_library.dart';
import 'engine.dart';
import 'just_audio_engine.dart';
import 'media_session.dart';

/// Told when the engine finds the length of one of the user's own files.
typedef DurationFound = void Function(Track track, Duration duration);

/// One place in the queue. Compared by identity, so the same song may appear twice.
class _Entry {
  _Entry(this.track);
  Track track;
}

/// The app's [Player]. Every request to play something takes a new ticket number;
/// anything that finishes with an old ticket is thrown away, so the last request always wins.
class DevicePlayer implements Player {
  DevicePlayer({
    required SourceRegistry sources,
    required Library library,
    required AudioEngine engine,
    SoundFocus focus = const NoFocus(),
    DurationFound? onDuration,
    Random? random,
  })  : _sources = sources,
        _library = library,
        _engine = engine,
        _focus = focus,
        _onDuration = onDuration,
        _random = random ?? Random() {
    _subs = [
      _engine.phases.listen(_onPhase),
      _engine.durations.listen(_onEngineDuration),
      _engine.errors.listen(_onEngineError),
      _focus.events.listen(_onFocus),
    ];
    _onLifecycle(WidgetsBinding.instance.lifecycleState);
    _life = AppLifecycleListener(onStateChange: _onLifecycle);
    _volume = _cleanVolume(_library.setting<double>('volume', 1));
    unawaited(_quietly(_engine.setVolume(_volume)));
    _restore();
    _emit();
  }

  /// Sets up the real engine, sound focus and, on Android and macOS, the system media controls.
  static Future<DevicePlayer> create({
    required SourceRegistry sources,
    required Library library,
  }) async {
    final player = DevicePlayer(
      sources: sources,
      library: library,
      engine: JustAudioEngine(),
      focus: await openSoundFocus(),
      onDuration: library is LocalLibrary
          ? (t, d) => unawaited(_quietly(library.updateFileDuration(t.id, d)))
          : null,
    );
    await attachMediaSession(player);
    return player;
  }

  static const queueKey = 'playerQueue';
  static const spotKey = 'playerSpot';
  static const _tickSeen = Duration(milliseconds: 250);

  /// Enough for history, saving and noticing a stall when nobody sees the progress bar.
  static const _tickUnseen = Duration(seconds: 1);
  static const _stallLimit = Duration(seconds: 15);
  static const _openLimit = Duration(seconds: 30);
  static const _recentAfter = Duration(seconds: 10);
  static const _saveEvery = Duration(seconds: 10);
  static const _maxSaved = 500;

  /// Ordinary mp3 files over HTTP with range support: the engine fetches these itself.
  static const _directSources = {'audius', 'archive'};

  /// Played by another player inside or beside the app. See [RemoteSource].
  static const remoteSources = {'youtube', 'spotify'};

  static const _stalled =
      AppFailure(FailureKind.offline, 'The song stopped loading. Check your connection and try again.');

  final SourceRegistry _sources;
  final Library _library;
  final AudioEngine _engine;
  final SoundFocus _focus;
  final DurationFound? _onDuration;
  final Random _random;
  late final List<StreamSubscription<Object?>> _subs;
  late final AppLifecycleListener _life;

  final _state = ValueNotifier(const PlayerSnapshot());
  final _position = ValueNotifier(Duration.zero);
  final _duration = ValueNotifier(Duration.zero);
  final _sleep = ValueNotifier<Duration?>(null);

  @override
  ValueListenable<PlayerSnapshot> get state => _state;
  @override
  ValueListenable<Duration> get position => _position;
  @override
  ValueListenable<Duration> get duration => _duration;
  @override
  ValueListenable<Duration?> get sleepRemaining => _sleep;

  // Queue. [_queue] is the playing order, [_original] the order to return to after shuffle.
  List<_Entry> _queue = [];
  List<_Entry> _original = [];
  int _index = -1;
  String? _label;
  LoopMode _loop = LoopMode.off;
  bool _shuffle = false;

  // Playback. The public status is derived from these in [_status].
  int _ticket = 0;
  bool _want = false; // the user wants sound
  bool _pending = false; // a resolve or load for the current ticket is running
  bool _loaded = false; // the engine holds the current track
  bool _buffering = false;
  bool _ended = false; // stopped at the end of the current track
  AppFailure? _failure;
  EngineSource? _source;
  Duration? _engineDuration;

  // Per track.
  bool _reopened = false;
  bool _avoidLocal = false;
  bool _counted = false;
  Duration _listened = Duration.zero;
  Duration _lastPosition = Duration.zero;

  /// How far this track has played. Some engines report zero at the very end.
  Duration _furthest = Duration.zero;
  Duration _stuckFor = Duration.zero;
  bool _skippedOne = false;

  /// The current song came up by itself or through next, so a missing one may be passed over.
  bool _maySkip = false;

  int _seeks = 0;
  bool _resumeAfterPause = false;
  double _volume = 1;
  double _duck = 1;
  bool _disposed = false;
  Duration _tick = _tickSeen;
  Timer? _ticker;
  Timer? _sleepTimer;
  Timer? _volumeSave;
  Timer? _queueSave;
  Duration _sinceSave = Duration.zero;

  _Entry? get _current => _index >= 0 && _index < _queue.length ? _queue[_index] : null;

  PlayerStatus get _status {
    if (_current == null) return PlayerStatus.idle;
    if (_failure != null) return PlayerStatus.failed;
    if (!_want) return PlayerStatus.paused;
    return _pending || _buffering ? PlayerStatus.loading : PlayerStatus.playing;
  }

  void _emit() {
    if (_disposed) return;
    _state.value = PlayerSnapshot(
      queue: List.unmodifiable([for (final e in _queue) e.track]),
      index: _index,
      status: _status,
      loop: _loop,
      shuffle: _shuffle,
      volume: _volume,
      sourceLabel: _label,
      failure: _failure,
    );
    _runTicker();
  }

  void _runTicker() {
    if (_want && _loaded) {
      _ticker ??= Timer.periodic(_tick, (_) => _onTick());
    } else {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  /// Hidden also means minimised. An inactive window is only without the keyboard, still in view.
  void _onLifecycle(AppLifecycleState? s) {
    final seen = s == null || s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;
    final tick = seen ? _tickSeen : _tickUnseen;
    if (tick == _tick) return;
    _tick = tick;
    _ticker?.cancel();
    _ticker = null;
    _runTicker();
  }

  // ---- Queue ----------------------------------------------------------------

  @override
  Future<void> playAll(List<Track> tracks, {int start = 0, String? label}) async {
    if (tracks.isEmpty) return;
    _original = [for (final t in tracks) _Entry(t)];
    _queue = [..._original];
    _index = start.clamp(0, tracks.length - 1);
    _label = label;
    if (_shuffle) _shuffleAroundCurrent();
    _saveQueueSoon();
    _skippedOne = false;
    await _start(_index);
  }

  @override
  Future<void> addToQueue(Track t) async => _insert(t, _queue.length, _original.length);

  @override
  Future<void> playNext(Track t) async {
    final current = _current;
    _insert(t, _index + 1, current == null ? 0 : _original.indexOf(current) + 1);
  }

  void _insert(Track t, int at, int originalAt) {
    if (_queue.isNotEmpty && !mayShareList(_queue.first.track, t)) {
      throw const AppFailure(
          FailureKind.unavailable, 'Spotify songs can only be queued with other Spotify songs.');
    }
    final entry = _Entry(t);
    _queue.insert(at, entry);
    _original.insert(originalAt, entry);
    if (_index < 0) _park(0);
    _saveQueueSoon();
    _emit();
  }

  @override
  Future<void> removeAt(int index) async {
    if (index < 0 || index >= _queue.length) return;
    final wasPlaying = _want;
    _original.remove(_queue.removeAt(index));
    _saveQueueSoon();
    if (index != _index) {
      if (index < _index) _index--;
      _emit();
    } else if (_queue.isEmpty) {
      _label = null;
      _park(-1);
      _emit();
    } else if (index < _queue.length) {
      if (wasPlaying) return _start(index);
      _park(index);
      _emit();
    } else if (wasPlaying && _loop == LoopMode.all) {
      return _start(0);
    } else {
      _park(_queue.length - 1);
      _emit();
    }
  }

  @override
  Future<void> jumpTo(int index) async {
    if (index < 0 || index >= _queue.length) return;
    _skippedOne = false;
    await _start(index);
  }

  @override
  Future<void> next() async {
    if (_current == null) return;
    _skippedOne = false;
    // From the last track this goes to the first, whatever the loop mode, so the button always acts.
    await _start((_index + 1) % _queue.length, maySkip: true);
  }

  @override
  Future<void> previous() async {
    if (_current == null) return;
    _skippedOne = false;
    if (_failure == null && _position.value > const Duration(seconds: 3)) return seek(Duration.zero);
    if (_index > 0) return _start(_index - 1);
    if (_loop == LoopMode.all && _queue.length > 1) return _start(_queue.length - 1);
    if (_failure != null) return retry();
    await seek(Duration.zero);
  }

  @override
  Future<void> setLoop(LoopMode m) async {
    _loop = m;
    _saveQueueSoon();
    _emit();
  }

  @override
  Future<void> setShuffle(bool on) async {
    if (on == _shuffle) return;
    _shuffle = on;
    final current = _current;
    if (on) {
      _shuffleAroundCurrent();
    } else {
      _queue = [..._original];
      _index = current == null ? -1 : _queue.indexOf(current);
    }
    _saveQueueSoon();
    _emit();
  }

  /// The current track moves to the front so that everything else is still to come.
  void _shuffleAroundCurrent() {
    final current = _current;
    if (current == null) return;
    _queue = [current, ...[..._original]..remove(current)..shuffle(_random)];
    _index = 0;
  }

  // ---- Playing --------------------------------------------------------------

  /// Moves to [index] without loading anything.
  void _park(int index, {Duration at = Duration.zero}) {
    _ticket++;
    _want = _pending = _loaded = _buffering = _ended = false;
    _failure = null;
    _source = null;
    _index = index;
    _resetTrack(at);
    unawaited(_quietly(_engine.pause()));
  }

  void _resetTrack(Duration at) {
    _reopened = _avoidLocal = _counted = false;
    _listened = Duration.zero;
    _engineDuration = null;
    _duration.value = _current?.track.duration ?? Duration.zero;
    _setPosition(at);
  }

  void _setPosition(Duration at) {
    _position.value = _lastPosition = _furthest = at;
    _stuckFor = Duration.zero;
  }

  Future<void> _start(int index, {Duration at = Duration.zero, bool maySkip = false}) {
    _park(index, at: at);
    _want = true;
    return _open(maySkip: maySkip);
  }

  /// Opens the current track at the current position. Never throws.
  Future<void> _open({EngineSource? reuse, bool maySkip = false}) async {
    final ticket = ++_ticket;
    _maySkip = maySkip;
    final entry = _current!;
    final at = _position.value;
    _pending = true;
    _loaded = _buffering = _ended = false;
    _failure = null;
    _emit();
    _saveSpot();
    // The old track must not be heard while the new one is on its way.
    unawaited(_quietly(_engine.pause()));
    try {
      final source = reuse ?? await _find(entry.track).timeout(_openLimit);
      if (ticket != _ticket) return;
      if (source is ByteSource) source.failure = null;
      _source = source;
      final length = await _engine.load(source, at: at).timeout(_openLimit);
      if (ticket != _ticket) return;
      _pending = false;
      _loaded = true;
      // YouTube says only later that a song is not available. See [_onTick].
      if (!_remote) _skippedOne = false;
      if (length != null) _onEngineDuration(length);
      final wanted = _position.value;
      if (wanted != at) await _seekEngine(wanted);
      if (ticket != _ticket) return;
      _emit();
      await _playLoaded();
    } catch (e) {
      if (ticket != _ticket) return;
      final failure = _asFailure(e);
      final savedCopy = _source is FileSource && entry.track.source != 'file';
      if ((reuse != null || savedCopy) && _mayReopen(failure)) return _reopen();
      if (_skipFor(failure) case final next?) return _start(next, maySkip: true);
      _fail(failure);
    }
  }

  /// Where to go on when the current song is not available. One is passed over, never two in a row.
  int? _skipFor(AppFailure f) {
    if (!_maySkip || f.kind != FailureKind.unavailable || !_want || _skippedOne) return null;
    final next = _following();
    if (next == null || next == _index) return null;
    _skippedOne = true;
    return next;
  }

  /// The current song is played by another player. True as soon as it is chosen, before it loads.
  bool get _remote => remoteSources.contains(_current?.track.source);

  Future<EngineSource> _find(Track t) async {
    // It may be switched off while its songs are still in the queue.
    if (t.source == 'youtube' && !_library.setting<bool>('youtube', true)) {
      throw const AppFailure(
          FailureKind.unavailable, 'YouTube is switched off. Turn it on in settings to play this.');
    }
    if (remoteSources.contains(t.source)) return RemoteSource(t);
    final local = _avoidLocal ? null : _library.localPath(t.id);
    if (local != null) return FileSource(local);
    if (t.source == 'file') {
      // Only files listed in the library are opened, never a path that came with a backup.
      throw const AppFailure(FailureKind.unavailable, 'This file has been moved or deleted.');
    }
    final source = _sources.of(t.id);
    final ref = await source.resolveAudio(t.id);
    return _directSources.contains(source.key)
        ? UrlSource(ref)
        : ByteSource(ref, (start, end) => source.readAudio(ref, start: start, end: end));
  }

  Future<void> _playLoaded() async {
    final ticket = _ticket;
    if (!_want) return;
    final bool granted;
    try {
      if (_remote) {
        // Holding the sound ourselves would silence the other player. News about it is ignored from
        // here on, so what the last news changed is put back.
        _resumeAfterPause = false;
        _endDuck();
        await _quietly(_focus.release());
        granted = true;
      } else {
        granted = await _focus.activate();
      }
    } catch (e) {
      if (ticket == _ticket && _want) _fail(_asFailure(e));
      return;
    }
    if (ticket != _ticket || !_want || !_loaded) return;
    if (!granted) {
      _fail(const AppFailure(
          FailureKind.unknown, 'Another app is using the sound right now. Try again in a moment.'));
      return;
    }
    try {
      await _engine.play();
    } catch (e) {
      if (ticket == _ticket) _onEngineError(e);
    }
  }

  void _fail(AppFailure f) {
    _ticket++;
    _want = _pending = _loaded = _buffering = false;
    _failure = f;
    unawaited(_quietly(_engine.pause()));
    _saveSpot();
    _emit();
  }

  /// One fresh attempt per track, and never when the service has said no.
  bool _mayReopen(AppFailure f) =>
      !_reopened &&
      _current!.track.source != 'file' &&
      !_remote &&
      !f.kind.isRefusal;

  Future<void> _reopen() {
    _reopened = true;
    if (_source is FileSource) _avoidLocal = true;
    _source = null; // its stored error must not explain the next one
    return _open();
  }

  void _onEngineError(Object e) {
    if (!_loaded || _disposed) return;
    final failure = _asFailure(e);
    if (!_want) {
      // Nobody is listening: open it again when play is pressed.
      _loaded = false;
      _source = null;
    } else if (_mayReopen(failure)) {
      unawaited(_reopen());
    } else if (_current?.track.source == 'youtube' ? _skipFor(failure) : null case final next?) {
      unawaited(_start(next, maySkip: true));
    } else {
      _fail(failure);
    }
  }

  AppFailure _asFailure(Object e) {
    final source = _source;
    final cause = source is ByteSource && source.failure != null ? source.failure! : e;
    if (cause is AppFailure) return cause;
    if (cause is TimeoutException) {
      return AppFailure(
          FailureKind.offline, 'The song is taking too long to load. Check your connection and try again.', cause);
    }
    if (_current?.track.source == 'file') {
      return AppFailure(
          FailureKind.unknown, 'This file could not be played. It may be damaged or in an unsupported format.', cause);
    }
    return AppFailure(FailureKind.unknown, 'This song could not be played. Try again in a moment.', cause);
  }

  @override
  Future<void> toggle() => _want ? pause() : play();

  Future<void> play() async {
    _resumeAfterPause = false;
    if (_current == null || _want) return;
    if (_failure != null) return retry();
    if (_ended) return _start(_index + 1 < _queue.length ? _index + 1 : 0, maySkip: true);
    _want = true;
    _stuckFor = Duration.zero;
    if (!_loaded && !_pending) return _open(reuse: _source);
    _emit();
    if (_loaded) await _playLoaded();
  }

  Future<void> pause() async {
    _resumeAfterPause = false;
    if (!_want) return;
    _want = false;
    _saveSpot();
    _emit();
    await _quietly(_engine.pause());
  }

  @override
  Future<void> retry() async {
    if (_failure == null || _current == null) return;
    _want = true;
    _reopened = _avoidLocal = false;
    _source = null;
    await _open();
  }

  @override
  Future<void> seek(Duration to) async {
    if (_current == null) return;
    final end = _duration.value;
    if (to < Duration.zero) to = Duration.zero;
    if (end > Duration.zero && to > end) to = end;
    _ended = false;
    _setPosition(to);
    _saveSpot();
    if (_loaded) await _seekEngine(to);
  }

  Future<void> _seekEngine(Duration to) async {
    _seeks++;
    await _quietly(_engine.seek(to).timeout(const Duration(seconds: 10)));
    _seeks--;
  }

  // ---- Engine events --------------------------------------------------------

  void _onPhase(EnginePhase phase) {
    if (!_loaded || _disposed) return;
    if (phase == EnginePhase.completed) return _onCompleted();
    if (_remote && phase == (_want ? EnginePhase.idle : EnginePhase.ready)) return _onRemoteToggle();
    final buffering = phase == EnginePhase.buffering;
    if (buffering == _buffering) return;
    _buffering = buffering;
    _emit();
  }

  /// Paused or resumed with the other player's own buttons. It has already happened, so the engine
  /// is not told.
  void _onRemoteToggle() {
    _want = !_want;
    _buffering = false;
    _stuckFor = Duration.zero;
    if (!_want) _saveSpot();
    _emit();
  }

  void _onEngineDuration(Duration d) {
    final entry = _current;
    if (!_loaded || _disposed || entry == null || d <= Duration.zero || d == _engineDuration) return;
    _engineDuration = _duration.value = d;
    final t = entry.track;
    if (t.source == 'file' && t.duration == Duration.zero) {
      entry.track = Track.fromJson({...t.toJson(), 'ms': d.inMilliseconds});
      _onDuration?.call(t, d);
      _saveQueueSoon();
      _emit();
    }
  }

  void _onTick() {
    if (_seeks > 0) return;
    final now = _engine.position;
    final step = now - _lastPosition;
    _lastPosition = now;
    _position.value = now;
    if (now > _furthest) _furthest = now;

    if (step == Duration.zero) {
      // Another player reports trouble and the end itself. An advert, for one, does not move the song along.
      if (_remote) return;
      _stuckFor += _tick;
      if (_stuckFor >= _stallLimit) {
        _stuckFor = Duration.zero;
        final end = _engineDuration;
        // Some files never report their end.
        if (end != null && end - now < const Duration(milliseconds: 1500)) return _onCompleted();
        _onEngineError(_stalled);
      }
      return;
    }
    _stuckFor = Duration.zero;
    _skippedOne = _maySkip = false; // it plays
    // Larger steps are seeks settling, not listening.
    if (step > Duration.zero && step <= const Duration(seconds: 5)) _listened += step;
    if (_listened >= _recentAfter) _countRecent();
    _sinceSave += _tick;
    if (_sinceSave >= _saveEvery) _saveSpot();
  }

  void _countRecent() {
    if (_counted) return;
    _counted = true;
    // Spotify keeps its own history, and its data may not be stored here for good.
    if (_current!.track.source == 'spotify') return;
    unawaited(_quietly(_library.addRecent(_current!.track)));
  }

  void _onCompleted() {
    final end = _engineDuration;
    final at = _furthest;
    // A dropped connection can look like the end of the song.
    if (_want && !_reopened && !_remote && _source is! FileSource && end != null && end - at > const Duration(seconds: 10)) {
      _setPosition(at);
      return _onEngineError(_stalled);
    }
    final length = end ?? at;
    if (_want && length < _recentAfter) _countRecent();

    if (_want && _loop == LoopMode.one) {
      final source = _source;
      _resetTrack(Duration.zero);
      unawaited(_open(reuse: source));
      return;
    }
    final next = _want ? _following() : null;
    if (next != null) {
      unawaited(_start(next, maySkip: true));
      return;
    }
    _ticket++;
    _want = _loaded = _buffering = false;
    _ended = true;
    _setPosition(length);
    unawaited(_quietly(_engine.pause()));
    _saveSpot();
    _emit();
  }

  /// The track after this one when nobody presses anything.
  int? _following() {
    if (_index + 1 < _queue.length) return _index + 1;
    return _loop == LoopMode.all ? 0 : null;
  }

  void _onFocus(FocusEvent e) {
    if (_remote) return;
    switch (e) {
      case FocusEvent.duckBegin:
        _duck = 0.3;
        unawaited(_quietly(_engine.setVolume(_volume * _duck)));
      case FocusEvent.duckEnd:
        _endDuck();
      case FocusEvent.pauseBegin:
        _endDuck(); // no duckEnd follows once the interruption grows into a pause
        if (_want) {
          unawaited(pause());
          _resumeAfterPause = true;
        }
      case FocusEvent.pauseEnd:
        if (_resumeAfterPause) unawaited(play());
      case FocusEvent.lost:
        _endDuck();
        unawaited(pause());
    }
  }

  void _endDuck() {
    if (_duck == 1) return;
    _duck = 1;
    unawaited(_quietly(_engine.setVolume(_volume)));
  }

  // ---- Volume and sleep -----------------------------------------------------

  static double _cleanVolume(double v) => v.isNaN ? 1 : v.clamp(0, 1).toDouble();

  @override
  Future<void> setVolume(double v) async {
    _volume = _cleanVolume(v);
    _emit();
    _volumeSave?.cancel();
    _volumeSave = Timer(const Duration(milliseconds: 400), _saveVolume);
    await _quietly(_engine.setVolume(_volume * _duck));
  }

  void _saveVolume() {
    _volumeSave?.cancel();
    _volumeSave = null;
    unawaited(_quietly(_library.setSetting('volume', _volume)));
  }

  @override
  void setSleepTimer(Duration? d) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    if (d == null || d <= Duration.zero) {
      _sleep.value = null;
      return;
    }
    _sleep.value = d;
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      // timer.tick also counts seconds missed while the device was busy.
      final left = d - Duration(seconds: timer.tick);
      if (left > Duration.zero) {
        _sleep.value = left;
        return;
      }
      setSleepTimer(null);
      unawaited(pause());
    });
  }

  // ---- Remembering ----------------------------------------------------------

  void _saveQueueSoon() {
    _queueSave ??= Timer(const Duration(milliseconds: 500), _saveQueue);
  }

  /// Spotify's data may not be kept here for good, so its queue is not remembered.
  bool get _forgetful => _current?.track.source == 'spotify';

  void _saveQueue() {
    _queueSave?.cancel();
    _queueSave = null;
    // Very long queues are saved as a window around the current track.
    final from = max(0, min(_index - 50, _queue.length - _maxSaved));
    final kept = _forgetful ? <_Entry>[] : _queue.skip(from).take(_maxSaved).toList();
    final places = {for (final (i, e) in kept.indexed) e: i};
    final json = jsonEncode({
      'tracks': [for (final e in kept) e.track.toJson()],
      if (_shuffle) 'order': [for (final e in _original) ?places[e]],
      'loop': _loop.name,
      'shuffle': _shuffle,
      if (!_forgetful) 'label': ?_label,
      'index': _index - from,
    });
    unawaited(_quietly(_library.setSetting(queueKey, json)));
    // The spot refers to a place in the saved window, so both are written together.
    _saveSpot(from);
  }

  int _savedFrom = 0;

  void _saveSpot([int? from]) {
    _savedFrom = from ?? _savedFrom;
    if (_index < _savedFrom || _index >= _savedFrom + _maxSaved) _saveQueueSoon();
    _sinceSave = Duration.zero;
    final json = jsonEncode({
      'index': _index - _savedFrom,
      'id': _forgetful ? null : _current?.track.id,
      'ms': _ended || _forgetful ? 0 : _position.value.inMilliseconds,
    });
    unawaited(_quietly(_library.setSetting(spotKey, json)));
  }

  void _restore() {
    try {
      final saved = _library.setting<String>(queueKey, '');
      if (saved.isEmpty) return;
      final j = jsonDecode(saved) as Map<String, Object?>;
      final queue = [
        for (final t in j['tracks']! as List) _Entry(Track.fromJson((t as Map).cast<String, Object?>())),
      ];
      // Never saved by this app, but a loaded backup brings its queue along.
      if (queue.any((e) => e.track.source == 'spotify')) return;
      final loop = LoopMode.values.byName(j['loop']! as String);
      final shuffle = j['shuffle']! as bool;
      final order = shuffle ? (j['order']! as List).cast<int>() : [for (var i = 0; i < queue.length; i++) i];
      if (order.toSet().length != queue.length) return;
      final original = [for (final i in order) queue[i]];
      final label = j['label'] as String?;
      var index = (j['index']! as num).toInt();
      if (queue.isNotEmpty && (index < 0 || index >= queue.length)) index = 0;

      var at = Duration.zero;
      final savedSpot = _library.setting<String>(spotKey, '');
      if (savedSpot.isNotEmpty) {
        final spot = jsonDecode(savedSpot) as Map<String, Object?>;
        final i = (spot['index']! as num).toInt();
        if (i >= 0 && i < queue.length && queue[i].track.id == spot['id']) {
          index = i;
          at = Duration(milliseconds: max(0, (spot['ms']! as num).toInt()));
        }
      }
      _loop = loop;
      _shuffle = shuffle;
      if (queue.isEmpty) return;
      _queue = queue;
      _original = original;
      _label = label;
      _park(index, at: at);
    } catch (e) {
      // A damaged note about the last session is not worth stopping for.
      debugPrint('Last queue could not be restored: $e');
    }
  }

  static Future<void> _quietly(Future<Object?> work) async {
    try {
      await work;
    } catch (e) {
      debugPrint('Player: $e');
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    if (_volumeSave != null) _saveVolume();
    if (_queueSave != null) {
      _saveQueue();
    } else if (_current != null) {
      _saveSpot();
    }
    _disposed = true;
    _ticket++;
    _want = _loaded = _pending = false;
    for (final t in [_ticker, _sleepTimer, _volumeSave, _queueSave]) {
      t?.cancel();
    }
    _life.dispose();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    await _quietly(_engine.dispose());
    await _quietly(_focus.dispose());
    _state.dispose();
    _position.dispose();
    _duration.dispose();
    _sleep.dispose();
  }
}
