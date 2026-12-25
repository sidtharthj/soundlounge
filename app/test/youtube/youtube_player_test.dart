import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import 'package:soundlounge/audio/engine.dart';
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/youtube/web_view.dart';
import 'package:soundlounge/youtube/youtube_player.dart';

/// Behaves like the page: answers a cue, and says what the test tells it to.
class FakeWeb implements PlayerWeb {
  FakeWeb(this._tell);
  final void Function(Map<String, Object?>) _tell;
  final scripts = <String>[];
  int gen = 0;
  int? cueError;
  bool closed = false, silent = false;

  void state(int s, {num t = 0, num d = 200, int? g}) => _tell({'e': 'state', 's': s, 't': t, 'd': d, 'g': g ?? gen});
  void tell(String e, [Object? c]) => _tell({'e': e, 'c': c, 'g': gen});

  @override
  Future<void> run(String script) async {
    scripts.add(script);
    final cue = RegExp(r'^cue\((\d+)').firstMatch(script);
    if (cue == null || silent) return;
    gen = int.parse(cue.group(1)!);
    scheduleMicrotask(() => cueError == null ? state(5) : tell('error', cueError));
  }

  @override
  Widget build() => const SizedBox();
  @override
  Future<void> close() async => closed = true;
}

const song = Track(id: 'youtube:abcdefghijk', title: 't', artist: 'a', duration: Duration(seconds: 200));
const source = RemoteSource(song);

class Rig {
  Rig(this.time) {
    player.phases.listen(phases.add);
    player.errors.listen(errors.add);
  }
  final FakeAsync time;
  final webs = <FakeWeb>[];
  final phases = <EnginePhase>[];
  final errors = <Object>[];
  void Function(FakeWeb web)? prepare;
  late final player = YouTubePlayer(open: (tell) async {
    final web = FakeWeb(tell);
    webs.add(web);
    prepare?.call(web);
    scheduleMicrotask(() => web.tell('ready'));
    return web;
  });
  FakeWeb get web => webs.last;

  /// The error, or null when the song was made ready.
  Object? load([EngineSource from = source, Duration at = Duration.zero]) {
    Object? error;
    player.load(from, at: at).then<void>((_) {}, onError: (Object e) {
      error = e;
    });
    time.flushMicrotasks();
    player.visible = true;
    time.elapse(const Duration(seconds: 30));
    return error;
  }

  void start() {
    expect(load(), isNull);
    player.play();
    web.state(1);
    time.elapse(const Duration(seconds: 3));
    phases.clear();
    web.scripts.clear();
  }

  void wait([int ms = 1000]) => time.elapse(Duration(milliseconds: ms));
}

void main() {
  void check(String name, void Function(Rig r) body) => test(name, () => fakeAsync((t) => body(Rig(t))));

  check('nothing is opened until a song is loaded, and loading does not play', (r) {
    expect((r.webs.length, r.player.active.value), (0, false));
    expect(r.load(source, const Duration(seconds: 7)), isNull);
    expect(r.player.active.value, isTrue);
    expect(r.web.scripts.last, 'cue(1, "abcdefghijk", 7.0)');
    expect(r.web.scripts.where((s) => s.contains('playVideo')), isEmpty);
    expect(r.player.position, const Duration(seconds: 7));
  });

  check('an id that is not one never reaches the page', (r) {
    const bad = RemoteSource(Track(id: 'youtube:");alert("', title: '', artist: '', duration: Duration.zero));
    expect(r.load(bad), isA<AppFailure>());
    expect(r.webs, isEmpty);
  });

  check('an advert first: buffering, then the song, then its length and place', (r) {
    r.load();
    final lengths = <Duration>[];
    r.player.durations.listen(lengths.add);
    r.player.play();
    r.web.state(-1, d: 0);
    r.wait(40000);
    expect(r.phases, [EnginePhase.buffering]);
    expect(r.errors, isEmpty);
    r.web.state(1);
    r.web.state(1, t: 12.5);
    expect(r.phases, [EnginePhase.buffering, EnginePhase.ready]);
    expect(lengths.last, const Duration(seconds: 200));
    expect(r.player.position.inMilliseconds, closeTo(12500, 60));
  });

  check('paused and resumed on YouTube\'s own controls', (r) {
    r.start();
    r.web.state(2, t: 9);
    r.wait();
    expect(r.phases, [EnginePhase.idle]);
    r.web.state(1, t: 9);
    expect(r.phases, [EnginePhase.idle, EnginePhase.ready]);
    expect(r.web.scripts, isEmpty, reason: 'it already happened');
  });

  check('our own pause and play cause no echo', (r) {
    r.start();
    r.player.pause();
    r.web.state(1, t: 4); // still on its way
    r.web.state(2, t: 4);
    r.wait();
    r.player.play();
    r.web.state(2, t: 4); // late
    r.web.state(3, t: 4);
    r.web.state(1, t: 4);
    r.wait();
    expect(r.phases, isNot(contains(EnginePhase.idle)));
    expect(r.web.scripts, ['p.pauseVideo()', 'p.pauseVideo()', 'p.playVideo()']);
  });

  check('seeking on the picture is not a pause', (r) {
    r.start();
    r.web.state(2, t: 9);
    r.wait(100);
    r.web.state(3, t: 90);
    r.web.state(1, t: 90);
    r.wait();
    expect(r.phases, isNot(contains(EnginePhase.idle)));
  });

  check('the end is reported once, without a pause before it', (r) {
    r.start();
    r.web.state(2, t: 200);
    r.web.state(0, t: 200);
    r.wait();
    expect(r.phases, [EnginePhase.completed]);
  });

  check('hidden means paused, and it neither starts nor resumes there', (r) {
    r.start();
    r.player.visible = false;
    expect(r.phases, [EnginePhase.idle]);
    expect(r.web.scripts, ['p.pauseVideo()']);
    r.web.state(2);
    r.wait();
    r.player.play();
    expect(r.phases, [EnginePhase.idle, EnginePhase.idle]);
    r.web.state(1); // whatever the reason
    expect(r.web.scripts, ['p.pauseVideo()', 'p.pauseVideo()']);
    r.player.visible = true;
    r.wait();
    expect(r.web.scripts, hasLength(2), reason: 'the user presses play');
  });

  check('refusals at load are plain and take the picture away', (r) {
    for (final code in [2, 5, 100, 101, 150, 153, 999]) {
      r.prepare = (w) => w.cueError = code;
      if (r.webs.isNotEmpty) r.web.cueError = code;
      final e = r.load();
      expect(e, isA<AppFailure>(), reason: '$code');
      expect((e! as AppFailure).message, endsWith('.'));
      expect(r.player.active.value, isFalse);
    }
    expect(r.webs, hasLength(1));
    r.web.cueError = null;
    expect(r.load(), isNull);
  });

  check('an error while playing', (r) {
    r.start();
    r.web.tell('error', 150);
    expect((r.errors.single as AppFailure).kind, FailureKind.unavailable);
    r.start();
    r.web.tell('crash');
    r.wait();
    expect((r.errors.length, r.web.closed), (2, true));
    expect(r.load(), isNull, reason: 'a new one is opened');
    expect(r.webs, hasLength(2));
  });

  check('no answer', (r) {
    r.prepare = (w) => w.silent = true;
    expect((r.load()! as AppFailure).kind, FailureKind.offline);
    r.wait();
    expect(r.web.closed, isTrue);
  });

  check('the newest load wins, and old news is ignored', (r) {
    r.start();
    r.player.load(source).ignore();
    r.time.flushMicrotasks();
    final old = r.web.gen;
    expect(r.load(), isNull);
    r.player.play();
    r.web.state(1);
    r.phases.clear();
    r.web.state(0, g: old);
    r.web._tell({'e': 'error', 'c': 150, 'g': old});
    expect(r.phases, isEmpty);
    expect(r.errors, isEmpty);
  });

  check('the browser goes after a rest, and play brings the song back where it was', (r) {
    r.start();
    r.web.state(1, t: 60);
    r.player.pause();
    r.web.state(2, t: 60);
    r.wait(YouTubePlayer.restAfter.inMilliseconds + 1000);
    expect((r.web.closed, r.player.active.value), (true, false));
    r.player.play();
    r.time.flushMicrotasks();
    r.player.visible = true;
    r.wait();
    expect(r.webs, hasLength(2));
    expect(r.web.scripts, contains(startsWith('cue(2, "abcdefghijk", 60')));
    expect(r.web.scripts.last, 'p.playVideo()');
  });

  check('a pause during that wait is respected', (r) {
    r.start();
    r.player.pause();
    r.wait(YouTubePlayer.restAfter.inMilliseconds + 1000);
    r.player.play();
    r.player.pause();
    r.time.flushMicrotasks();
    r.player.visible = true;
    r.wait(5000);
    expect(r.web.scripts, isNot(contains('p.playVideo()')));
  });

  check('times that make no sense are ignored', (r) {
    r.start();
    r.wait(100);
    final before = r.player.position;
    for (final t in [double.infinity, double.nan, -5, 1e300]) {
      r.web.state(1, t: t);
      r.web.state(1, t: 5, d: t);
    }
    expect(r.player.position - before, lessThan(const Duration(seconds: 1)));
  });

  test('sign-in outcome', () {
    expect(signInOutcome('http://www.youtube.com/'), isNull);
    expect(signInOutcome('https://www.youtube.com/'), isTrue);
    expect(signInOutcome('https://accounts.google.com/v3/signin/rejected?continue=x'), isFalse);
    expect(signInOutcome('https://accounts.google.com/v3/signin/identifier?continue=https%3A%2F%2Fwww.youtube.com%2F'), isNull);
    expect(signInOutcome('https://evil.com/?https://www.youtube.com/'), isNull);
    expect(signInOutcome(null), isNull);
  });
}
