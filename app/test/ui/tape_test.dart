/// The cassette deck, from putting a tape in to rewinding it, and the ways back from every page.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundlounge/core/contracts.dart';
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/device/cassette.dart';
import 'package:soundlounge/device/pixel.dart';
import 'package:soundlounge/device/skin.dart';
import 'package:soundlounge/device/wheel_list.dart';
import 'package:soundlounge/screens/deck.dart';
import 'package:soundlounge/screens/deck_view.dart';
import 'package:soundlounge/screens/mixtapes.dart';
import 'package:soundlounge/screens/settings.dart';

import '../youtube/fake_stage.dart';
import 'fakes.dart';
import 'shots_test.dart' show screens, sideTitle;
import 'support.dart';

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
    await t.tap(find.text('Play side A'));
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
    expect(find.text('Swap to side A'), findsOneWidget);
    expect(find.text(m.sideB.first.title), findsWidgets);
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

  testWidgets('with repeat on the player waits for the tape to rewind', (t) async {
    final r = Rig()..fill();
    final m = r.library.mixtapes.first;
    await show(t, r);
    expect(r.player.beforeRepeat!(), isNull, reason: 'no tape, no waiting');
    r.player.put(queue: m.sideA, index: 3, status: PlayerStatus.playing, label: sideTitle(m), loop: LoopMode.all);
    var done = false;
    unawaited(r.player.beforeRepeat!()!.then((_) => done = true));
    await wait(t, 200);
    expect((done, r.app.deck.motion.value!.move), (false, DeckMove.rewind));
    await wait(t, 2500);
    expect((done, r.app.deck.motion.value), (true, null));
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    expect(r.player.beforeRepeat!(), isNull, reason: 'out of sight it starts over at once');
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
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
    await t.tap(find.text('Play side A'));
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
