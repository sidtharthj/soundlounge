import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import 'package:soundlounge/audio/engine.dart';
import 'package:soundlounge/audio/routing_engine.dart';

import 'fakes.dart';

/// Takes its time to pause.
class SlowPause extends FakeEngine {
  Completer<void>? gate;
  @override
  Future<void> pause() async {
    await gate?.future;
    await super.pause();
  }
}

class _NeverCloses extends FakeEngine {
  @override
  Future<void> dispose() => Completer<void>().future;
}

void main() {
  late SlowPause local, youtube;
  late FakeEngine spotify;
  late RoutingEngine all;
  final heard = <Object>[];
  const file = FileSource('/a.mp3');
  RemoteSource remote(String id) => RemoteSource(track(id));

  setUp(() {
    heard.clear();
    all = RoutingEngine(local = SlowPause(), {'youtube': youtube = SlowPause(), 'spotify': spotify = FakeEngine()});
    all.phases.listen(heard.add);
    all.durations.listen(heard.add);
    all.errors.listen(heard.add);
  });
  tearDown(() async {
    await all.dispose();
    expect([local, youtube, spotify].every((e) => e.disposed), isTrue);
  });

  test('each song goes to its own engine; unknown ones to the local engine', () async {
    await all.load(file);
    await all.load(remote('youtube:v'), at: const Duration(seconds: 5));
    await all.load(remote('spotify:v'));
    await all.load(remote('other:v'));
    expect([local.loads.length, youtube.loads.length, spotify.loads.length], [2, 1, 1]);
    expect(youtube.loads.single.$2.inSeconds, 5);
  });

  test('only the active engine is heard', () async {
    await all.load(remote('youtube:v'));
    await pumpEventQueue();
    heard.clear();
    for (final e in [local, spotify]) {
      e
        ..phase(EnginePhase.completed)
        ..fail('late');
    }
    await pumpEventQueue();
    expect(heard, isEmpty);
    youtube.at = const Duration(seconds: 9);
    expect(all.position.inSeconds, 9);
    youtube
      ..phase(EnginePhase.buffering)
      ..fail('no');
    await pumpEventQueue();
    expect(heard, [EnginePhase.buffering, 'no']);
  });

  test('the old engine is paused before the new one loads, and the volume comes along', () async {
    await all.setVolume(0.3);
    await all.load(file);
    await all.play();
    final gate = local.gate = Completer();
    final loading = all.load(remote('spotify:v'));
    await pumpEventQueue();
    expect(spotify.loads, isEmpty);
    await all.setVolume(0.2);
    gate.complete();
    await loading;
    expect((local.playing, spotify.volume, local.volume), (false, 0.2, 0.3));
    await all.play();
    expect((local.playing, spotify.playing), (false, true));
    final pauses = spotify.pauses;
    await all.load(remote('spotify:w'));
    expect(spotify.pauses, pauses, reason: 'the same engine is not switched');
  });

  test('an overtaken switch does not load its song over the newer one', () async {
    final gate = local.gate = Completer();
    final first = expectLater(all.load(remote('youtube:old')), throwsStateError);
    await all.load(remote('youtube:new'));
    gate.complete();
    await first;
    expect(FakeEngine.describe(youtube.loaded), 'youtube:new');
    expect(youtube.loads, hasLength(1));
  });

  test('closing does not wait for one engine before stopping the others', () {
    fakeAsync((time) {
      final stuck = _NeverCloses(), other = FakeEngine();
      final routes = RoutingEngine(stuck, {'spotify': other});
      unawaited(routes.dispose());
      time.flushMicrotasks();
      expect(other.disposed, isTrue);
      time.elapse(const Duration(seconds: 6));
    });
  });

  test('an old engine that never answers does not hold up the next song', () {
    fakeAsync((time) {
      local.gate = Completer();
      unawaited(all.load(remote('spotify:v')));
      time.elapse(const Duration(seconds: 6));
      expect(spotify.loads, hasLength(1));
    });
    local.gate = null;
  });
}
