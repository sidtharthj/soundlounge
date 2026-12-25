library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';

import '../core/models.dart';
import 'engine.dart';

/// just_audio on every platform, with media_kit underneath on Windows. No video output is ever
/// created: ExoPlayer gets no surface, and media_kit runs mpv with `vid=no` because no
/// VideoController is attached.
class JustAudioEngine implements AudioEngine {
  JustAudioEngine() {
    if (Platform.isWindows) {
      // Leave the sound untouched; pitch control would put a filter in the way.
      JustAudioMediaKit.pitch = false;
      JustAudioMediaKit.title = 'SoundLounge';
      JustAudioMediaKit.ensureInitialized(windows: true, linux: false);
    }
    _player = AudioPlayer(
      // DevicePlayer decides about interruptions so that it knows what the user wanted.
      handleInterruptions: false,
      handleAudioSessionActivation: false,
      // Android, macOS and media_kit can all send headers themselves.
      useProxyForRequestHeaders: false,
    );
  }

  late final AudioPlayer _player;
  bool _busy = false;
  int _loads = 0;

  @override
  Stream<EnginePhase> get phases => _player.processingStateStream.map((s) => switch (s) {
        ProcessingState.idle => EnginePhase.idle,
        ProcessingState.loading || ProcessingState.buffering => EnginePhase.buffering,
        ProcessingState.ready => EnginePhase.ready,
        ProcessingState.completed => EnginePhase.completed,
      });

  @override
  Stream<Duration> get durations => _player.durationStream.where((d) => d != null).cast<Duration>();

  @override
  Stream<Object> get errors => _player.errorStream;

  @override
  Duration get position => _player.position;

  @override
  Future<Duration?> load(EngineSource source, {Duration at = Duration.zero}) async {
    final load = ++_loads;
    if (_busy) {
      // just_audio would wait for the unfinished load; stopping gives it up at once.
      await _player.stop();
      if (load != _loads) throw PlayerInterruptedException('Replaced by a newer request');
    }
    _busy = true;

    // media_kit reports a failed open only as an event and never finishes the load.
    final failed = Completer<Duration?>();
    final errors = _player.errorStream.listen((e) {
      if (!failed.isCompleted) failed.completeError(e);
    });
    // media_kit can lose a start position given with the load, so seek afterwards there.
    final seekAfter = Platform.isWindows && at > Duration.zero;
    try {
      final loading = _player.setAudioSource(
        switch (source) {
          FileSource(:final path) => AudioSource.file(path),
          UrlSource(:final ref) => AudioSource.uri(ref.url, headers: ref.headers.isEmpty ? null : ref.headers),
          ByteSource() => _ByteAudioSource(source),
          RemoteSource() => throw const AppFailure(FailureKind.unavailable, 'This song cannot be played on this device.'),
        },
        initialPosition: seekAfter ? null : at,
      );
      final length = await Future.any([
        loading.whenComplete(() {
          if (load == _loads) _busy = false;
        }),
        failed.future,
      ]);
      if (seekAfter && load == _loads) await _player.seek(at);
      return length;
    } finally {
      await errors.cancel();
    }
  }

  @override
  Future<void> play() async {
    // just_audio's future lasts until the track ends; failures arrive through [errors].
    unawaited(_player.play().catchError((Object e) => debugPrint('Player: $e')));
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration to) => _player.seek(to);

  @override
  Future<void> setVolume(double v) => _player.setVolume(v);

  @override
  Future<void> dispose() => _player.dispose();
}

/// Serves a [ByteSource] through just_audio's loopback server.
// ignore: experimental_member_use
class _ByteAudioSource extends StreamAudioSource {
  _ByteAudioSource(this._source);
  final ByteSource _source;

  @override
  // ignore: experimental_member_use
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final ref = _source.ref;
    final total = ref.contentLength;
    if (total <= 0) {
      // ignore: experimental_member_use
      return StreamAudioResponse(
        rangeRequestsSupported: false,
        sourceLength: null,
        contentLength: null,
        offset: null,
        contentType: ref.mimeType,
        stream: _source.read(0, null),
      );
    }
    final from = start ?? 0;
    final to = min(end ?? total, total);
    RangeError.checkValidRange(from, to, total);
    // ignore: experimental_member_use
    return StreamAudioResponse(
      sourceLength: total,
      contentLength: to - from,
      offset: from,
      contentType: ref.mimeType,
      stream: _source.read(from, to),
    );
  }
}

/// Sound focus from audio_session on Android and macOS; nothing on Windows.
Future<SoundFocus> openSoundFocus() async {
  if (!Platform.isAndroid && !Platform.isMacOS) return const NoFocus();
  try {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    return _SessionFocus(session);
  } catch (e) {
    debugPrint('Sound focus is not available: $e');
    return const NoFocus();
  }
}

class _SessionFocus implements SoundFocus {
  _SessionFocus(this._session) {
    _subs = [
      _session.becomingNoisyEventStream.listen((_) => _events.add(FocusEvent.lost)),
      _session.interruptionEventStream.listen((e) => _events.add(focusEventFor(e))),
    ];
  }
  final AudioSession _session;
  final _events = StreamController<FocusEvent>.broadcast();
  late final List<StreamSubscription<void>> _subs;

  @override
  Stream<FocusEvent> get events => _events.stream;

  @override
  Future<bool> activate() => _session.setActive(true);

  @override
  Future<void> release() => _session.setActive(false);

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await _events.close();
    await release();
  }
}

@visibleForTesting
FocusEvent focusEventFor(AudioInterruptionEvent e) => switch ((e.type, e.begin)) {
      (AudioInterruptionType.duck, true) => FocusEvent.duckBegin,
      (AudioInterruptionType.duck, false) => FocusEvent.duckEnd,
      (AudioInterruptionType.pause, true) => FocusEvent.pauseBegin,
      (AudioInterruptionType.pause, false) => FocusEvent.pauseEnd,
      // Another app took over for good, or the system says not to carry on.
      (AudioInterruptionType.unknown, _) => FocusEvent.lost,
    };
