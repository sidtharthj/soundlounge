// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:math';

import 'package:audio_session/audio_session.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import 'package:phonl/audio/device_player.dart';
import 'package:phonl/audio/engine.dart';
import 'package:phonl/audio/just_audio_engine.dart';
import 'package:phonl/audio/media_session.dart';
import 'package:phonl/core/contracts.dart';
import 'package:phonl/core/models.dart';

import 'fakes.dart';

class Rig {
  Rig(this.time, {FakeLibrary? library}) : library = library ?? FakeLibrary() {
    player = DevicePlayer(
      library: this.library,
      engine: engine,
      focus: focus,
      random: Random(7),
      onDuration: (t, d) => found[t.id] = d,
    );
    settle();
  }
  final FakeAsync time;
  final FakeLibrary library;
  final engine = FakeEngine();
  final focus = FakeFocus();
  final found = <String, Duration>{};
  late final DevicePlayer player;

  PlayerSnapshot get now => player.state.value;
  String? get title => now.current?.title;
  List<String> get titles => [for (final t in now.queue) t.title];
  int get at => player.position.value.inSeconds;

  void settle() => time.flushMicrotasks();
  void wait(num seconds) => time.elapse(Duration(milliseconds: (seconds * 1000).round()));
  void go(Future<void> Function() action) {
    unawaited(action());
    settle();
  }

  void play(String ids, {int start = 0, String? label}) =>
      go(() => player.playAll([for (final c in ids.split('')) track(c)], start: start, label: label));
}

const gone = AppFailure(FailureKind.unavailable, 'Gone.');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void check(String name, void Function(Rig r) body, {FakeLibrary Function()? library}) {
    test(name, () => fakeAsync((time) {
          final r = Rig(time, library: library?.call());
          body(r);
          r.go(r.player.dispose);
          expect(r.engine.disposed, isTrue);
          expect(time.pendingTimers, isEmpty, reason: 'no timer may outlive the player');
        }));
  }

  test('a very long queue resumes at the right song', () => fakeAsync((time) {
        final library = FakeLibrary();
        final r = Rig(time, library: library);
        r.go(() => r.player.playAll([for (var i = 0; i < 1200; i++) track('n$i')]));
        r.wait(1);
        r.go(() => r.player.jumpTo(900));
        r.wait(1);
        r.go(r.player.dispose);
        final again = Rig(time, library: library);
        expect(again.title, 'n900');
        again.go(again.player.dispose);
      }));

  group('queue', () {
    check('starts idle and ignores buttons', (r) {
      for (final f in [r.player.toggle, r.player.next, r.player.previous, r.player.retry]) {
        r.go(f);
      }
      r.go(() => r.player.playAll([]));
      expect(r.now.status, PlayerStatus.idle);
    });

    check('playAll plays from start and moves on at the end of each track', (r) {
      r.play('abc', start: 1, label: 'Side A');
      expect((r.title, r.now.status, r.now.sourceLabel), ('b', PlayerStatus.playing, 'Side A'));
      expect(r.engine.heard, 'b');
      r.wait(61);
      expect((r.title, r.engine.heard), ('c', 'c'));
    });

    check('stops at the end, and play starts from the top', (r) {
      r.play('ab', start: 1);
      r.wait(70);
      expect((r.title, r.now.status, r.at), ('b', PlayerStatus.paused, 60));
      r.go(r.player.toggle);
      expect((r.title, r.now.status), ('a', PlayerStatus.playing));
    });

    check('seeking back after the end plays from there', (r) {
      r.play('a');
      r.wait(70);
      r.go(() => r.player.seek(const Duration(seconds: 20)));
      r.go(r.player.toggle);
      expect((r.now.status, r.engine.loads.last.$2.inSeconds), (PlayerStatus.playing, 20));
    });

    check('loop all goes round, loop one repeats', (r) {
      r.play('ab', start: 1);
      r.go(() => r.player.setLoop(LoopMode.all));
      r.wait(61);
      expect(r.title, 'a');
      r.go(() => r.player.setLoop(LoopMode.one));
      r.wait(125);
      expect((r.title, r.now.status), ('a', PlayerStatus.playing));
      r.go(r.player.next);
      expect(r.title, 'b');
    });

    check('previous restarts after 3 seconds, otherwise goes back', (r) {
      r.play('abc', start: 1);
      r.wait(4);
      r.go(r.player.previous);
      expect((r.title, r.at), ('b', 0));
      r.wait(2);
      r.go(r.player.previous);
      expect(r.title, 'a');
      r.wait(2);
      r.go(r.player.previous);
      expect((r.title, r.at, r.now.status), ('a', 0, PlayerStatus.playing));
    });

    check('add, play next and jump', (r) {
      r.play('ab');
      r.go(() => r.player.playNext(track('x')));
      r.go(() => r.player.addToQueue(track('y')));
      expect(r.titles, ['a', 'x', 'b', 'y']);
      r.go(() => r.player.jumpTo(3));
      expect(r.engine.heard, 'y');
      r.go(() => r.player.jumpTo(9));
      expect(r.title, 'y');
    });

    check('adding to an empty queue is ready but silent', (r) {
      r.go(() => r.player.addToQueue(track('a')));
      expect((r.title, r.now.status, r.engine.loads.length), ('a', PlayerStatus.paused, 0));
      r.go(r.player.toggle);
      expect(r.engine.heard, 'a');
    });

    check('removing tracks around, at and after the current one', (r) {
      r.play('abcd', start: 2);
      r.go(() => r.player.removeAt(0));
      expect((r.titles.join(), r.now.index, r.engine.loads.length), ('bcd', 1, 1));
      r.go(() => r.player.removeAt(1));
      expect((r.title, r.engine.heard), ('d', 'd'));
      r.go(() => r.player.removeAt(1));
      expect((r.title, r.now.status, r.engine.playing), ('b', PlayerStatus.paused, false));
      r.go(() => r.player.removeAt(0));
      expect((r.now.status, r.now.index), (PlayerStatus.idle, -1));
    });

    check('removing the current track while paused stays paused', (r) {
      r.play('ab');
      r.go(r.player.toggle);
      r.go(() => r.player.removeAt(0));
      expect((r.title, r.now.status, r.engine.loads.length), ('b', PlayerStatus.paused, 1));
    });

    check('shuffle keeps the current track and gives the order back', (r) {
      r.play('abcdefgh', start: 3);
      r.go(() => r.player.setShuffle(true));
      expect((r.title, r.now.index, r.now.shuffle, r.engine.loads.length), ('d', 0, true, 1));
      expect(r.titles.join(), isNot('dabcefgh'));
      expect(r.titles.toSet(), hasLength(8));
      r.go(() => r.player.addToQueue(track('z')));
      r.go(() => r.player.playNext(track('x')));
      expect(r.titles[1], 'x');
      r.go(() => r.player.removeAt(r.titles.indexOf('a')));
      r.go(() => r.player.setShuffle(false));
      expect((r.titles.join(), r.title), ('bcdxefghz', 'd'));
    });

    check('the same song twice keeps its place through shuffle', (r) {
      r.play('aaba', start: 3);
      r.go(() => r.player.setShuffle(true));
      r.go(() => r.player.setShuffle(false));
      expect((r.titles.join(), r.now.index), ('aaba', 3));
    });

    check('playAll with shuffle on starts with the chosen track', (r) {
      r.go(() => r.player.setShuffle(true));
      r.play('abcdef', start: 4);
      expect((r.title, r.now.index), ('e', 0));
    });
  });

  group('races', () {
    check('next, next, next ends on the last even when answers arrive backwards', (r) {
      final waits = {for (final c in ['b', 'c', 'd']) c: Completer<Duration?>()};
      r.engine.onLoad = (s) => waits[FakeEngine.describe(s)] ?? const Duration(seconds: 60);
      r.play('abcd');
      r.go(r.player.next);
      r.go(r.player.next);
      r.go(r.player.next);
      expect((r.title, r.now.status, r.engine.playing), ('d', PlayerStatus.loading, false));
      for (final c in ['b', 'c']) {
        waits[c]!.completeError(Exception('interrupted'));
        r.settle();
      }
      for (final c in ['d']) {
        waits[c]!.complete(const Duration(seconds: 60));
        r.settle();
      }
      expect((r.title, r.engine.heard), ('d', 'd'));
    });

    check('a new playAll beats one stuck in the engine, and its late error is ignored', (r) {
      final slow = Completer<Duration?>();
      r.engine.onLoad = (s) => FakeEngine.describe(s) == 'a' ? slow : const Duration(seconds: 60);
      r.play('a');
      r.play('x');
      slow.completeError(Exception('interrupted'));
      r.settle();
      expect((r.title, r.now.status, r.engine.heard), ('x', PlayerStatus.playing, 'x'));
    });

    check('pausing while loading stays paused; pressing again plays', (r) {
      final slow = Completer<Duration?>();
      r.engine.onLoad = (s) => FakeEngine.describe(s) == 'a' ? slow : const Duration(seconds: 60);
      r.play('a');
      r.go(r.player.toggle);
      expect(r.now.status, PlayerStatus.paused);
      slow.complete();
      r.settle();
      expect((r.now.status, r.engine.playing), (PlayerStatus.paused, false));
      r.go(r.player.toggle);
      expect((r.engine.heard, r.engine.loads.length), ('a', 1));
    });

    check('a seek while loading is honoured', (r) {
      final slow = Completer<Duration?>();
      r.engine.onLoad = (_) => slow;
      r.play('a');
      r.go(() => r.player.seek(const Duration(seconds: 30)));
      slow.complete(const Duration(seconds: 60));
      r.settle();
      expect((r.at, r.engine.at.inSeconds), (30, 30));
    });

    check('removing the track that is loading', (r) {
      final slow = Completer<Duration?>();
      r.engine.onLoad = (s) => FakeEngine.describe(s) == 'a' ? slow : const Duration(seconds: 60);
      r.play('ab');
      r.go(() => r.player.removeAt(0));
      slow.completeError(Exception('interrupted'));
      r.settle();
      expect((r.titles.join(), r.engine.heard), ('b', 'b'));
    });

    test('dispose while loading is quiet', () => fakeAsync((time) {
          final r = Rig(time);
          final slow = Completer<Duration?>();
          r.engine.onLoad = (_) => slow;
          r.play('a');
          r.go(r.player.dispose);
          slow.complete();
          r.settle();
          expect(r.engine.plays, 0);
        }));
  });

  group('failures', () {
    check('a damaged file is opened once and reported', (r) {
      r.play('a');
      r.wait(20);
      r.engine.fail(Exception('bad data'));
      r.settle();
      expect((r.now.status, r.at, r.engine.loads.length), (PlayerStatus.failed, 19, 1));
      expect(r.now.failure!.message, contains('damaged'));
      r.go(r.player.retry);
      expect((r.now.status, r.engine.loads.last.$2.inSeconds), (PlayerStatus.playing, 19));
    });

    check('a stall is reported after 15 seconds', (r) {
      r.play('a');
      r.wait(10);
      r.engine.stalled = true;
      r.engine.phase(EnginePhase.buffering);
      r.wait(5);
      expect(r.now.status, PlayerStatus.loading);
      r.wait(11);
      expect((r.now.status, r.engine.loads.length), (PlayerStatus.failed, 1));
    });

    check('a failed track says why, stops, and retry works', (r) {
      r.engine.onLoad = (_) => gone;
      r.play('ab');
      r.wait(30);
      expect((r.title, r.now.status, r.now.failure?.message), ('a', PlayerStatus.failed, 'Gone.'));
      r.engine.onLoad = (_) => null;
      r.go(r.player.retry);
      expect((r.now.status, r.now.failure), (PlayerStatus.playing, null));
    });

    check('one unavailable track in a row is skipped, two are not', (r) {
      r.library.gone.addAll({'file:b', 'file:d', 'file:e'});
      r.play('abcdef');
      r.wait(61);
      expect((r.title, r.now.status), ('c', PlayerStatus.playing));
      r.wait(61);
      expect((r.title, r.now.status), ('e', PlayerStatus.failed));
    });

    check('an all-unavailable queue on loop stops', (r) {
      r.play('ab');
      r.go(() => r.player.setLoop(LoopMode.all));
      r.library.gone.addAll({'file:a', 'file:b'});
      r.go(r.player.next);
      expect(r.now.status, PlayerStatus.failed);
      expect(r.engine.loads, hasLength(1));
    });

    check('the end of the queue is told apart from a pause', (r) {
      r.play('ab', start: 1);
      r.wait(5);
      r.go(r.player.toggle);
      expect(r.now.ended, isFalse);
      r.go(r.player.toggle);
      r.wait(61);
      expect((r.now.ended, r.now.status), (true, PlayerStatus.paused));
      r.go(r.player.toggle);
      expect(r.now.ended, isFalse);
    });

    check('other failures never skip', (r) {
      r.play('abc');
      r.engine.onLoad = (_) => const AppFailure(FailureKind.offline, 'Offline.');
      r.go(r.player.next);
      expect((r.title, r.now.status), ('b', PlayerStatus.failed));
    });

    check('a load that hangs gives up with a sentence', (r) {
      r.engine.onLoad = (_) => Completer<Duration?>();
      r.play('a');
      r.wait(31);
      expect((r.now.status, r.now.failure?.kind), (PlayerStatus.failed, FailureKind.offline));
    });

    check('an engine that reports zero at the end still moves on', (r) {
      r.engine.zeroAtEnd = true;
      r.play('ab');
      r.wait(61);
      expect((r.title, r.engine.loads.length), ('b', 2));
    });

    check('an error while paused is silent and play opens it again', (r) {
      r.play('a');
      r.wait(8);
      r.go(r.player.toggle);
      r.engine.fail(Exception('timeout'));
      r.settle();
      expect(r.now.status, PlayerStatus.paused);
      r.go(r.player.toggle);
      expect(r.now.status, PlayerStatus.playing);
      expect(r.engine.loads.last.$2.inSeconds, closeTo(8, 1));
    });
  });

  group('onward', () {
    List<Track> some(String ids) => [for (final c in ids.split('')) track(c)];

    /// Answers with [ids], and notes how it was asked.
    List<bool> onward(Rig r, String ids, {Future<void> Function()? wait, bool always = true}) {
      final asked = <bool>[];
      r.player.onward = ({required around}) {
        asked.add(around);
        return always || around ? (tracks: some(ids), label: 'Side B', wait: wait?.call()) : null;
      };
      return asked;
    }

    check('the songs named play after the last one, under their own name', (r) {
      final asked = onward(r, 'cd');
      r.play('ab', label: 'Side A');
      r.wait(61);
      expect((asked.length, r.title), (0, 'b'), reason: 'only the end of the queue is asked about');
      r.wait(60);
      expect((asked.join(' '), r.titles.join(), r.title, r.now.sourceLabel), ('false', 'cd', 'c', 'Side B'));
      expect((r.now.status, r.engine.heard), (PlayerStatus.playing, 'c'));
    });

    check('nothing named: around again, or an end', (r) {
      final asked = <bool>[];
      r.player.onward = ({required around}) {
        asked.add(around);
        return null;
      };
      r.play('ab', start: 1);
      r.go(() => r.player.setLoop(LoopMode.all));
      r.wait(61);
      expect(r.title, 'a');
      r.go(() => r.player.setLoop(LoopMode.off));
      r.wait(121);
      expect((r.title, r.now.ended, asked.join(' ')), ('b', true, 'true false'));
      r.go(r.player.next);
      expect((r.title, r.now.status, asked.last), ('a', PlayerStatus.playing, true));
    });

    check('a song on repeat is not over', (r) {
      final asked = onward(r, 'cd');
      r.play('a');
      r.go(() => r.player.setLoop(LoopMode.one));
      r.wait(125);
      expect((asked.length, r.title), (0, 'a'));
      r.go(r.player.next);
      expect((asked.join(' '), r.title), ('true', 'c'));
    });

    check('next on the last song asks too, also when paused', (r) {
      final asked = onward(r, 'cd');
      r.play('ab');
      r.go(r.player.next);
      expect((asked.length, r.title), (0, 'b'));
      r.go(r.player.toggle);
      r.go(r.player.next);
      expect((asked.join(' '), r.title, r.now.status), ('true', 'c', PlayerStatus.playing));
    });

    check('the wait is silent, and then it plays', (r) {
      final turned = Completer<void>();
      onward(r, 'cd', wait: () => turned.future);
      r.play('a');
      r.wait(63);
      expect((r.title, r.now.status, r.now.ended, r.engine.heard), ('a', PlayerStatus.loading, false, null));
      expect(r.engine.loads, hasLength(1));
      r.go(() async => turned.complete());
      expect((r.title, r.now.status, r.engine.heard), ('c', PlayerStatus.playing, 'c'));
    });

    check('paused while waiting, the new queue stands at its start', (r) {
      final turned = Completer<void>();
      onward(r, 'cd', wait: () => turned.future);
      r.play('a');
      r.wait(61);
      r.go(r.player.toggle);
      r.go(() async => turned.complete());
      expect((r.title, r.titles.join(), r.now.status, r.at), ('c', 'cd', PlayerStatus.paused, 0));
      r.go(r.player.toggle);
      expect(r.engine.heard, 'c');
    });

    check('the sleep timer counts while waiting too', (r) {
      onward(r, 'cd', wait: () => Future.delayed(const Duration(seconds: 2)));
      r.play('a');
      r.player.setSleepTimer(const Duration(seconds: 61));
      r.wait(70);
      expect((r.title, r.now.status, r.engine.heard), ('c', PlayerStatus.paused, null));
    });

    check('something else chosen while waiting plays on', (r) {
      final turned = Completer<void>();
      onward(r, 'cd', wait: () => turned.future);
      r.play('ab', start: 1);
      r.wait(61);
      r.play('xy');
      r.go(() async => turned.complete());
      r.wait(15);
      expect((r.title, r.now.status, r.titles.join()), ('x', PlayerStatus.playing, 'xy'));
    });

    check('next does not wait, and previous stays', (r) {
      onward(r, 'cd', wait: () => Completer<void>().future);
      r.play('ab', start: 1);
      r.wait(61);
      r.go(r.player.previous);
      expect((r.title, r.now.status, r.at), ('b', PlayerStatus.playing, 0));
      r.wait(61);
      r.go(r.player.next);
      expect((r.title, r.now.status), ('c', PlayerStatus.playing));
      r.wait(20);
      expect((r.title, r.at), ('c', 20));
    });

    check('a wait that fails or never ends does not hold up the music', (r) {
      onward(r, 'c', wait: () => Future.error(Exception('stuck')));
      r.play('a');
      r.wait(61);
      expect((r.title, r.now.status), ('c', PlayerStatus.playing));
      onward(r, 'd', wait: () => Completer<void>().future);
      r.wait(75);
      expect((r.title, r.now.status), ('d', PlayerStatus.playing));
    });

    check('a song queued while waiting is not lost', (r) {
      final turned = Completer<void>();
      onward(r, 'cd', wait: () => turned.future);
      r.play('ab', start: 1);
      r.wait(61);
      r.go(() => r.player.addToQueue(track('x')));
      r.go(() async => turned.complete());
      expect((r.title, r.titles.join()), ('c', 'cdx'));
    });

    check('with shuffle on the new songs are mixed as well, from any of them on', (r) {
      const ids = 'cdefghij';
      onward(r, ids);
      r.play('ab');
      r.go(() => r.player.setShuffle(true));
      final firsts = <String?>{};
      for (var i = 0; i < 12; i++) {
        r.go(() => r.player.jumpTo(r.now.queue.length - 1));
        r.wait(61);
        expect((r.now.index, (r.titles.toList()..sort()).join(), r.now.shuffle), (0, ids, true));
        firsts.add(r.title);
      }
      expect(firsts.length, greaterThan(2));
      r.go(() => r.player.setShuffle(false));
      expect(r.titles.join(), ids);
    });

    check('one missing song is passed over across the change, two are not', (r) {
      onward(r, 'cd');
      r.library.gone.add('file:b');
      r.play('ab');
      r.wait(61);
      expect((r.title, r.now.status), ('c', PlayerStatus.playing));
      r.library.gone.add('file:c');
      r.play('ab');
      r.wait(61);
      expect((r.title, r.now.status), ('c', PlayerStatus.failed));
    });

    check('two sides of missing songs do not go round for ever', (r) {
      var asked = 0;
      r.player.onward = ({required around}) {
        asked++;
        return (tracks: some(asked.isOdd ? 'c' : 'a'), label: null, wait: Future.delayed(const Duration(seconds: 1)));
      };
      r.play('a');
      r.go(() => r.player.setLoop(LoopMode.all));
      r.library.gone.addAll({'file:a', 'file:c'});
      r.wait(300);
      expect((asked, r.now.status), (2, PlayerStatus.failed));
      r.go(r.player.next);
      r.wait(300);
      expect((asked, r.now.status), (4, PlayerStatus.failed));
    });

    check('the same with songs another player plays', (r) {
      var asked = 0;
      r.player.onward = ({required around}) {
        asked++;
        return (tracks: [track('youtube:${asked.isOdd ? 'w' : 'v'}')], label: null, wait: null);
      };
      // Only the first one ever moves along.
      r.engine.onLoad = (_) {
        r.engine.stalled = r.engine.loads.length > 1;
        return const Duration(seconds: 60);
      };
      r.go(() => r.player.playAll([track('youtube:v')]));
      r.go(() => r.player.setLoop(LoopMode.all));
      r.wait(61);
      expect((r.title, asked), ('youtube:w', 1));
      for (var i = 0; i < 5; i++) {
        r.engine.fail(gone);
        r.settle();
      }
      expect((asked, r.now.status), (2, PlayerStatus.failed));
    });

    test('the new queue is the one that comes back after a restart', () => fakeAsync((time) {
          final library = FakeLibrary(), first = Rig(time, library: library);
          onward(first, 'cd');
          first.play('ab', start: 1, label: 'Side A');
          first.wait(75);
          // No dispose: the system may simply end the app.
          final again = Rig(time, library: library);
          expect((again.titles.join(), again.title, again.now.sourceLabel), ('cd', 'c', 'Side B'));
          expect(again.at, inInclusiveRange(9, 15));
          first.go(first.player.dispose);
          again.go(again.player.dispose);
        }));
  });

  group('local files', () {
    check('own files report their length once known', (r) {
      r.engine.onLoad = (_) => const Duration(seconds: 90);
      r.go(() => r.player.playAll([track('file:1', seconds: 0, link: '/there/x.mp3')]));
      expect(r.engine.heard, '1');
      expect(r.found, {'file:1': const Duration(seconds: 90)});
      expect(r.player.duration.value.inSeconds, 90);
      expect(r.now.current!.duration.inSeconds, 90);
    });

    check('a missing file says so', (r) {
      r.library.gone.add('file:1');
      r.go(() => r.player.playAll([track('file:1', link: '/gone.mp3')]));
      expect(r.now.failure?.message, contains('moved or deleted'));
    });

  });

  group('songs another player plays', () {
    void remote(Rig r, [String ids = 'youtube:v']) =>
        r.go(() => r.player.playAll([for (final id in ids.split(' ')) track(id)]));

    check('go to the engine by name, without looking on the disk', (r) {
      remote(r);
      expect(r.engine.loaded, isA<RemoteSource>());
      expect((r.engine.heard, r.now.status), ('youtube:v', PlayerStatus.playing));
    });

    check('the sound is given up for them and taken again afterwards', (r) {
      r.play('a');
      r.focus.calls.clear();
      remote(r);
      expect(r.focus.calls, ['release']);
      r.focus.calls.clear();
      r.play('a');
      expect(r.focus.calls, ['activate']);
    });

    check('sound focus news is not for them, and does not leave them quiet', (r) {
      r.play('a');
      r.focus.send(FocusEvent.duckBegin);
      r.settle();
      expect(r.engine.volume, lessThan(1));
      remote(r);
      expect(r.engine.volume, 1);
      for (final e in FocusEvent.values) {
        r.focus.send(e);
        r.settle();
        expect((r.now.status, r.engine.volume), (PlayerStatus.playing, 1.0), reason: e.name);
      }
    });

    check('an advert is waited for, also right at the end', (r) {
      for (final from in [0, 59]) {
        remote(r, 'youtube:v youtube:w');
        r.go(() => r.player.seek(Duration(seconds: from)));
        r.engine.stalled = true;
        r.wait(90);
        expect((r.title, r.now.status, r.engine.loads.length), ('youtube:v', PlayerStatus.playing, 1));
        r.engine.stalled = false;
        r.engine.loads.clear();
      }
    });

    check('an error is reported and nothing is opened again', (r) {
      remote(r);
      r.wait(20);
      r.engine.fail(const AppFailure(FailureKind.offline, 'No connection.'));
      r.settle();
      expect((r.now.status, r.now.failure?.message, r.engine.loads.length), (PlayerStatus.failed, 'No connection.', 1));
      r.engine.onLoad = (_) => Exception('no');
      r.go(r.player.retry);
      expect((r.now.status, r.engine.loads.length), (PlayerStatus.failed, 2));
    });

    check('a YouTube song that may not play here is passed over, but not two, and not the chosen one', (r) {
      void refuse() {
        r.engine.fail(gone);
        r.settle();
      }

      remote(r, 'youtube:a youtube:b youtube:c youtube:d');
      refuse();
      expect((r.title, r.now.status), ('youtube:a', PlayerStatus.failed));
      r.go(r.player.next);
      refuse();
      expect((r.title, r.now.status), ('youtube:c', PlayerStatus.playing));
      refuse();
      expect((r.title, r.now.status), ('youtube:c', PlayerStatus.failed));
      r.go(r.player.retry);
      r.wait(61);
      expect(r.title, 'youtube:d');
    });

    check('an end that comes early is still the end', (r) {
      remote(r, 'youtube:v youtube:w');
      r.wait(5);
      r.engine.end();
      r.settle();
      expect((r.title, r.engine.loads.length), ('youtube:w', 2));
    });

    check('paused and resumed over there, without being told twice', (r) {
      remote(r, 'youtube:v youtube:w');
      r.wait(5);
      final (plays, pauses) = (r.engine.plays, r.engine.pauses);
      r.engine.playing = false;
      r.engine.phase(EnginePhase.idle);
      r.settle();
      expect(r.now.status, PlayerStatus.paused);
      r.engine.phase(EnginePhase.idle);
      r.settle();
      expect(r.now.status, PlayerStatus.paused);
      r.wait(20);
      r.engine.playing = true;
      r.engine.phase(EnginePhase.ready);
      r.settle();
      expect((r.now.status, r.engine.plays, r.engine.pauses), (PlayerStatus.playing, plays, pauses));
      r.engine.phase(EnginePhase.ready);
      r.settle();
      expect(r.now.status, PlayerStatus.playing);
      r.wait(56);
      expect((r.title, r.now.status, r.engine.heard), ('youtube:w', PlayerStatus.playing, 'youtube:w'));
      // The app's own button still works in between.
      r.engine.phase(EnginePhase.idle);
      r.settle();
      r.go(r.player.toggle);
      expect((r.now.status, r.engine.heard), (PlayerStatus.playing, 'youtube:w'));
    });

    check('our own songs are not turned around by the same news', (r) {
      r.play('a');
      r.engine.phase(EnginePhase.idle);
      r.settle();
      expect(r.now.status, PlayerStatus.playing);
      r.go(r.player.toggle);
      r.engine.phase(EnginePhase.ready);
      r.settle();
      expect(r.now.status, PlayerStatus.paused);
    });

    check('they join the history', (r) {
      remote(r);
      r.wait(12);
      expect(r.library.recents, ['youtube:v']);
    });

  });

  group('out of sight', () {
    /// Like the system, passes through every state in between.
    void see(AppLifecycleState to) {
      const order = [
        AppLifecycleState.resumed, AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, //
      ];
      final binding = TestWidgetsFlutterBinding.instance;
      while (binding.lifecycleState != to) {
        final at = order.indexOf(binding.lifecycleState ?? AppLifecycleState.resumed);
        binding.handleAppLifecycleStateChanged(order[at + (order.indexOf(to) - at).sign]);
      }
    }

    tearDown(() => see(AppLifecycleState.resumed));

    int steps(Rig r, num seconds) {
      var n = 0;
      void count() => n++;
      r.player.position.addListener(count);
      r.wait(seconds);
      r.player.position.removeListener(count);
      return n;
    }

    check('the position is read once a second, in sight four times', (r) {
      r.play('a');
      expect(steps(r, 4), 16);
      see(AppLifecycleState.inactive);
      expect(steps(r, 4), 16, reason: 'only without the keyboard');
      see(AppLifecycleState.hidden);
      expect(steps(r, 4), 4);
      see(AppLifecycleState.paused);
      expect(steps(r, 4), 4);
      see(AppLifecycleState.resumed);
      expect(steps(r, 4), 16);
      r.go(r.player.toggle);
      see(AppLifecycleState.hidden);
      expect(r.time.periodicTimerCount, 1, reason: 'the fake engine only');
    });

    check('songs started unseen, history and saving go on as before', (r) {
      see(AppLifecycleState.hidden);
      r.play('ab');
      r.wait(9);
      expect(r.library.recents, isEmpty);
      r.wait(2);
      expect(r.library.recents, ['a']);
      expect(r.library.settings[DevicePlayer.spotKey], matches(RegExp('"ms":(9[89]|10[012])..}')));
      r.wait(51);
      expect(r.title, 'b');
    });

    check('what comes after the queue starts by itself', (r) {
      r.player.onward = ({required around}) => (tracks: [track('c')], label: 'Side B', wait: null);
      r.play('a');
      see(AppLifecycleState.paused);
      final statuses = <PlayerStatus>{};
      void note() => statuses.add(r.now.status);
      r.player.state.addListener(note);
      r.wait(65);
      r.player.state.removeListener(note);
      expect((r.title, r.engine.heard), ('c', 'c'));
      expect(statuses, isNot(contains(PlayerStatus.paused)), reason: 'or Android would let the app sleep');
    });
  });

  group('history', () {
    check('counts once, after ten seconds of listening', (r) {
      r.play('a');
      r.wait(9);
      r.go(() => r.player.seek(const Duration(seconds: 40)));
      expect(r.library.recents, isEmpty);
      r.wait(2);
      expect(r.library.recents, ['a']);
      r.wait(10);
      expect(r.library.recents, ['a']);
    });

    check('seeking is not listening', (r) {
      r.play('a');
      r.wait(1);
      r.go(() => r.player.seek(const Duration(seconds: 57)));
      r.wait(6);
      expect(r.library.recents, isEmpty);
    });

    check('a short track counts when it ends', (r) {
      r.engine.onLoad = (_) => const Duration(seconds: 6);
      r.play('a');
      r.wait(7);
      expect(r.library.recents, ['a']);
    });
  });

  group('volume, sleep and focus', () {
    check('volume is clamped, applied at once and saved after a moment', (r) {
      r.go(() => r.player.setVolume(7));
      r.go(() => r.player.setVolume(0.4));
      expect((r.engine.volume, r.now.volume, r.library.settings['volume']), (0.4, 0.4, null));
      r.wait(1);
      expect(r.library.settings['volume'], 0.4);
      r.go(() => r.player.setVolume(-1));
      expect(r.now.volume, 0);
    });

    check('the sleep timer counts down and pauses', (r) {
      r.play('a');
      r.player.setSleepTimer(const Duration(seconds: 5));
      r.wait(2);
      expect(r.player.sleepRemaining.value!.inSeconds, 3);
      r.wait(4);
      expect((r.now.status, r.player.sleepRemaining.value), (PlayerStatus.paused, null));
      r.go(r.player.toggle);
      r.player.setSleepTimer(const Duration(seconds: 5));
      r.player.setSleepTimer(null);
      r.wait(9);
      expect(r.now.status, PlayerStatus.playing);
    });

    check('is not left quiet when a duck turns into a call or a loss', (r) {
      for (final e in [FocusEvent.pauseBegin, FocusEvent.lost]) {
        r.play('a');
        r.focus.send(FocusEvent.duckBegin);
        r.settle();
        expect(r.engine.volume, lessThan(1));
        r.focus.send(e);
        r.settle();
        expect(r.engine.volume, 1);
      }
    });

    check('ducks, and carries on after a call only when it was playing', (r) {
      r.play('a');
      r.go(() => r.player.setVolume(0.5));
      r.focus.send(FocusEvent.duckBegin);
      r.settle();
      expect((r.engine.volume, r.now.volume), (0.15, 0.5));
      r.focus.send(FocusEvent.duckEnd);
      r.settle();
      expect(r.engine.volume, 0.5);
      r.focus.send(FocusEvent.pauseBegin);
      r.settle();
      expect(r.now.status, PlayerStatus.paused);
      r.focus.send(FocusEvent.pauseEnd);
      r.settle();
      expect(r.now.status, PlayerStatus.playing);

      r.go(r.player.toggle);
      r.focus.send(FocusEvent.pauseBegin);
      r.focus.send(FocusEvent.pauseEnd);
      r.settle();
      expect(r.now.status, PlayerStatus.paused);
    });

    check('unplugging headphones pauses for good', (r) {
      r.play('a');
      r.focus.send(FocusEvent.lost);
      r.focus.send(FocusEvent.pauseEnd);
      r.settle();
      expect((r.now.status, r.engine.playing), (PlayerStatus.paused, false));
    });

    check('refused sound focus is explained', (r) {
      r.focus.grant = false;
      r.play('a');
      expect((r.now.status, r.engine.playing), (PlayerStatus.failed, false));
      r.focus.grant = true;
      r.go(r.player.retry);
      expect(r.now.status, PlayerStatus.playing);
    });

    test('system interruptions map to focus events', () {
      FocusEvent map(bool begin, AudioInterruptionType t) => focusEventFor(AudioInterruptionEvent(begin, t));
      expect(map(true, AudioInterruptionType.pause), FocusEvent.pauseBegin);
      expect(map(false, AudioInterruptionType.pause), FocusEvent.pauseEnd);
      expect(map(true, AudioInterruptionType.duck), FocusEvent.duckBegin);
      expect(map(true, AudioInterruptionType.unknown), FocusEvent.lost);
      expect(map(false, AudioInterruptionType.unknown), FocusEvent.lost);
    });
  });

  group('restore', () {
    test('songs from services of earlier versions are left out of the last queue', () => fakeAsync((time) {
          final library = FakeLibrary();
          final r = Rig(time, library: library);
          r.go(() => r.player.setLoop(LoopMode.all));
          r.go(() => r.player.setShuffle(true));
          r.play('abc', start: 2);
          r.wait(5);
          r.go(r.player.dispose);
          final saved = library.settings[DevicePlayer.queueKey]! as String;
          library.settings[DevicePlayer.queueKey] = saved.replaceFirst('file:a', 'audius:a');
          final some = Rig(time, library: library);
          expect(some.titles, unorderedEquals(['b', 'c']));
          expect((some.title, some.now.loop), ('c', LoopMode.all));
          some.go(some.player.dispose);
          library.settings[DevicePlayer.queueKey] = saved.replaceAll('file:', 'archive:');
          final none = Rig(time, library: library);
          expect(none.now.queue, isEmpty);
          expect(none.now.status, PlayerStatus.idle);
          none.go(none.player.dispose);
        }));

    test('queue, order, modes and position come back paused', () => fakeAsync((time) {
          final library = FakeLibrary();
          final first = Rig(time, library: library);
          first.play('abcdef', start: 2, label: 'Tape');
          first.go(() => first.player.setShuffle(true));
          first.go(() => first.player.setLoop(LoopMode.all));
          first.go(first.player.next);
          first.wait(12.5);
          first.go(first.player.toggle);
          first.wait(1);
          final (titles, title) = (first.titles, first.title);
          // No dispose: the system may simply end the app.

          final again = Rig(time, library: library);
          expect(again.titles, titles);
          expect((again.title, again.at), (title, 12));
          expect((again.now.status, again.now.loop, again.now.sourceLabel), (PlayerStatus.paused, LoopMode.all, 'Tape'));
          expect((again.engine.loads.length, again.player.duration.value.inSeconds), (0, 60));
          again.go(again.player.toggle);
          expect((again.engine.heard, again.engine.loads.single.$2.inSeconds), (title, 12));
          again.go(() => again.player.setShuffle(false));
          expect(again.titles.join(), 'abcdef');
          first.go(first.player.dispose);
          again.go(again.player.dispose);
        }));

    test('a very long queue is saved around the current track', () => fakeAsync((time) {
          final library = FakeLibrary();
          final first = Rig(time, library: library);
          first.go(() => first.player.playAll([for (var i = 0; i < 2000; i++) track('t$i')], start: 1500));
          first.wait(5.5);
          first.go(first.player.dispose);
          final again = Rig(time, library: library);
          expect((again.now.queue.length, again.title, again.at), (500, 't1500', 5));
          again.go(again.player.dispose);
        }));

    for (final bad in ['nonsense', '{}', '{"tracks":[{"id":1}],"loop":"off","shuffle":false,"index":0}']) {
      check('damaged note is ignored: $bad', (r) {
        expect(r.now.status, PlayerStatus.idle);
        r.play('a');
        expect(r.now.status, PlayerStatus.playing);
      }, library: () => FakeLibrary({DevicePlayer.queueKey: bad, DevicePlayer.spotKey: 'x'}));
    }
  });

  group('media session', () {
    check('shows the track, stays on while loading and obeys the buttons', (r) {
      final h = MediaSessionHandler()..attach(r.player);
      expect(h.mediaItem.value, isNull);
      r.play('ab');
      expect((h.mediaItem.value!.title, h.playbackState.value.playing), ('a', true));
      final slow = Completer<Duration?>();
      r.engine.onLoad = (s) => FakeEngine.describe(s) == 'b' ? slow : const Duration(seconds: 60);
      r.go(h.skipToNext);
      expect(h.mediaItem.value!.title, 'b');
      expect((h.playbackState.value.playing, h.playbackState.value.processingState.name), (true, 'buffering'));
      r.go(h.skipToPrevious);
      slow.completeError(Exception('interrupted'));
      r.go(h.pause);
      expect((r.now.status, h.playbackState.value.playing), (PlayerStatus.paused, false));
      r.go(h.play);
      r.go(() => h.seek(const Duration(seconds: 30)));
      expect((r.at, h.playbackState.value.updatePosition.inSeconds), (30, 30));
      r.go(h.stop);
      expect((r.now.status, h.playbackState.value.processingState.name), (PlayerStatus.paused, 'idle'));
      h.detach();
    });

    check('shows nothing for songs another player plays, and comes back for ours', (r) {
      final h = MediaSessionHandler()..attach(r.player);
      r.go(() => r.player.playAll([track('youtube:v')]));
      expect((h.mediaItem.value, h.playbackState.value.playing), (null, false));
      r.play('a');
      expect((h.mediaItem.value!.title, h.playbackState.value.playing), ('a', true));
      r.go(() => r.player.playAll([track('youtube:v')]));
      expect((h.playbackState.value.playing, h.playbackState.value.processingState.name), (false, 'idle'));
      r.wait(20);
      r.go(r.player.toggle);
      expect(h.playbackState.value.processingState.name, 'idle');
      h.detach();
    });

    check('lets go after ten minutes of silence', (r) {
      final h = MediaSessionHandler()..attach(r.player);
      r.play('a');
      r.go(h.pause);
      r.wait(60 * 9);
      expect(h.playbackState.value.processingState.name, 'ready');
      r.wait(61);
      expect(h.playbackState.value.processingState.name, 'idle');
      r.go(r.player.toggle);
      expect(h.playbackState.value.playing, isTrue);
      h.detach();
    });

    test('only safe picture links are passed on', () {
      Track art(String? url) => Track(id: 'youtube:a', title: 'a', artist: '', duration: Duration.zero, artUrl: url);
      expect(mediaItemFor(art('https://x.org/a.jpg'), Duration.zero).artUri, isNotNull);
      expect(mediaItemFor(art('http://x.org/a.jpg'), Duration.zero).artUri, isNull);
      expect(mediaItemFor(art(null), Duration.zero).duration, isNull);
    });
  });
}
