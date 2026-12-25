/// Sends each song to the engine that can play it, and passes on only that engine's news.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'engine.dart';

class RoutingEngine implements AudioEngine {
  /// [remotes] by track source, for example 'youtube' and 'spotify'.
  RoutingEngine(this._local, this._remotes) : _active = _local {
    for (final e in {_local, ..._remotes.values}) {
      _subs
        ..add(e.phases.listen((v) => _pass(e, _phases, v)))
        ..add(e.durations.listen((v) => _pass(e, _durations, v)))
        ..add(e.errors.listen((v) => _pass(e, _errors, v)));
    }
  }

  final AudioEngine _local;
  final Map<String, AudioEngine> _remotes;
  AudioEngine _active;
  final _subs = <StreamSubscription<Object?>>[];
  final _phases = StreamController<EnginePhase>.broadcast(sync: true);
  final _durations = StreamController<Duration>.broadcast(sync: true);
  final _errors = StreamController<Object>.broadcast(sync: true);
  double _volume = 1;
  int _loads = 0;

  void _pass<T>(AudioEngine from, StreamController<T> to, T value) {
    if (from == _active && !to.isClosed) to.add(value);
  }

  @override
  Stream<EnginePhase> get phases => _phases.stream;
  @override
  Stream<Duration> get durations => _durations.stream;
  @override
  Stream<Object> get errors => _errors.stream;
  @override
  Duration get position => _active.position;

  @override
  Future<Duration?> load(EngineSource source, {Duration at = Duration.zero}) async {
    final load = ++_loads;
    final next = source is RemoteSource ? _remotes[source.track.source] ?? _local : _local;
    if (next != _active) {
      final old = _active;
      _active = next;
      // Two players must never be heard at once.
      await _quietly(old.pause());
      // The volume may change while waiting, so it is read only now.
      await _quietly(next.setVolume(_volume));
      // Passing on an overtaken load now would push the newer song out again.
      if (load != _loads) throw StateError('Replaced by a newer request');
    }
    return next.load(source, at: at);
  }

  @override
  Future<void> play() => _active.play();
  @override
  Future<void> pause() => _active.pause();
  @override
  Future<void> seek(Duration to) => _active.seek(to);
  @override
  Future<void> setVolume(double v) {
    _volume = v;
    return _active.setVolume(v);
  }

  static Future<void> _quietly(Future<void> work) async {
    try {
      await work.timeout(const Duration(seconds: 5));
    } catch (e) {
      debugPrint('Engine: $e');
    }
  }

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    // Side by side: the app is closing, and a slow one must not keep Spotify from being stopped.
    await Future.wait([for (final e in {_local, ..._remotes.values}) _quietly(e.dispose())]);
    await _phases.close();
    await _durations.close();
    await _errors.close();
  }
}
