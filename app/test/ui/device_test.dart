import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundlounge/core/contracts.dart';
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/device/click_wheel.dart';
import 'package:soundlounge/device/dithered_art.dart';
import 'package:soundlounge/device/wheel_list.dart';
import 'package:soundlounge/screens/now_playing.dart';
import 'package:soundlounge/screens/settings.dart';
import 'package:soundlounge/screens/tracks.dart';

import 'fakes.dart';
import 'shots_test.dart' show screens, spotifySongs, youTubeSongs;
import 'support.dart';

void main() {
  setUpAll(loadFonts);

  String title(Rig r) => r.app.nav.top.title.value;
  int row(WidgetTester t) => t.stateList<WheelListState>(find.byType(WheelList)).last.selected;
  Offset ring(WidgetTester t, double dx, double dy) {
    final b = t.getRect(find.byType(ClickWheel));
    return b.center + Offset(dx, dy) * b.width / 2;
  }

  testWidgets('a finger on the wheel scrolls, the centre opens, MENU goes back', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    await spin(t, 3);
    expect(row(t), 3);
    await spin(t, -1);
    expect(row(t), 2);
    await t.tapAt(ring(t, 0, 0));
    await settle(t);
    expect(title(r), 'Playlists');
    await t.tapAt(ring(t, 0, -0.62));
    await settle(t);
    expect(title(r), 'Home');
    expect(row(t), 2, reason: 'the list keeps its place');
  });

  testWidgets('holding MENU goes home from anywhere', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    unawaited(r.app.nav.push('One', (_) => const LikedScreen()));
    await settle(t);
    unawaited(r.app.nav.push('Two', (_) => const RecentScreen()));
    await settle(t);
    final g = await t.startGesture(ring(t, 0, -0.62));
    await t.pump(const Duration(milliseconds: 700));
    await g.up();
    await settle(t);
    expect(r.app.nav.canPop, isFalse);
  });

  testWidgets('previous, next and play are where they are printed', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    await t.tapAt(ring(t, 0.62, 0));
    await t.pump();
    expect(r.player.calls, isEmpty);
    expect(r.app.nav.notice.value, contains('Nothing to play'));
    r.player.put(queue: songs, index: 0, status: PlayerStatus.playing);
    await t.tapAt(ring(t, 0.62, 0));
    await t.tapAt(ring(t, -0.62, 0));
    await t.tapAt(ring(t, 0, 0.62));
    expect(r.player.calls, ['next', 'previous', 'toggle']);
  });

  testWidgets('keyboard', (t) async {
    final r = Rig()..fill();
    r.player.put(queue: songs, index: 0, status: PlayerStatus.playing);
    await show(t, r);
    for (var i = 0; i < 4; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    await t.pump();
    expect(row(t), 4);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t);
    expect(title(r), 'Liked songs');
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(r.player.calls, ['toggle', 'next', 'previous']);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(title(r), 'Home');
    await t.sendKeyEvent(LogicalKeyboardKey.slash);
    await settle(t);
    expect(title(r), 'Search');
    // Space and backspace now belong to the text.
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.sendKeyEvent(LogicalKeyboardKey.backspace);
    await settle(t);
    expect(title(r), 'Search');
    expect(r.player.calls.length, 3);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(title(r), 'Home');
  });

  testWidgets('touch and mouse wheel', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    await t.tap(find.text('Liked songs'));
    await settle(t);
    expect(title(r), 'Liked songs');
    final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(t.getCenter(find.text('Paper kites')));
    await t.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
    await t.pump();
    expect(row(t), 1, reason: 'one notch is one row, even over a list');
    await t.tap(find.text('Paper kites'));
    await settle(t);
    expect(title(r), 'Now playing');
    expect(r.player.state.value.current, songs[3]);
  });

  testWidgets('options stay on their song when the next one starts', (t) async {
    final r = Rig();
    await show(t, r);
    r.player.put(queue: songs, index: 0, status: PlayerStatus.playing);
    unawaited(r.app.nav.push('Options', (_) => PlayingOptions(track: songs[0])));
    await settle(t);
    r.player.put(index: 3);
    await settle(t);
    expect(find.text(songs[3].title), findsNothing);
    await t.tap(find.text('Like'));
    await settle(t);
    expect(r.app.library.liked, [songs[0]]);
  });

  testWidgets('holding the centre opens the options of a song', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    unawaited(r.app.nav.push('Liked songs', (_) => const LikedScreen()));
    await settle(t);
    final g = await t.startGesture(ring(t, 0, 0));
    await t.pump(const Duration(milliseconds: 600));
    await g.up();
    await settle(t);
    expect(title(r), 'Song options');
    await t.tap(find.text('Add to queue'));
    await settle(t);
    expect(r.player.state.value.queue, [songs[0]]);
    expect(title(r), 'Liked songs');
  });

  testWidgets('on Now playing the wheel is volume, then seek after a press', (t) async {
    final r = Rig()..fill();
    r.player.put(queue: songs, index: 0, status: PlayerStatus.playing, volume: 0.5);
    r.app.openNowPlaying();
    await show(t, r);
    await spin(t, 4);
    expect(r.player.state.value.volume, 0.625);
    await t.tapAt(ring(t, 0, 0));
    await t.pump();
    expect(find.text('Seek'), findsOneWidget);
    await spin(t, 5);
    await t.pump(const Duration(milliseconds: 400));
    expect(r.player.position.value.inSeconds, greaterThanOrEqualTo(10));
    expect(r.player.state.value.volume, 0.625);
    await t.pump(const Duration(seconds: 7));
    expect(find.text('Seek'), findsNothing, reason: 'goes back to volume when left alone');
  });

  testWidgets('the wheel works again when music starts on an empty Now playing', (t) async {
    final r = Rig();
    r.app.openNowPlaying();
    await show(t, r);
    expect(find.text('Nothing playing'), findsOneWidget);
    r.player.put(queue: songs, index: 0, status: PlayerStatus.playing);
    await settle(t);
    await spin(t, 2);
    expect(r.player.state.value.volume, closeTo(0.5625, 1e-9));
  });

  testWidgets('make a tape, add songs until one does not fit, move one, turn it over', (t) async {
    final r = Rig()..fill();
    r.library.mixtapes = [];
    r.library.liked = [song(50, 'Long one', 'A', 1500), song(51, 'Short one', 'B', 200), song(52, 'Another long one', 'C', 1500)];
    await show(t, r);
    await t.tap(find.text('Mixtapes'));
    await settle(t);
    await t.tap(find.text('New tape'));
    await settle(t);
    await t.tap(find.text('Name'));
    await settle(t);
    await t.enterText(find.byType(EditableText), 'Test tape');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    await t.drag(find.text('Label'), const Offset(0, -200));
    await t.tap(find.text('Make tape'));
    await settle(t);
    await settle(t);
    expect(title(r), 'Test tape');
    await t.tap(find.text('Add songs'));
    await settle(t);
    await t.tap(find.text('Liked songs').last);
    await settle(t);
    await t.tap(find.text('Long one'));
    await settle(t);
    await t.tap(find.text('Long one'));
    await settle(t);
    expect(r.app.nav.notice.value, contains('already on this side'));
    await t.tap(find.text('Another long one'));
    await settle(t);
    expect(r.app.nav.notice.value, startsWith('Too long for side A by'));
    await t.tap(find.text('Short one'));
    await settle(t);
    final id = r.library.mixtapes.single.id;
    expect(r.library.mixtape(id)!.sideA.length, 2);
    r.app.input.menu();
    await settle(t);
    r.app.input.menu();
    await settle(t);
    // Pick up the first song and put it second.
    r.app.input.step(2);
    await t.pump();
    r.app.input.hold();
    await settle(t);
    final move = find.text('Move on the tape');
    await t.scrollUntilVisible(move, 80, scrollable: find.byType(Scrollable).last);
    await t.tap(move);
    await settle(t);
    r.app.input.step(1);
    r.app.input.select();
    await settle(t);
    expect(r.library.mixtape(id)!.sideA.map((s) => s.title), ['Short one', 'Long one']);
  });

  testWidgets('search: nothing found, an error and a retry all lead somewhere', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    r.app.openSearch();
    await settle(t);
    r.sources.audius.onSearch = (_) async => [];
    await t.enterText(find.byType(EditableText), 'zzz');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await settle(t);
    expect(find.text('No songs found'), findsOneWidget);
    r.sources.archive.failure = const AppFailure(FailureKind.rateLimited, 'Too busy.');
    await t.tap(find.text('Search Internet Archive'));
    await settle(t);
    expect(find.text('Too busy.'), findsOneWidget);
    r.sources.archive.failure = null;
    await t.tap(find.text('Try again'));
    await settle(t);
    expect(find.text('Last bus home'), findsOneWidget);
  });

  testWidgets('a search that found something is offered again next time', (t) async {
    final r = Rig();
    await show(t, r);
    r.app.openSearch();
    await settle(t);
    expect(find.text('Jazz'), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'harbour');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await settle(t);
    r.app.input.menu();
    await settle(t);
    r.app.openSearch();
    await settle(t);
    await t.tap(find.text('harbour'));
    await settle(t);
    expect(find.text('Last bus home'), findsOneWidget);
  });

  testWidgets('scrolling with the wheel always stops on whole rows', (t) async {
    final r = Rig();
    r.library.liked = [for (var i = 0; i < 25; i++) song(1000 + i, 'Song $i', 'Someone', 100)];
    await show(t, r);
    unawaited(r.app.nav.push('Liked songs', (_) => const LikedScreen()));
    await settle(t);
    final scroll = t.state<ScrollableState>(find.byType(Scrollable).last).position;
    for (var i = 1; i < 25; i++) {
      r.app.input.step(1);
      await t.pump();
      expect(row(t), i);
      expect(scroll.pixels % 56, closeTo(0, 0.01), reason: 'row $i');
      expect(i * 56 + 56 - scroll.pixels, lessThanOrEqualTo(scroll.viewportDimension + 0.01), reason: 'row $i is in full view');
    }
  });

  testWidgets('YouTube is there unless it is switched off', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    expect(r.app.searchable.map((s) => s.key), ['audius', 'archive', 'youtube']);
    r.app.play(youTubeSongs, 0);
    await settle(t);
    expect(r.player.state.value.queue, youTubeSongs);
    r.library.settings['source'] = 'youtube';
    unawaited(r.app.nav.push('YouTube', (_) => const YouTubeSetting()));
    await settle(t);
    await t.tap(find.text('Switch off'));
    await settle(t);
    expect(r.player.state.value.status, PlayerStatus.paused);
    expect(r.library.settings['source'], 'audius');
    expect(r.app.searchable.map((s) => s.key), ['audius', 'archive']);
    r.app.play([youTubeSongs[1]], 0);
    await settle(t);
    expect(r.player.state.value.queue, youTubeSongs, reason: 'nothing new was started');
    expect(r.app.nav.notice.value, startsWith('YouTube is switched off.'));
  });

  testWidgets('a Spotify cover is whole and untouched, and leads to Spotify', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    await screens['now_spotify']!(t, r);
    await settle(t);
    await loadArt(t);
    expect(find.byType(DitheredArt), findsNothing);
    expect(find.bySemanticsLabel('Like'), findsNothing);
    final image = t.widget<Image>(find.byType(Image));
    expect(image.fit, BoxFit.contain);
    expect(image.image, isA<MemoryImage>());
    await t.tap(find.text('Play on Spotify'));
    await settle(t);
    expect(r.system.opened, [Uri.parse(spotifySongs[0].link!)]);
  });

  testWidgets('trying a skin and going back undoes it', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    unawaited(r.app.nav.push('Settings', (_) => const SettingsScreen()));
    await settle(t);
    await t.tap(find.text('Colour'));
    await settle(t);
    r.app.input.step(2);
    await settle(t);
    expect(r.app.trySkin.value, 2);
    r.app.input.menu();
    await settle(t);
    expect(r.app.trySkin.value, isNull);
    expect(r.library.settings['skin'], isNull);
  });

  testWidgets('a long list speeds up under a fast finger and shows where it is', (t) async {
    final r = Rig();
    r.library.liked = [for (var i = 0; i < 200; i++) song(1000 + i, 'Song $i', 'Someone', 100)];
    await show(t, r);
    unawaited(r.app.nav.push('Liked songs', (_) => const LikedScreen()));
    await settle(t);
    r.app.input.step(2, 4);
    await t.pump();
    expect(row(t), 16);
    expect(find.text('Song 16'), findsOneWidget);
  });

  testWidgets('screen readers can turn and press the wheel', (t) async {
    final handle = t.ensureSemantics();
    final r = Rig()..fill();
    await show(t, r);
    for (final label in ['Menu', 'Previous', 'Next', 'Play', 'Select', 'Wheel']) {
      expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
    }
    t.semantics.increase(find.semantics.byLabel('Wheel'));
    await t.pump();
    expect(row(t), 1);
    handle.dispose();
  });

  testWidgets('reduced motion: no slide', (t) async {
    final r = Rig()..fill();
    await show(t, r, still: true);
    r.app.openSearch();
    await t.pump();
    expect(r.app.nav.leaving, isNull);
    expect(t.getTopLeft(find.byType(WheelList).last).dx, lessThan(40));
  });

  for (final size in const [Size(360, 640), Size(412, 915), Size(420, 800), Size(915, 412), Size(1280, 800), Size(1600, 1000)]) {
    for (final text in const [1.0, 1.3]) {
      testWidgets('nothing overflows at ${size.width.round()}x${size.height.round()}, text $text', (t) async {
        for (final e in screens.entries) {
          final r = Rig()..fill();
          await show(t, r, size: size, text: text);
          await e.value(t, r);
          await settle(t);
          expect(t.takeException(), isNull, reason: e.key);
          await t.pumpWidget(const SizedBox());
        }
      });
    }
  }
}
