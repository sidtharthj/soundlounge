import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:soundlounge/audio/engine.dart';
import 'package:soundlounge/core/contracts.dart';
import 'package:soundlounge/core/models.dart';

Track track(String id, {int seconds = 60, String? link}) => Track(
      id: id.contains(':') ? id : 'audius:$id',
      title: id,
      artist: 'Artist',
      duration: Duration(seconds: seconds),
      link: link,
    );

/// Plays silence in fake time.
class FakeEngine implements AudioEngine {
  final _phases = StreamController<EnginePhase>.broadcast();
  final _durations = StreamController<Duration>.broadcast();
  final _errors = StreamController<Object>.broadcast();
  Timer? _timer;

  final loads = <(EngineSource, Duration)>[];
  int plays = 0, pauses = 0;

  /// What each load does: a length, an error to throw, or a completer to wait for.
  Object? Function(EngineSource source) onLoad = (_) => const Duration(seconds: 60);
  EngineSource? loaded;
  Duration length = Duration.zero;
  Duration at = Duration.zero;
  double volume = 1;
  bool playing = false;
  bool stalled = false;
  bool zeroAtEnd = false;
  bool disposed = false;

  /// The link the engine is audibly playing, if any.
  String? get heard => playing ? describe(loaded) : null;

  static String? describe(EngineSource? s) => switch (s) {
        FileSource(:final path) => path,
        UrlSource(:final ref) => ref.url.pathSegments.last,
        ByteSource(:final ref) => ref.url.pathSegments.last,
        RemoteSource(:final track) => track.id,
        null => null,
      };

  @override
  Stream<EnginePhase> get phases => _phases.stream;
  @override
  Stream<Duration> get durations => _durations.stream;
  @override
  Stream<Object> get errors => _errors.stream;
  @override
  Duration get position => at;

  void phase(EnginePhase p) => _phases.add(p);
  void fail(Object e) {
    playing = false;
    _errors.add(e);
  }

  @override
  Future<Duration?> load(EngineSource source, {Duration at = Duration.zero}) async {
    loads.add((source, at));
    var result = onLoad(source);
    if (result is Completer<Duration?>) result = await result.future;
    if (result is Exception) throw result;
    loaded = source;
    length = (result as Duration?) ?? const Duration(seconds: 60);
    this.at = at;
    _phases.add(EnginePhase.ready);
    return result;
  }

  @override
  Future<void> play() async {
    plays++;
    playing = true;
    _timer ??= Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!playing || stalled) return;
      at += const Duration(milliseconds: 50);
      if (at >= length) end();
    });
  }

  /// The engine says the track is over, wherever it is.
  void end() {
    playing = false;
    at = zeroAtEnd ? Duration.zero : at;
    _phases.add(EnginePhase.completed);
  }

  @override
  Future<void> pause() async {
    pauses++;
    playing = false;
  }

  @override
  Future<void> seek(Duration to) async => at = to;
  @override
  Future<void> setVolume(double v) async => volume = v;
  @override
  Future<void> dispose() async {
    disposed = true;
    _timer?.cancel();
  }
}

class FakeFocus implements SoundFocus {
  final _events = StreamController<FocusEvent>.broadcast();
  bool grant = true;

  /// What was asked for, in order.
  final calls = <String>[];
  void send(FocusEvent e) => _events.add(e);
  @override
  Stream<FocusEvent> get events => _events.stream;
  @override
  Future<bool> activate() async {
    calls.add('activate');
    return grant;
  }

  @override
  Future<void> release() async => calls.add('release');
  @override
  Future<void> dispose() async => calls.add('dispose');
}

class FakeSource implements MusicSource {
  FakeSource(this.key);
  @override
  final String key;
  final resolved = <String>[];
  final reads = <(int, int?)>[];

  /// Per native id: an [AppFailure] to throw, or a completer to wait for.
  final answers = <String, Object>{};
  Object? readError;

  @override
  Future<AudioStreamRef> resolveAudio(String trackId) async {
    resolved.add(trackId);
    final id = trackId.substring(trackId.indexOf(':') + 1);
    final answer = answers[id];
    if (answer is Completer<void>) await answer.future;
    if (answer is AppFailure) throw answer;
    return AudioStreamRef(
      url: Uri.parse('https://example.org/$id'),
      mimeType: 'audio/mpeg',
      contentLength: 1000,
      bitrate: 128000,
    );
  }

  @override
  Stream<List<int>> readAudio(AudioStreamRef ref, {int start = 0, int? end}) {
    reads.add((start, end));
    return readError != null ? Stream.error(readError!) : Stream.value([1, 2, 3]);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeRegistry implements SourceRegistry {
  final sources = {for (final k in ['audius', 'archive', 'other', 'youtube']) k: FakeSource(k)};
  FakeSource get audius => sources['audius']!;

  /// Read through the app instead of being fetched by the engine.
  FakeSource get other => sources['other']!;
  @override
  List<MusicSource> get all => sources.values.toList();
  @override
  MusicSource of(String trackId) => sources[trackId.split(':').first]!;
  @override
  MusicSource? forLink(String link) => null;
}

class FakeLibrary extends ChangeNotifier implements Library {
  FakeLibrary([Map<String, Object>? settings]) : settings = settings ?? {};
  final Map<String, Object> settings;
  final local = <String, String>{};
  final recents = <String>[];

  @override
  String? localPath(String trackId) => local[trackId];
  @override
  Future<void> addRecent(Track t) async => recents.add(t.title);
  @override
  T setting<T extends Object>(String key, T fallback) => (settings[key] as T?) ?? fallback;
  @override
  Future<void> setSetting(String key, Object value) async => settings[key] = value;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
