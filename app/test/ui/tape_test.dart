/// The cassette deck, from putting a tape in to rewinding it, and the ways back from every page.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phonl/audio/device_player.dart';
import 'package:phonl/core/contracts.dart';
import 'package:phonl/core/models.dart';
import 'package:phonl/device/cassette.dart';
import 'package:phonl/device/pixel.dart';
import 'package:phonl/device/skin.dart';
import 'package:phonl/device/wheel_list.dart';
import 'package:phonl/device/dithered_art.dart';
import 'package:phonl/device/feedback.dart';
import 'package:phonl/screens/app.dart';
import 'package:phonl/screens/deck.dart';
import 'package:phonl/screens/deck_view.dart';
import 'package:phonl/screens/mixtapes.dart';
import 'package:phonl/screens/settings.dart';

import '../audio/fakes.dart' show FakeEngine, FakeFocus;
import '../youtube/fake_stage.dart';
import 'fakes.dart';
import 'shots_test.dart' show screens, sideTitle;
import 'support.dart';

/// The deck with the real player, whose songs all last a minute. Nothing is drawn.
class Playback {
  Playback(this.t, {FakeLibrary? library}) : library = library ?? (Rig()..fill()).library {
    player = DevicePlayer(library: this.library, engine: engine, focus: FakeFocus());
    app = App(
        library: this.library,
        music: FakeMusic(),
        player: player,
        system: FakeSystem(),
        art: ArtStore(load: (_) async => throw UnimplementedError()),
        feedback: NoFeedback());
  }
  final WidgetTester t;
  final FakeLibrary library;
  final engine = FakeEngine();
  late final DevicePlayer player;
  late final App app;

  PlayerSnapshot get now => player.state.value;
  DeckMove? get move => app.deck.motion.value?.move;

  /// Which tape and side the deck says is in it, and the song.
  (String?, TapeSide?, int) get at => (app.deck.loaded?.tape.id, app.deck.loaded?.side, now.index);

  Future<void> wait(num seconds) async {
    for (var ms = 0; ms < seconds * 1000; ms += 250) {
      await t.pump(const Duration(milliseconds: 250));
    }
  }

  Future<void> close() async {
    app.dispose();
    await player.dispose();
  }
}

/// Like the system, passes through every state in between.
void see(WidgetTester t, AppLifecycleState to) {
  const order = [AppLifecycleState.resumed, AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
  while (t.binding.lifecycleState != to) {
    final at = order.indexOf(t.binding.lifecycleState ?? AppLifecycleState.resumed);
    t.binding.handleAppLifecycleStateChanged(order[at + (order.indexOf(to) - at).sign]);
  }
}

void main() {
  setUpAll(loadFonts);
  String title(Rig r) => r.app.nav.top.title.value;
  WheelListState list(WidgetTester t) => t.stateList<WheelListState>(find.byType(WheelList)).last;
  Cassette shown(WidgetTester t) => t.widget<Cassette>(find.byType(Cassette).last);
  Future<void> wait(WidgetTester t, int ms) async {
    for (var i = 0; i < ms; i += 50) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('playing a tape puts it in, and its side can be swapped right there', (t) async {
    final r = Rig()..fill();
    final m = r.library.mixtapes.first;
    await show(t, r);
    openTape(r.app, 'a');
    await settle(t);
    await t.tap(find.text('Play').first);
    await wait(t, 500);
    expect(title(r), 'Rainy bus rides', reason: 'the strip names the tape');
    expect(find.text('Putting in side A'), findsOneWidget);
    expect(r.app.deck.motion.value!.move, DeckMove.load);
    expect(r.player.state.value.queue, isEmpty, reason: 'nothing plays before it is in');
    await shoot(t, 'deck_load');
    await wait(t, 1500);
    expect((r.app.deck.motion.value, r.player.state.value.queue, r.player.state.value.sourceLabel), (null, m.sideA, sideTitle(m)));
    expect(find.byType(DeckView), findsOneWidget);
    expect((shown(t).turning, shown(t).side), (true, 'A'));

    await t.tap(find.bySemanticsLabel('Swap to side B'));
    await wait(t, 300);
    expect(r.app.deck.motion.value!.move, DeckMove.turn);
    expect(r.player.state.value.status, PlayerStatus.paused, reason: 'silent while it is being turned');
    await shoot(t, 'deck_turn');
    await wait(t, 1800);
    expect((r.player.state.value.queue, shown(t).side), (m.sideB, 'B'));
    // The page of the tape turned over along with it.
    r.app.input.menu();
    await settle(t);
    expect(find.text('Side B, song 1 of 2'), findsOneWidget);
    await wait(t, 2000);
  });

  testWidgets('an ended side offers to rewind, and says so', (t) async {
    final r = Rig()..fill();
    final m = r.library.mixtapes.first;
    r.player.put(queue: m.sideA, index: 3, status: PlayerStatus.paused, label: sideTitle(m), ended: true);
    r.app.openNowPlaying();
    await show(t, r);
    await shoot(t, 'deck_ended');
    expect(find.text('Swap to side B'), findsOneWidget);
    await t.tap(find.text('Rewind side A'));
    await t.pump();
    final before = shown(t).wound;
    await wait(t, 400);
    expect((shown(t).rewinding, shown(t).wound < before), (true, true));
    expect(find.text('Rewinding side A'), findsOneWidget);
    await wait(t, 2500);
    expect((r.player.state.value.index, r.player.state.value.status), (0, PlayerStatus.playing));
  });

  group('a mixtape plays like a playlist', () {
    void deck(String name, Future<void> Function(Playback p, Mixtape m) body, {FakeLibrary Function()? library}) {
      testWidgets(name, (t) async {
        addTearDown(() => see(t, AppLifecycleState.resumed));
        final p = Playback(t, library: library?.call());
        await body(p, p.library.mixtapes.first);
        await p.close();
      });
    }

    deck('from the first song of side A to the last of side B', (p, m) async {
      p.app.playTape(m, TapeSide.a);
      await p.wait(2);
      expect(p.at, ('a', TapeSide.a, 0));
      expect(p.now.queue, m.sideA);
      await p.wait(4 * 60.5 - 1.5);
      expect((p.move, p.app.deck.loaded!.side, p.now.status), (DeckMove.turn, TapeSide.b, PlayerStatus.loading));
      expect(p.engine.heard, isNull, reason: 'silent while it is being turned');
      await p.wait(3);
      expect((p.move, p.at, p.now.status), (null, ('a', TapeSide.b, 0), PlayerStatus.playing));
      expect(p.now.sourceLabel, 'Rainy bus rides, side B');
      await p.wait(122);
      expect((p.at, p.now.ended, p.app.deck.ended, p.app.deck.wound), (('a', TapeSide.b, 1), true, true, 1.0));
      expect([for (final a in deckActions(p.app)) a.label], ['Rewind side B', 'Swap to side A']);
      unawaited(p.player.toggle());
      await p.wait(0.5);
      expect(p.move, DeckMove.turn);
      await p.wait(3);
      expect((p.at, p.now.status), (('a', TapeSide.a, 0), PlayerStatus.playing), reason: 'play starts the mixtape over');
    });

    deck('changed while it plays, it plays as it is now', (p, m) async {
      p.app.playTape(m, TapeSide.a, 1);
      await p.wait(2);
      final [a, b, c, d] = m.sideA;
      final fresh = songs.firstWhere((t) => !m.songs.contains(t));
      await p.library.saveMixtape(m.copyWith(sideA: [a, b, c, fresh], sideB: [...m.sideB, d]));
      expect(p.now.queue, [a, b, c, fresh]);
      expect(p.now.current, b);
      await p.library.saveMixtape(p.library.mixtape(m.id)!.copyWith(note: 'Hello'));
      expect(p.now.queue, [a, b, c, fresh]);
      await p.wait(3 * 60.5 + 2);
      expect(p.at, ('a', TapeSide.b, 0));
      expect(p.now.queue, [...m.sideB, d]);
    });

    deck('with repeat on it is turned back to side A', (p, m) async {
      p.app.playTape(m, TapeSide.b, 1);
      await p.wait(2);
      await p.player.setLoop(LoopMode.all);
      await p.wait(61);
      expect((p.move, p.app.deck.loaded!.side), (DeckMove.turn, TapeSide.a));
      await p.wait(3);
      expect((p.at, p.now.status), (('a', TapeSide.a, 0), PlayerStatus.playing));
    });

    deck('with nothing on the back it rewinds when repeated, and ends otherwise', (p, _) async {
      final m = p.library.mixtapes[2];
      p.app.playTape(m, TapeSide.a, 1);
      await p.wait(2);
      await p.player.setLoop(LoopMode.all);
      await p.wait(61);
      expect((p.move, p.app.deck.loaded!.side), (DeckMove.rewind, TapeSide.a));
      await p.wait(3);
      expect((p.at, p.now.status), (('c', TapeSide.a, 0), PlayerStatus.playing));
      await p.player.setLoop(LoopMode.off);
      await p.wait(122);
      expect((p.at, p.now.ended, p.move), (('c', TapeSide.a, 1), true, null));
      unawaited(p.player.next());
      await p.wait(3);
      expect((p.at, p.now.status), (('c', TapeSide.a, 0), PlayerStatus.playing));
    });

    deck('next on the last song goes on to the other side, whichever it is', (p, m) async {
      p.app.playTape(m, TapeSide.a, 3);
      await p.wait(4);
      p.app.input.next();
      await p.wait(0.5);
      expect(p.move, DeckMove.turn);
      await p.wait(2);
      expect(p.at, ('a', TapeSide.b, 0));
      p.app.input.next();
      expect((p.move, p.now.index), (null, 1));
      p.app.input.next();
      await p.wait(2.5);
      expect((p.at, p.now.status), (('a', TapeSide.a, 0), PlayerStatus.playing));
    });

    deck('paused while it is being turned, it stands at the start of the other side', (p, m) async {
      p.app.playTape(m, TapeSide.a, 3);
      await p.wait(62.5);
      expect(p.move, DeckMove.turn);
      await p.player.pause();
      await p.wait(3);
      expect((p.at, p.now.status, p.move), (('a', TapeSide.b, 0), PlayerStatus.paused, null));
      expect(p.app.deck.wound, 0);
    });

    deck('something else chosen while it is being turned wins', (p, m) async {
      for (final choose in [
        () => p.app.play(songs, 5, label: 'Liked songs'),
        () => p.app.playTape(p.library.mixtapes[2], TapeSide.a, 1),
      ]) {
        p.app.playTape(m, TapeSide.a, 3);
        await p.wait(62.5);
        expect(p.move, DeckMove.turn);
        choose();
        final now = p.now.sourceLabel;
        await p.wait(5);
        expect((p.now.status, p.move), (PlayerStatus.playing, null));
        expect(p.now.sourceLabel, now == 'Liked songs' ? now : 'Long drive north, side A');
        await p.player.pause();
      }
    });

    deck('out of sight the other side starts at once', (p, m) async {
      p.app.playTape(m, TapeSide.a, 3);
      await p.wait(3);
      see(p.t, AppLifecycleState.paused);
      final moves = <DeckMotion?>[];
      p.app.deck.motion.addListener(() => moves.add(p.app.deck.motion.value));
      await p.wait(59.5);
      expect((p.at, p.now.status, moves.length), (('a', TapeSide.b, 0), PlayerStatus.playing, 0));
    });

    deck('out of sight in the middle of a move, it is over', (p, m) async {
      p.app.playTape(m, TapeSide.a, 3);
      await p.wait(62.25);
      expect(p.move, DeckMove.turn);
      see(p.t, AppLifecycleState.paused);
      await p.t.pump();
      expect((p.move, p.at, p.now.status), (null, ('a', TapeSide.b, 0), PlayerStatus.playing));
    });

    deck('shuffled, each side is mixed and the tape still runs forward', (p, _) async {
      final m = Mixtape(id: 'long', title: 'Long', createdAt: DateTime(2026), sideA: songs.sublist(0, 6), sideB: songs.sublist(4));
      p.library.mixtapes = [m];
      p.app.shuffleTape(m);
      await p.wait(2);
      var was = 0.0;
      for (final side in [m.sideA, m.sideB]) {
        expect((p.now.shuffle, p.now.index), (true, 0));
        expect(p.now.queue, unorderedEquals(side));
        was = 0;
        for (var i = 0; i < side.length * 60 - 4; i += 4) {
          await p.wait(4);
          expect(p.app.deck.wound, greaterThan(was));
          was = p.app.deck.wound;
        }
        expect(was, greaterThan(0.9));
        expect(deckLine(p.app), endsWith('song ${side.length} of ${side.length}'));
        await p.wait(9);
      }
      expect(p.now.ended, isTrue);
      p.app.playTape(m, TapeSide.a);
      await p.wait(3);
      expect((p.now.shuffle, p.now.index), (false, 0));
      expect(p.now.queue, m.sideA);
    });

    deck('one shuffle holds for the whole mixtape, and mixes only the side that is up', (p, _) async {
      final m = Mixtape(id: 'long', title: 'Long', createdAt: DateTime(2026), sideA: songs.sublist(0, 6), sideB: songs.sublist(4));
      p.library.mixtapes = [m];
      void mixed(TapeSide side) {
        expect((p.now.shuffle, p.app.deck.playing!.side), (true, side));
        expect(p.now.queue, unorderedEquals(m.side(side)));
      }

      p.app.playTape(m, TapeSide.b);
      await p.wait(3);
      p.app.shuffleTape(m);
      await p.wait(3);
      mixed(TapeSide.b);
      for (final side in [TapeSide.a, TapeSide.b]) {
        p.app.deck.swap();
        await p.wait(3);
        mixed(side);
      }
      p.app.playTape(m, TapeSide.a, 2);
      await p.wait(3);
      mixed(TapeSide.a);
      expect(p.now.current, m.sideA[2]);
      // Play is for the order on the tape.
      p.app.playTape(m, TapeSide.a);
      await p.wait(3);
      expect((p.now.shuffle, p.now.queue.first), (false, m.sideA.first));
    });

    deck('a song queued in between is played, and the tape goes on after it', (p, m) async {
      p.app.playTape(m, TapeSide.a, 3);
      await p.wait(3);
      await p.player.addToQueue(songs[6]);
      final before = p.app.deck.wound;
      await p.wait(61);
      expect((p.now.current, p.at.$1, p.at.$2), (songs[6], 'a', TapeSide.a));
      expect(p.app.deck.wound, greaterThan(before));
      await p.wait(63);
      expect(p.at, ('a', TapeSide.b, 0));
      expect(p.now.queue, m.sideB);
    });

    deck('songs that cannot play do not send it round for ever', (p, m) async {
      p.engine.onLoad = (_) => const AppFailure(FailureKind.unavailable, 'Gone.');
      p.app.playTape(m, TapeSide.a, 3);
      await p.wait(3);
      await p.player.setLoop(LoopMode.all);
      for (var i = 0; i < 2; i++) {
        p.app.input.next();
        await p.wait(20);
        expect((p.now.status, p.move), (PlayerStatus.failed, null));
      }
      expect(p.engine.loads.length, lessThan(6));
    });

    deck('of two with the same name the one that was put in is meant, also after a restart', (p, m) async {
      final twin = Mixtape(id: 'twin', title: m.title, createdAt: DateTime(2026), sideA: m.sideA, sideB: [songs[2]]);
      p.library.mixtapes = [m, twin];
      p.app.playTape(twin, TapeSide.a, 3);
      await p.wait(3);
      expect(p.at, ('twin', TapeSide.a, 3));
      final again = Playback(p.t, library: p.library);
      expect(again.at, ('twin', TapeSide.a, 3));
      await again.player.play();
      await p.wait(63);
      expect((again.at, again.now.current), (('twin', TapeSide.b, 0), songs[2]));
      await again.close();
      // Without the note the name has to do.
      p.library.settings.remove('playerTape');
      final last = Playback(p.t, library: p.library);
      expect(last.at.$1, 'twin', reason: 'the only one with that song');
      await last.close();
    });

    deck('renamed or deleted while it plays', (p, m) async {
      p.app.playTape(m, TapeSide.a, 3);
      await p.wait(3);
      await p.library.saveMixtape(m.copyWith(title: 'Other'));
      expect(p.at.$1, 'a');
      await p.wait(62);
      expect((p.at, p.now.sourceLabel), (('a', TapeSide.b, 0), 'Other, side B'));
      await p.library.deleteMixtape('a');
      expect(p.at.$1, isNull);
      await p.wait(125);
      expect((p.now.ended, p.move), (true, null));
    });

    deck('a very long side goes on after a restart, to its end', (p, _) async {
      final many = [for (var i = 0; i < 700; i++) song(1000 + i, 'Song $i', 'Someone', 200)];
      final m = Mixtape(id: 'many', title: 'Many', createdAt: DateTime(2026), sideA: many, sideB: [songs[0]]);
      p.library.mixtapes = [m];
      p.app.playTape(m, TapeSide.a, 60);
      await p.wait(3);
      await p.player.pause();
      final again = Playback(p.t, library: p.library);
      expect((again.now.queue.length, again.now.current), (500, many[60]));
      await again.player.jumpTo(499);
      await p.wait(62);
      expect((again.now.current, again.at.$2), (many[510], TapeSide.a));
      await again.player.jumpTo(again.now.queue.length - 1);
      await p.wait(64);
      expect(again.at, ('many', TapeSide.b, 0));
      await again.close();
    });

    deck('reduced motion: the other side is there at once', (p, m) async {
      p.t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(p.t.platformDispatcher.clearAllTestValues);
      p.app.playTape(m, TapeSide.a, 3);
      await p.wait(61);
      expect((p.at, p.now.status), (('a', TapeSide.b, 0), PlayerStatus.playing));
    });
  });

  testWidgets('songs of unknown length wind the tape and are seen on the strip', (t) async {
    final r = Rig()..fill();
    final files = [for (var i = 0; i < 4; i++) song(200 + i, 'Own song $i', 'Me', i == 2 ? 100 : 0, source: 'file')];
    for (final side in [files, files.sublist(0, 2)]) {
      final m = Mixtape(id: 'f', title: 'Own', createdAt: DateTime(2026), sideA: side);
      r.library.mixtapes = [m];
      var was = -1.0;
      for (var i = 0; i < side.length; i++) {
        r.player.put(queue: side, index: i, status: PlayerStatus.playing, label: sideTitle(m));
        for (final s in [0, 30]) {
          r.player.position.value = Duration(seconds: s);
          expect(r.app.deck.wound, greaterThan(was));
          was = r.app.deck.wound;
        }
      }
      expect(was, lessThanOrEqualTo(1));
    }
    r.app.openNowPlaying();
    r.player.put(queue: files, index: 1, status: PlayerStatus.playing, label: sideTitle(r.library.mixtapes.first));
    await show(t, r);
    expect(t.widget<TapeStrip>(find.byType(TapeStrip)).songs, everyElement(const Duration(seconds: 100)));
    await shoot(t, 'deck_unknown');
    expect(t.takeException(), isNull);
  });

  testWidgets('a side of a thousand songs, mixed', (t) async {
    final r = Rig()..fill();
    final many = [for (var i = 0; i < 1000; i++) song(1000 + i, 'Song $i', 'Someone', 150 + i % 90)];
    final m = Mixtape(id: 'm', title: 'A thousand songs', labelColor: 2, createdAt: DateTime(2026), sideA: many, sideB: many);
    r.library.mixtapes = [m];
    r.player.put(queue: many.reversed.toList(), index: 640, status: PlayerStatus.playing, label: sideTitle(m), shuffle: true, loop: LoopMode.all);
    r.app.openNowPlaying();
    await show(t, r);
    expect(r.app.deck.wound, closeTo(0.64, 0.01));
    expect(find.bySemanticsLabel('Shuffle on'), findsOneWidget);
    await shoot(t, 'deck_long');
    r.app.input.hold();
    await settle(t);
    final rows = {for (final w in list(t).widget.rows) w.label: w};
    expect((rows['Shuffle']!.detail, rows['Repeat']!.detail), ('On', 'Both sides'));
    rows['Shuffle']!.onSelect!();
    expect(r.player.state.value.shuffle, isFalse);
  });

  testWidgets('something else chosen while the tape goes in wins', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    r.app.playTape(r.library.mixtapes.first, TapeSide.a);
    await wait(t, 300);
    r.app.play(songs, 5, label: 'Liked songs');
    await wait(t, 2500);
    expect((r.player.state.value.current, r.player.state.value.sourceLabel), (songs[5], 'Liked songs'));
  });

  testWidgets('a blank side cannot be swapped to', (t) async {
    final r = Rig()..fill();
    final m = r.library.mixtapes[1];
    r.player.put(queue: m.sideA, index: 0, status: PlayerStatus.playing, label: sideTitle(m));
    await show(t, r);
    r.app.deck.swap();
    await t.pump();
    expect(r.app.nav.notice.value, startsWith('Side B is blank'));
    expect(r.app.deck.motion.value, isNull);
    await wait(t, 5000);
  });

  testWidgets('the tape fills its holder at every size', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    openTape(r.app, 'a');
    await settle(t);
    await t.tap(find.text('Play').first);
    await wait(t, 2000);
    expect(r.app.deck.loaded, isNotNull);
    final skin = SkinScope.of(t.element(find.byType(DeckView)));
    // Every quarter of a dot a deck can have, from the smallest window to a large screen.
    for (var dot = 1.0; dot <= 6; dot += 0.25) {
      await t.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: SkinScope(
            skin: skin,
            child: Align(
              alignment: Alignment.topLeft,
              child: OverflowBox(
                alignment: Alignment.topLeft,
                maxWidth: double.infinity,
                maxHeight: double.infinity,
                child: DeckView(app: r.app, size: Size(112 * dot, 72 * dot)),
              ),
            ),
          ),
        ),
      ));
      final deck = t.getRect(find.byType(DeckView)), tape = t.getRect(find.byType(Cassette));
      expect(deck.size, Size(112 * dot, 72 * dot));
      expect(tape, Rect.fromLTWH(10 * dot, 7 * dot, 92 * dot, 56 * dot), reason: 'dots of $dot');
    }
  });

  testWidgets('YouTube\'s picture steps aside for the deck, and is not loaded again', (t) async {
    final stage = FakeStage(), r = Rig(youtube: stage)..fill();
    final m = r.library.mixtapes.first;
    r.player.put(queue: m.sideA, index: 0, status: PlayerStatus.playing, label: sideTitle(m));
    r.app.openNowPlaying();
    await show(t, r);
    expect((find.byKey(const ValueKey('picture')).evaluate().length, stage.seen), (1, true));
    r.app.deck.swap();
    await wait(t, 300);
    expect((find.byKey(const ValueKey('picture')).evaluate().length, stage.seen), (0, false));
    expect(find.byType(DeckView), findsOneWidget);
    await wait(t, 2500);
    expect((find.byKey(const ValueKey('picture')).evaluate().length, stage.seen), (1, true));
    expect(r.player.state.value.queue, m.sideB);
  });

  testWidgets('a small player full of video still says it is a tape, and can swap it', (t) async {
    final r = Rig(youtube: FakeStage())..fill();
    final m = r.library.mixtapes.first;
    r.player.put(queue: m.sideA, index: 0, status: PlayerStatus.playing, label: sideTitle(m));
    r.app.openNowPlaying();
    await show(t, r, size: const Size(261, 408), dpr: 2);
    expect(find.textContaining('Side A: Last bus home'), findsWidgets);
    await shoot(t, 'deck_video');
    await t.tap(find.bySemanticsLabel('Swap to side B'));
    await wait(t, 2500);
    expect(r.player.state.value.queue, m.sideB);
    expect(find.textContaining('Side B: Low tide'), findsWidgets);
  });

  testWidgets('reduced motion: the tape is in at once', (t) async {
    final r = Rig()..fill();
    await show(t, r, still: true);
    r.app.playTape(r.library.mixtapes.first, TapeSide.a);
    await settle(t);
    expect(r.player.state.value.queue, r.library.mixtapes.first.sideA);
  });

  test('a tape can be read in every color', () {
    for (final (name, color) in tapeLabels) {
      expect(contrast(penOn(color), color), greaterThan(4.5), reason: name);
    }
  });

  testWidgets('every page but the first has a way back on the screen, twice', (t) async {
    for (final e in screens.entries) {
      if (e.key == 'home') continue;
      final r = Rig()..fill();
      await show(t, r);
      await e.value(t, r);
      await settle(t);
      final page = r.app.nav.top;
      expect(find.bySemanticsLabel('Go back'), findsOneWidget, reason: e.key);
      if (find.byType(WheelList).evaluate().isNotEmpty) {
        final rows = list(t);
        rows.select(999);
        await settle(t);
        final last = find.descendant(of: find.byType(WheelList).last, matching: find.text('Back'));
        expect(last, findsOneWidget, reason: e.key);
      }
      await t.tap(find.bySemanticsLabel('Go back'));
      await settle(t);
      expect(r.app.nav.pages.contains(page), isFalse, reason: e.key);
      await t.pumpWidget(const SizedBox());
      await wait(t, 700);
    }
  });

  testWidgets('choosing a color stays on the page, and another can follow', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    unawaited(r.app.nav.push('Color', (_) => const SkinScreen()));
    await settle(t);
    for (final (name, at) in [('Tuxedo', 4), ('Sailor', 5)]) {
      final row = find.text(name);
      await t.scrollUntilVisible(row, 60, scrollable: find.byType(Scrollable).last);
      await t.tap(row);
      await settle(t);
      expect((title(r), r.library.settings['skin']), ('Color', at));
    }
    r.app.input.menu();
    await settle(t);
    expect((r.app.trySkin.value, r.library.settings['skin']), (null, 5));
  });

  group('search while typing', () {
    Future<Rig> open(WidgetTester t, List<String> asked, {Duration takes = Duration.zero}) async {
      final r = Rig();
      r.music.onSearch = (q) async {
        asked.add(q);
        if (takes > Duration.zero) await Future<void>.delayed(takes);
        return [for (final s in songs) s.title.startsWith('L') ? s : song(int.parse(s.id.split(':').last), '$q ${s.title}', s.artist, 100)];
      };
      await show(t, r);
      r.app.openSearch();
      await settle(t);
      return r;
    }

    testWidgets('five songs, without Enter, and only once the typing pauses', (t) async {
      final asked = <String>[], r = await open(t, asked);
      for (final q in ['h', 'ha', 'har', 'harb']) {
        await t.enterText(find.byType(EditableText), q);
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(asked, isEmpty);
      await wait(t, 600);
      expect(asked, ['harb']);
      expect(t.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue, reason: 'typing goes on');
      expect(list(t).widget.rows.map((w) => w.label), ['Last bus home', 'harb ${songs[1].title}', 'harb ${songs[2].title}', 'harb ${songs[3].title}', 'harb ${songs[4].title}', 'All results']);
      expect(r.library.settings['searches'], isNull, reason: 'half a word is not worth keeping');
      await shoot(t, 'search_live');
      await t.tap(find.text('Last bus home'));
      await settle(t);
      expect(r.player.state.value.current, songs[0]);
      expect(r.library.settings['searches'], '["harb"]');
    });

    testWidgets('damaged searches from a backup do not break the page', (t) async {
      for (final bad in ['[1]', r'["\ud800", {}, "ok"]', '{}', 'x']) {
        final r = Rig();
        r.library.settings['searches'] = bad;
        await show(t, r);
        r.app.openSearch();
        await settle(t);
        expect(t.takeException(), isNull, reason: bad);
        expect(find.text('ok'), bad.contains('ok') ? findsOneWidget : findsNothing);
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a late answer does not replace a newer one', (t) async {
      final asked = <String>[];
      await open(t, asked, takes: const Duration(milliseconds: 700));
      await t.enterText(find.byType(EditableText), 'old');
      await wait(t, 600);
      await t.enterText(find.byType(EditableText), 'new');
      await wait(t, 500);
      expect(find.textContaining('old '), findsNothing);
      await wait(t, 1200);
      expect(asked, ['old', 'new']);
      expect(find.textContaining('new '), findsWidgets);
    });

    testWidgets('after a refusal it waits to be asked', (t) async {
      final asked = <String>[], r = await open(t, asked);
      r.music.onSearch = (q) async {
        asked.add(q);
        throw const AppFailure(FailureKind.rateLimited, 'Too busy.');
      };
      await t.enterText(find.byType(EditableText), 'har');
      await wait(t, 600);
      await t.enterText(find.byType(EditableText), 'harb');
      await wait(t, 600);
      expect(asked, ['har']);
      await t.tap(find.text('Search for harb'));
      await settle(t);
      expect(asked, ['har', 'harb']);
      expect(find.text('Too busy.'), findsOneWidget);
    });

    testWidgets('a link is not searched for', (t) async {
      final asked = <String>[];
      await open(t, asked);
      await t.enterText(find.byType(EditableText), 'https://www.youtube.com/watch?v=x');
      await wait(t, 700);
      expect(asked, isEmpty);
    });
  });

  test('the glyphs are drawn whole', () {
    for (final g in [Glyph.back, Glyph.rewind, Glyph.swap]) {
      expect(g.rows.map((r) => r.length).toSet(), hasLength(1), reason: g.name);
    }
  });
}
