// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:math';

import 'package:audio_session/audio_session.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import 'package:soundlounge/audio/device_player.dart';
import 'package:soundlounge/audio/engine.dart';
import 'package:soundlounge/audio/just_audio_engine.dart';
import 'package:soundlounge/audio/media_session.dart';
import 'package:soundlounge/core/contracts.dart';
import 'package:soundlounge/core/models.dart';

import 'fakes.dart';

class Rig {
  Rig(this.time, {FakeLibrary? library}) : library = library ?? FakeLibrary() {
    player = DevicePlayer(
      sources: sources,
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
  final sources = FakeRegistry();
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

  test('a refused read is not asked for again', () async {
    for (final kind in FailureKind.values) {
      var asked = 0;
      final s = ByteSource(
        AudioStreamRef(url: Uri.parse('https://example.org/a'), mimeType: 'audio/mpeg', contentLength: 9, bitrate: 1),
        (_, _) {
          asked++;
          return Stream.error(AppFailure(kind, 'No.'));
        },
      );
      for (var i = 0; i < 3; i++) {
        await expectLater(s.read(0, null).drain<void>(), throwsA(isA<AppFailure>().having((f) => f.kind, 'kind', kind)));
      }
      expect(asked, kind.isRefusal ? 1 : 3, reason: kind.name);
    }
  });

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
      expect(r.sources.audius.resolved, hasLength(1));
    });

    check('loop all goes round, loop one repeats without asking the source again', (r) {
      r.play('ab', start: 1);
      r.go(() => r.player.setLoop(LoopMode.all));
      r.wait(61);
      expect(r.title, 'a');
      r.go(() => r.player.setLoop(LoopMode.one));
      r.wait(125);
      expect((r.title, r.now.status), ('a', PlayerStatus.playing));
      expect(r.sources.audius.resolved, ['audius:b', 'audius:a']);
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
      final waits = {for (final c in ['b', 'c', 'd']) c: Completer<void>()};
      r.sources.audius.answers.addAll(waits);
      r.play('abcd');
      r.go(r.player.next);
      r.go(r.player.next);
      r.go(r.player.next);
      expect((r.title, r.now.status, r.engine.playing), ('d', PlayerStatus.loading, false));
      for (final c in ['d', 'b', 'c']) {
        waits[c]!.complete();
        r.settle();
      }
      expect((r.title, r.engine.heard), ('d', 'd'));
      expect([for (final l in r.engine.loads) FakeEngine.describe(l.$1)], ['a', 'd']);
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

    check('a late failure to resolve does not touch the new track', (r) {
      final slow = Completer<void>();
      r.sources.audius.answers['a'] = slow;
      r.play('a');
      r.play('x');
      slow.completeError(gone);
      r.settle();
      expect((r.title, r.now.status), ('x', PlayerStatus.playing));
    });

    check('pausing while loading stays paused; pressing again plays', (r) {
      final slow = Completer<void>();
      r.sources.audius.answers['a'] = slow;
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
      final slow = Completer<void>();
      r.sources.audius.answers['a'] = slow;
      r.play('ab');
      r.go(() => r.player.removeAt(0));
      slow.complete();
      r.settle();
      expect((r.titles.join(), r.engine.heard), ('b', 'b'));
    });

    test('dispose while loading is quiet', () => fakeAsync((time) {
          final r = Rig(time);
          final slow = Completer<void>();
          r.sources.audius.answers['a'] = slow;
          r.play('a');
          r.go(r.player.dispose);
          slow.complete();
          r.settle();
          expect(r.engine.loads, isEmpty);
        }));
  });

  group('failures', () {
    check('a failed track says why, stops, and retry works', (r) {
      r.sources.audius.answers['a'] = gone;
      r.play('ab');
      r.wait(30);
      expect((r.title, r.now.status, r.now.failure?.message), ('a', PlayerStatus.failed, 'Gone.'));
      r.sources.audius.answers.clear();
      r.go(r.player.retry);
      expect((r.now.status, r.now.failure), (PlayerStatus.playing, null));
    });

    check('one unavailable track in a row is skipped, two are not', (r) {
      r.sources.audius.answers.addAll({'b': gone, 'd': gone, 'e': gone});
      r.play('abcdef');
      r.wait(61);
      expect((r.title, r.now.status), ('c', PlayerStatus.playing));
      r.wait(61);
      expect((r.title, r.now.status), ('e', PlayerStatus.failed));
    });

    check('an all-unavailable queue on loop stops', (r) {
      r.play('ab');
      r.go(() => r.player.setLoop(LoopMode.all));
      r.sources.audius.answers.addAll({'a': gone, 'b': gone});
      r.go(r.player.next);
      expect(r.now.status, PlayerStatus.failed);
      expect(r.sources.audius.resolved, hasLength(3));
    });

    check('other failures never skip', (r) {
      r.sources.audius.answers['b'] = const AppFailure(FailureKind.offline, 'Offline.');
      r.play('abc');
      r.go(r.player.next);
      expect((r.title, r.now.status), ('b', PlayerStatus.failed));
    });

    check('an expired link is opened again once at the same place', (r) {
      r.play('a');
      r.wait(20);
      r.engine.fail(Exception('403'));
      r.settle();
      expect(r.now.status, PlayerStatus.playing);
      expect(r.engine.loads.last.$2.inSeconds, closeTo(20, 1));
      expect(r.sources.audius.resolved, hasLength(2));
      r.wait(5);
      r.engine.fail(Exception('403'));
      r.settle();
      expect(r.now.status, PlayerStatus.failed);
      expect(r.at, closeTo(25, 1));
      r.go(r.player.retry);
      expect(r.engine.loads.last.$2.inSeconds, closeTo(25, 1));
    });

    check('a stall is opened again after 15 seconds, then reported', (r) {
      r.play('a');
      r.wait(10);
      r.engine.stalled = true;
      r.engine.phase(EnginePhase.buffering);
      r.wait(5);
      expect(r.now.status, PlayerStatus.loading);
      r.wait(11);
      expect(r.engine.loads, hasLength(2));
      r.wait(16);
      expect((r.now.status, r.now.failure?.kind), (PlayerStatus.failed, FailureKind.offline));
    });

    check('a refusal by the service is never tried again', (r) {
      const no = AppFailure(FailureKind.needsVerification, 'The service wants a check.');
      r.go(() => r.player.playAll([track('other:v')]));
      r.wait(10);
      final source = r.engine.loaded! as ByteSource;
      r.sources.other.readError = no;
      expectLater(source.read(5, 9), emitsError(no));
      r.settle();
      expect(r.sources.other.reads, [(5, 9)]);
      r.engine.fail(Exception('source error'));
      r.settle();
      expect((r.now.status, r.now.failure), (PlayerStatus.failed, no));
      expect(r.sources.other.resolved, hasLength(1));
    });

    check('a load that hangs gives up with a sentence', (r) {
      r.engine.onLoad = (_) => Completer<Duration?>();
      r.play('a');
      r.wait(31);
      expect((r.now.status, r.now.failure?.kind), (PlayerStatus.failed, FailureKind.offline));
    });

    check('a connection dropped early is not taken for the end', (r) {
      r.play('ab');
      r.wait(20);
      r.engine.end();
      r.settle();
      expect((r.title, r.now.status, r.engine.loads.last.$2.inSeconds), ('a', PlayerStatus.playing, 19));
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

  group('local files', () {
    check('a downloaded copy is used without asking the source', (r) {
      r.library.local['audius:a'] = '/copy.mp3';
      r.play('a');
      expect((r.engine.heard, r.sources.audius.resolved.length), ('/copy.mp3', 0));
    });

    check('a damaged copy falls back to streaming', (r) {
      r.library.local['audius:a'] = '/copy.mp3';
      r.engine.onLoad = (s) => s is FileSource ? Exception('bad') : const Duration(seconds: 60);
      r.play('a');
      expect(r.engine.heard, 'a');
    });

    check('own files report their length once known', (r) {
      r.engine.onLoad = (_) => const Duration(seconds: 90);
      r.library.local['file:1'] = '/there/x.mp3';
      r.go(() => r.player.playAll([track('file:1', seconds: 0, link: '/there/x.mp3')]));
      expect(r.engine.heard, '/there/x.mp3');
      expect(r.found, {'file:1': const Duration(seconds: 90)});
      expect(r.player.duration.value.inSeconds, 90);
      expect(r.now.current!.duration.inSeconds, 90);
    });

    check('a missing file says so', (r) {
      r.go(() => r.player.playAll([track('file:1', link: '/gone.mp3')]));
      expect(r.now.failure?.message, contains('moved or deleted'));
    });

    check('mp3 sites are fetched directly, others through their source', (r) {
      r.play('a');
      expect(r.engine.loaded, isA<UrlSource>());
      r.go(() => r.player.playAll([track('other:v')]));
      expect(r.engine.loaded, isA<ByteSource>());
    });
  });

  group('songs another player plays', () {
    void remote(Rig r, [String ids = 'youtube:v']) =>
        r.go(() => r.player.playAll([for (final id in ids.split(' ')) track(id)]));

    check('go to the engine by name, without asking the source or the disk', (r) {
      r.library.local['youtube:v'] = '/copy.mp3';
      remote(r);
      expect(r.engine.loaded, isA<RemoteSource>());
      expect((r.engine.heard, r.now.status), ('youtube:v', PlayerStatus.playing));
      expect(r.sources.sources['youtube']!.resolved, isEmpty);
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

    check('YouTube songs left in the queue stay silent once it is switched off', (r) {
      r.go(() => r.player.playAll([track('a'), track('youtube:v')]));
      r.library.settings['youtube'] = false;
      r.go(r.player.next);
      expect((r.now.status, r.engine.heard), (PlayerStatus.failed, null));
      expect(r.now.failure!.message, contains('switched off'));
    });

    test('a queue with Spotify songs that came with a backup is not taken up', () => fakeAsync((time) {
          final library = FakeLibrary();
          final r = Rig(time, library: library);
          r.play('ab');
          r.go(r.player.dispose);
          library.settings[DevicePlayer.queueKey] =
              (library.settings[DevicePlayer.queueKey]! as String).replaceFirst('audius:b', 'spotify:b');
          final again = Rig(time, library: library);
          expect(again.titles, isEmpty);
          again.go(again.player.dispose);
        }));

    check('an end that comes early is still the end', (r) {
      remote(r, 'spotify:v spotify:w');
      r.wait(5);
      r.engine.end();
      r.settle();
      expect((r.title, r.engine.loads.length), ('spotify:w', 2));
    });

    check('paused and resumed over there, without being told twice', (r) {
      remote(r, 'spotify:v spotify:w');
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
      expect((r.title, r.now.status, r.engine.heard), ('spotify:w', PlayerStatus.playing, 'spotify:w'));
      // The app's own button still works in between.
      r.engine.phase(EnginePhase.idle);
      r.settle();
      r.go(r.player.toggle);
      expect((r.now.status, r.engine.heard), (PlayerStatus.playing, 'spotify:w'));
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

    check('YouTube songs join the history, Spotify songs do not', (r) {
      remote(r);
      r.wait(12);
      remote(r, 'spotify:v');
      r.wait(12);
      expect(r.library.recents, ['youtube:v']);
    });

    check('Spotify songs keep to their own queue', (r) {
      r.play('a');
      expectLater(r.player.addToQueue(track('spotify:v')), throwsA(isA<AppFailure>()));
      expectLater(r.player.playNext(track('spotify:v')), throwsA(isA<AppFailure>()));
      r.settle();
      expect(r.titles, ['a']);
      remote(r, 'spotify:v');
      expectLater(r.player.addToQueue(track('a')), throwsA(isA<AppFailure>()));
      r.go(() => r.player.addToQueue(track('spotify:w')));
      expect(r.titles, ['spotify:v', 'spotify:w']);
    });

    test('a Spotify queue is not written down, a YouTube one is', () => fakeAsync((time) {
          for (final (id, kept) in [('spotify:v', false), ('youtube:v', true)]) {
            final library = FakeLibrary();
            final r = Rig(time, library: library);
            r.go(() => r.player.setLoop(LoopMode.all));
            r.go(() => r.player.playAll([track(id)], label: 'My list'));
            r.wait(12);
            r.go(r.player.dispose);
            expect('${library.settings}', kept ? contains(id) : isNot(anyOf(contains('spotify'), contains('My list'))));
            final again = Rig(time, library: library);
            expect((again.title, again.now.loop), (kept ? id : null, LoopMode.all));
            again.go(again.player.dispose);
          }
        }));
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

    check('a stall is noticed after the same 15 seconds', (r) {
      see(AppLifecycleState.hidden);
      r.play('a');
      r.wait(10);
      r.engine.stalled = true;
      r.wait(14);
      expect(r.engine.loads, hasLength(1));
      r.wait(2);
      expect(r.engine.loads, hasLength(2));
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
      final slow = Completer<void>();
      r.sources.audius.answers['b'] = slow;
      r.go(h.skipToNext);
      expect(h.mediaItem.value!.title, 'b');
      expect((h.playbackState.value.playing, h.playbackState.value.processingState.name), (true, 'buffering'));
      r.go(h.skipToPrevious);
      slow.complete();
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
      r.go(() => r.player.playAll([track('spotify:v')]));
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
      Track art(String? url) => Track(id: 'audius:a', title: 'a', artist: '', duration: Duration.zero, artUrl: url);
      expect(mediaItemFor(art('https://x.org/a.jpg'), Duration.zero).artUri, isNotNull);
      expect(mediaItemFor(art('http://x.org/a.jpg'), Duration.zero).artUri, isNull);
      expect(mediaItemFor(art(null), Duration.zero).duration, isNull);
    });
  });
}
