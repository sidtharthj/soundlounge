import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soundlounge/audio/device_player.dart';
import 'package:soundlounge/audio/engine.dart';
import 'package:soundlounge/audio/routing_engine.dart';
import 'package:soundlounge/core/contracts.dart';
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/spotify/doorway.dart';
import 'package:soundlounge/spotify/spotify_api.dart';
import 'package:soundlounge/spotify/spotify_auth.dart';
import 'package:soundlounge/spotify/spotify_engine.dart';
import 'package:soundlounge/spotify/spotify_link.dart';

import '../ui/fakes.dart' show FakeLibrary, FakeSources;
import 'fakes.dart';

const minute = Duration(minutes: 1);
Duration s(num n) => Duration(milliseconds: (n * 1000).round());

Track track(String id, [int seconds = 200]) =>
    Track(id: 'spotify:$id', title: 'Song $id', artist: 'Marlo Finch', duration: Duration(seconds: seconds));

/// A Spotify app on some device, obeying commands and playing in fake time.
class FakeConnect {
  FakeConnect(this.time);
  final FakeAsync time;
  List<Map<String, Object?>> devices = [device('pc', 'Computer', active: true)];
  String? item;
  bool playing = false;
  int volume = 40;
  Duration _at = Duration.zero, _since = Duration.zero;
  int length = 200;

  /// What Spotify goes on with after a song, when it does.
  String? autoplay;

  /// Plays the same recording under another id.
  final Map<String, String> releases = {};
  final List<String> log = [];
  http.Response? Function(String method, String path)? before;
  bool offline = false;
  Duration latency = const Duration(milliseconds: 80);

  static Map<String, Object?> device(String id, String type, {bool active = false}) =>
      {'id': id, 'name': 'My $id', 'type': type, 'is_active': active, 'is_restricted': false, 'supports_volume': true};

  Duration get progress {
    var p = playing ? _at + (time.elapsed - _since) : _at;
    if (p >= Duration(seconds: length)) {
      p = Duration.zero;
      _at = p;
      _since = time.elapsed;
      playing = autoplay != null;
      item = autoplay ?? item;
    }
    return p;
  }

  void set({String? item, bool? playing, Duration? at}) {
    _at = at ?? progress;
    _since = time.elapsed;
    this.item = item ?? this.item;
    this.playing = playing ?? this.playing;
  }

  int count(String what) => log.where((l) => l.startsWith(what)).length;

  static http.Response _json(int status, [Object? body]) =>
      http.Response(body == null ? '' : jsonEncode(body), status, headers: {'content-type': 'application/json'});
  static http.Response refuse(int status, String reason, [String message = 'Player command failed']) =>
      _json(status, {'error': {'status': status, 'message': message, 'reason': reason}});

  Future<http.Response> call(http.Request r) async {
    await Future<void>.delayed(latency);
    if (offline) throw http.ClientException('no route');
    final path = r.url.path.replaceFirst('/v1/me/player', ''), q = r.url.queryParameters;
    log.add('${r.method} $path${q.entries.where((e) => e.key != 'device_id').map((e) => ' ${e.value}').join()}');
    if (before?.call(r.method, path) case final a?) return a;
    progress; // lets a finished song end first
    if (r.method == 'GET' && path == '/devices') return _json(200, {'devices': devices});
    if (r.method == 'GET') {
      if (item == null) return _json(204);
      final id = releases[item] ?? item!;
      return _json(200, {
        'device': {...devices.first, 'volume_percent': volume},
        'is_playing': playing,
        'progress_ms': progress.inMilliseconds,
        'item': songJson(id, name: 'Song $item', ms: length * 1000),
      });
    }
    if (q['device_id'] case final d? when !devices.any((x) => x['id'] == d)) return refuse(404, 'NO_ACTIVE_DEVICE', 'Device not found');
    switch (path) {
      case '/play':
        final j = jsonDecode(r.body) as Map;
        final uris = j['uris'] as List;
        expect(uris, hasLength(1), reason: 'one song at a time, so our queue stays in charge');
        set(item: '${uris.single}'.split(':').last, playing: true, at: Duration(milliseconds: j['position_ms'] as int));
      case '/pause':
        if (!playing) return refuse(403, 'UNKNOWN', 'Player command failed: Restriction violated');
        set(playing: false);
      case '/seek':
        set(at: Duration(milliseconds: int.parse(q['position_ms']!)));
      case '/volume':
        volume = int.parse(q['volume_percent']!);
      case '':
        devices.sort((a, b) => a['id'] == ((jsonDecode(r.body) as Map)['device_ids'] as List).single ? -1 : 1);
    }
    return _json(204);
  }
}

class Silent implements AudioEngine {
  final List<String> calls = [];
  @override
  Stream<EnginePhase> get phases => const Stream.empty();
  @override
  Stream<Duration> get durations => const Stream.empty();
  @override
  Stream<Object> get errors => const Stream.empty();
  @override
  Duration get position => Duration.zero;
  @override
  Future<Duration?> load(EngineSource source, {Duration at = Duration.zero}) async => null;
  @override
  Future<void> play() async => calls.add('play');
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> seek(Duration to) async {}
  @override
  Future<void> setVolume(double v) async {}
  @override
  Future<void> dispose() async {}
}

class Bench {
  Bench(this.time) : connect = FakeConnect(time) {
    final client = MockClient(connect.call);
    final auth = SpotifyAuth(
      secrets: MemorySecrets()
        ..all['spotify.clientId'] = clientId
        ..all['spotify.tokens'] = jsonEncode({'access': 'a', 'refresh': 'r', 'until': DateTime(2100).millisecondsSinceEpoch}),
      client: client,
      doorway: LoopbackDoorway.new,
      openBrowser: (_) async => true,
    )..restore();
    engine = SpotifyEngine(
      api: SpotifyApi(auth, client, now: () => DateTime(2026).add(time.elapsed)),
      openSpotify: () async {
        opened++;
        return canOpen;
      },
      localType: 'Computer',
      elapsed: () => time.elapsed,
    );
    engine.phases.listen(phases.add);
    engine.errors.listen(errors.add);
    time.flushMicrotasks();
  }
  final FakeAsync time;
  final FakeConnect connect;
  late final SpotifyEngine engine;
  final phases = <EnginePhase>[], errors = <Object>[];
  int opened = 0;
  bool canOpen = true;
  Object? failure;

  void run(Future<Object?> f, [Duration wait = const Duration(seconds: 2)]) {
    failure = null;
    f.then<void>((_) {}, onError: (Object e) {
      failure = e;
    });
    time.elapse(wait);
  }

  void start(String id, {Duration at = Duration.zero, int seconds = 200}) {
    connect.length = seconds;
    run(engine.load(RemoteSource(track(id, seconds)), at: at).then((_) => engine.play()));
  }
}

void bench(String what, void Function(FakeAsync time, Bench b) body) => test(what, () {
      FakeAsync().run((time) {
        final b = Bench(time);
        body(time, b);
        b.engine.dispose();
        time.elapse(const Duration(seconds: 5));
        expect(time.pendingTimers, isEmpty);
      });
    });

void main() {
  bench('starts a song where asked and follows it with few questions', (time, b) {
    b.start('a', at: s(30));
    expect(b.failure, isNull);
    expect(b.phases, [EnginePhase.buffering, EnginePhase.buffering, EnginePhase.ready]);
    expect(b.engine.position.inMilliseconds, closeTo(b.connect.progress.inMilliseconds, 150));
    final before = b.connect.count('GET ');
    time.elapse(minute);
    expect(b.connect.count('GET ') - before, inInclusiveRange(10, 13));
    expect(b.engine.position.inMilliseconds, closeTo(b.connect.progress.inMilliseconds, 150));
    expect(b.connect.count('PUT'), 1);
  });

  bench('asks nothing while paused, and goes on from the same place', (time, b) {
    b.start('a');
    time.elapse(s(20));
    b.run(b.engine.pause());
    final at = b.engine.position, n = b.connect.log.length;
    time.elapse(const Duration(hours: 1));
    expect(b.connect.log, hasLength(n));
    expect(b.engine.position, at);
    b.run(b.engine.play());
    expect(b.connect.playing, isTrue);
    expect((b.connect.progress - at).inMilliseconds, inInclusiveRange(0, 2100));
  });

  bench('notices the end within a second', (time, b) {
    b.start('a', seconds: 60);
    time.elapse(s(58.8));
    expect(b.phases.last, EnginePhase.completed);
    expect(b.engine.position, s(60));
    b.run(b.engine.pause());
    expect(b.connect.count('PUT /pause'), 0, reason: 'nothing is playing any more');
  });

  bench('stops what Spotify plays by itself after the song', (time, b) {
    b.connect.autoplay = 'surprise';
    b.start('a', seconds: 60);
    time.elapse(s(59));
    expect(b.phases.last, EnginePhase.completed);
    expect(b.connect.playing, isTrue);
    b.run(b.engine.pause());
    expect(b.connect.playing, isFalse);
  });

  bench('a repeating song in Spotify still counts as finished', (time, b) {
    b.connect.autoplay = 'a';
    b.start('a', seconds: 60);
    time.elapse(s(59));
    expect(b.phases.last, EnginePhase.completed);
  });

  bench('steps back when the user plays something else there', (time, b) {
    b.start('a');
    time.elapse(s(20));
    b.connect.set(item: 'theirs', at: Duration.zero);
    time.elapse(s(6));
    expect(b.phases.last, EnginePhase.idle);
    final n = b.connect.log.length;
    b.run(b.engine.pause(), minute);
    expect(b.connect.log, hasLength(n), reason: 'their music is left alone');
    expect(b.connect.playing, isTrue);
    b.run(b.engine.play());
    expect(b.connect.item, 'a');
    expect(b.phases.last, EnginePhase.ready);
  });

  bench('follows a pause, a jump and a resume made in Spotify', (time, b) {
    b.start('a');
    b.connect.set(at: s(100));
    time.elapse(s(6));
    expect(b.engine.position.inSeconds, inInclusiveRange(104, 107));
    b.connect.set(playing: false);
    time.elapse(s(6));
    expect(b.phases.last, EnginePhase.idle);
    final n = b.connect.log.length;
    time.elapse(minute);
    expect(b.connect.log, hasLength(n));
    b.connect.set(playing: true, at: s(150));
    b.run(b.engine.play());
    expect(b.connect.count('PUT'), 1, reason: 'it was already playing');
    expect(b.phases.last, EnginePhase.ready);
    expect(b.engine.position.inSeconds, inInclusiveRange(150, 153));
  });

  bench('one empty answer is not believed, two are', (time, b) {
    b.start('a');
    var empty = 1;
    b.connect.before = (m, p) => m == 'GET' && p == '' && empty-- > 0 ? http.Response('', 204) : null;
    time.elapse(s(10));
    expect(b.phases.last, EnginePhase.ready);
    empty = 9;
    time.elapse(s(10));
    expect(b.phases.last, EnginePhase.idle);
  });

  bench('jumps, also before the song has started', (time, b) {
    b.start('a');
    b.run(b.engine.seek(s(120)));
    expect(b.connect.progress.inSeconds, inInclusiveRange(120, 122));
    expect(b.engine.position.inSeconds, inInclusiveRange(120, 122));
    b.engine.pause();
    b.engine.seek(s(50));
    b.run(b.engine.play());
    expect(b.connect.progress.inSeconds, inInclusiveRange(50, 52));
  });

  bench('the last of many quick requests wins', (time, b) {
    b.start('a');
    for (final id in ['b', 'c', 'd']) {
      b.engine.pause();
      b.engine.load(RemoteSource(track(id))).then((_) => b.engine.play()).ignore();
      time.elapse(s(0.03));
    }
    time.elapse(s(3));
    expect(b.connect.item, 'd');
    expect(b.phases.last, EnginePhase.ready);
    b.engine.play();
    b.engine.pause();
    time.elapse(s(3));
    expect(b.connect.playing, isFalse);
  });

  bench('accepts another release of the same song', (time, b) {
    b.connect.releases['a'] = 'a2';
    b.start('a');
    expect(b.phases.last, EnginePhase.ready);
    time.elapse(s(20));
    expect(b.phases.last, EnginePhase.ready);
  });

  group('devices', () {
    bench('the active one first, then this computer, never a sleeping speaker', (time, b) {
      b.connect.devices = [FakeConnect.device('tv', 'TV'), FakeConnect.device('pc', 'Computer')];
      b.start('a');
      expect(b.failure, isNull);
      expect(b.opened, 0);
    });

    bench('opens Spotify and waits for it', (time, b) {
      b.connect.devices = [FakeConnect.device('tv', 'TV')];
      b.start('a');
      expect(b.opened, 1);
      b.connect.devices = [FakeConnect.device('pc', 'Computer')];
      time.elapse(s(4));
      expect(b.phases.last, EnginePhase.ready);
    });

    bench('explains when there is nothing to play on', (time, b) {
      b.connect.devices = [];
      b.run(b.engine.load(RemoteSource(track('a'))), s(25));
      expect(b.failure, isA<AppFailure>().having((f) => f.message, 'message', contains('not ready')));
      b.canOpen = false;
      b.run(b.engine.load(RemoteSource(track('a'))));
      expect(b.failure, isA<AppFailure>().having((f) => f.message, 'message', contains('not open anywhere')));
    });

    bench('a device that has gone is looked for once more', (time, b) {
      b.start('a');
      b.run(b.engine.pause());
      b.connect.devices = [FakeConnect.device('laptop', 'Computer')];
      b.run(b.engine.play());
      expect(b.failure, isNull);
      expect(b.phases.last, EnginePhase.ready);
    });

    bench('a chosen device is used, and the music moves to it', (time, b) {
      b.connect.devices.add(FakeConnect.device('kitchen', 'Speaker'));
      b.start('a');
      b.run(b.engine.choose(const SpotifyDevice(id: 'kitchen', name: 'My kitchen', type: 'Speaker')));
      expect(b.connect.devices.first['id'], 'kitchen');
      time.elapse(s(3));
      expect(b.phases.last, EnginePhase.ready);
      b.run(b.engine.pause());
      b.connect.devices.removeAt(0);
      b.run(b.engine.play(), s(25));
      expect(b.failure, isA<AppFailure>().having((f) => f.message, 'message', contains('My kitchen')));
    });
  });

  group('refusals', () {
    void refused(String what, http.Response r, FailureKind kind, String says) => bench(what, (time, b) {
          b.connect.before = (m, p) => p == '/play' ? r : null;
          b.start('a');
          expect(b.failure, isA<AppFailure>().having((f) => f.kind, 'kind', kind).having((f) => f.message, 'message', contains(says)));
        });
    refused('no Premium', FakeConnect.refuse(403, 'PREMIUM_REQUIRED'), FailureKind.blocked, 'Premium');
    refused('not this song', FakeConnect.refuse(403, 'UNKNOWN'), FailureKind.blocked, 'refused to play');
    refused('no device', FakeConnect.refuse(404, 'NO_ACTIVE_DEVICE'), FailureKind.unavailable, 'No Spotify device');
    refused('too many requests', http.Response('', 429, headers: {'retry-after': '30'}), FailureKind.rateLimited, 'break');

    bench('a song that never starts is reported', (time, b) {
      b.connect.before = (m, p) => p == '/play' ? http.Response('', 204) : null;
      b.start('a');
      time.elapse(s(15));
      expect(b.errors.single, isA<AppFailure>().having((f) => f.message, 'message', contains('did not start')));
      final n = b.connect.log.length;
      time.elapse(minute);
      expect(b.connect.log, hasLength(n));
    });

    bench('a short loss of connection is not worth a word, a long one is', (time, b) {
      b.start('a');
      b.connect.offline = true;
      time.elapse(s(12));
      b.connect.offline = false;
      time.elapse(s(10));
      expect(b.errors, isEmpty);
      expect(b.phases.last, EnginePhase.ready);
      b.connect.offline = true;
      time.elapse(minute);
      expect(b.errors.single, isA<AppFailure>().having((f) => f.kind, 'kind', FailureKind.offline));
    });

    bench('a break that Spotify asks for is kept, and the song goes on', (time, b) {
      b.start('a');
      var once = true;
      b.connect.before = (m, p) {
        if (!once) return null;
        once = false;
        return http.Response('', 429, headers: {'retry-after': '30'});
      };
      time.elapse(s(6));
      final n = b.connect.log.length;
      time.elapse(s(28));
      expect(b.connect.log, hasLength(n));
      time.elapse(s(10));
      expect(b.connect.log.length, greaterThan(n));
      expect(b.errors, isEmpty);
      expect(b.engine.position.inMilliseconds, closeTo(b.connect.progress.inMilliseconds, 200));
    });
  });

  bench('volume moves from where Spotify was, and is never pushed on its own', (time, b) {
    b.engine.setVolume(1);
    b.start('a');
    time.elapse(s(10));
    expect(b.connect.volume, 40);
    b.engine.setVolume(0.75);
    b.engine.setVolume(0.5);
    time.elapse(s(1));
    expect(b.connect.volume, 20);
    expect(b.connect.count('PUT /volume'), 1);
    time.elapse(s(6));
    b.engine.setVolume(0.75);
    time.elapse(s(1));
    expect(b.connect.volume, 30);
    b.connect.volume = 60; // changed in Spotify
    time.elapse(s(6));
    b.engine.setVolume(0.375);
    time.elapse(s(1));
    expect(b.connect.volume, 30);
  });

  bench('a second pause waits until the first has arrived', (time, b) {
    b.start('a');
    b.connect.latency = s(2);
    var quiet = false;
    b.engine.pause().ignore();
    b.engine.pause().then((_) => quiet = true);
    time.elapse(s(1));
    expect((quiet, b.connect.playing), (false, true));
    time.elapse(s(2));
    expect((quiet, b.connect.playing), (true, false));
  });

  test('works under the real player: next song, other sources, a pause from outside', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    FakeAsync().run((time) {
      final b = Bench(time), local = Silent();
      final player = DevicePlayer(
          sources: FakeSources(), library: FakeLibrary(), engine: RoutingEngine(local, {'spotify': b.engine}));
      b.connect.length = 60;
      player.playAll([track('a', 60), track('b', 60)]);
      time.elapse(s(3));
      expect(player.state.value.status, PlayerStatus.playing);
      expect(player.duration.value, s(60));
      time.elapse(s(60));
      expect(b.connect.item, 'b');
      expect(player.state.value.index, 1);
      expect(player.state.value.status, PlayerStatus.playing);

      b.connect.set(playing: false);
      time.elapse(s(6));
      expect(player.state.value.status, PlayerStatus.paused);
      player.toggle();
      time.elapse(s(3));
      expect(player.state.value.status, PlayerStatus.playing);
      expect(b.connect.playing, isTrue);

      time.elapse(minute);
      expect(player.state.value.status, PlayerStatus.paused, reason: 'the queue is over');
      expect(b.connect.playing, isFalse);
      player.dispose();
      time.elapse(s(10));
    });
  });
}
