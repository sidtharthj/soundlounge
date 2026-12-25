import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundlounge/core/contracts.dart';
import 'package:soundlounge/device/wheel_list.dart';
import 'package:soundlounge/screens/settings.dart';
import 'package:soundlounge/screens/tracks.dart';
import 'package:soundlounge/youtube/stage_layout.dart';

import '../ui/fakes.dart';
import '../ui/shots_test.dart' show youTubeSongs;
import '../ui/support.dart';
import 'fake_stage.dart';

void main() {
  setUpAll(loadFonts);
  final picture = find.byKey(const ValueKey('picture'));

  Rig rig(FakeStage stage) => Rig(youtube: stage)
    ..fill()
    ..player.put(queue: youTubeSongs, index: 0, status: PlayerStatus.playing, label: 'Search: hits');

  test('a spot is either large enough or none', () {
    for (var w = 240.0; w < 1500; w += 37) {
      for (var h = 240.0; h < 1100; h += 41) {
        for (final text in const [1.0, 1.3, 1.5]) {
          for (final now in const [true, false]) {
            final screen = Size(w, h), scale = (w < h ? w : h) / 400;
            final s = stageSpot(screen,
                scale: scale.clamp(1, 1.7), strip: 34, text: TextScaler.linear(text), nowPlaying: now, shrink: h < 400 ? 0.8 : 1);
            if (s == null) continue;
            final real = (s.frame.deflate(stageFrame).size) * (h < 400 ? 0.8 : 1);
            expect(real.width > 199.99 && real.height > 199.99, isTrue, reason: '$screen');
            expect(s.frame.right <= w && s.frame.bottom <= h + 0.01 && s.frame.top >= 34, isTrue, reason: '$screen');
            if (s.docked) expect(s.frame.top - 34, greaterThanOrEqualTo(132), reason: '$screen');
          }
        }
      }
    }
  });

  for (final size in const [Size(360, 640), Size(412, 915), Size(420, 800), Size(915, 412), Size(1280, 800), Size(1600, 1000)]) {
    for (final text in const [1.0, 1.3]) {
      testWidgets('Now playing gives the picture its room at ${size.width.round()}x${size.height.round()}, text $text', (t) async {
        final stage = FakeStage(), r = rig(stage);
        await show(t, r, size: size, text: text);
        r.app.openNowPlaying();
        await settle(t);
        expect(t.takeException(), isNull);
        final box = t.getRect(picture);
        expect(stage.seen, isTrue);
        expect(box.width > 199.99 && box.height > 199.99, isTrue, reason: '$box');
        for (final other in [find.text(youTubeSongs[0].title), find.bySemanticsLabel('Volume'), find.bySemanticsLabel('Like')]) {
          expect(t.getRect(other.first).overlaps(box), isFalse);
        }
        // The very middle and the corners belong to the player, whatever else is on the screen.
        r.app.nav.say('A long notice that goes on for a while, so that it needs more than one line on every screen there is.');
        await t.pump();
        for (final at in [box.center, box.topLeft + const Offset(2, 2), box.bottomRight - const Offset(2, 2)]) {
          expect(t.hitTestOnBinding(at).path.any((e) => e.target == t.renderObject(picture)), isTrue);
        }
      });
    }
  }

  testWidgets('at the size the window starts with', (t) async {
    final stage = FakeStage(), r = rig(stage);
    await show(t, r, size: const Size(330, 620));
    r.app.openNowPlaying();
    await settle(t);
    expect(t.takeException(), isNull);
    final box = t.getRect(picture), title = t.getRect(find.text(youTubeSongs[0].title).last);
    expect(box.width > 199.99 && box.height > 199.99, isTrue, reason: '$box');
    expect(title.top, greaterThanOrEqualTo(box.bottom));
    t.view.physicalSize = const Size(220, 390) * t.view.devicePixelRatio;
    await settle(t);
    expect((stage.seen, picture.evaluate().length), (false, 0));
    expect(r.app.nav.notice.value, 'YouTube needs a larger window to play.');
  });

  testWidgets('started in a window that is too small, it says why nothing plays', (t) async {
    final stage = FakeStage()..active.value = false, r = rig(stage);
    r.player.put(status: PlayerStatus.paused);
    await show(t, r, size: const Size(220, 390));
    r.app.openNowPlaying();
    await settle(t);
    r.player.put(status: PlayerStatus.loading);
    stage.active.value = true;
    await t.pump();
    await t.pump();
    expect(r.app.nav.notice.value, 'YouTube needs a larger window to play.');
    r.app.nav.hush();
    // Asked for again, it has paused itself before the next picture is drawn.
    r.player.put(status: PlayerStatus.paused);
    await t.pump();
    r.player
      ..put(status: PlayerStatus.playing)
      ..put(status: PlayerStatus.paused);
    await t.pump();
    expect(r.app.nav.notice.value, 'YouTube needs a larger window to play.');
    await settle(t);
  });

  testWidgets('elsewhere it is docked, clear of the list, the notice and the page slide', (t) async {
    final stage = FakeStage(), r = rig(stage);
    await show(t, r);
    unawaited(r.app.nav.push('Liked songs', (_) => const LikedScreen()));
    await t.pump(const Duration(milliseconds: 60));
    expect(stage.seen, isTrue);
    await settle(t);
    r.app.nav.say('Added to the queue.');
    await t.pump();
    final box = t.getRect(picture);
    expect(box.height, greaterThan(199.99));
    expect(t.getRect(find.byType(WheelList).last).bottom, lessThanOrEqualTo(box.top));
    expect(t.getRect(find.byType(WheelList).last).height, greaterThanOrEqualTo(3 * 44));
    expect(t.getRect(find.text('Added to the queue.')).bottom, lessThan(box.top));
  });

  testWidgets('without room it is taken away, and the reason is said', (t) async {
    final stage = FakeStage(), r = rig(stage);
    await show(t, r, size: const Size(360, 640));
    r.app.openNowPlaying();
    await settle(t);
    expect(stage.seen, isTrue);
    r.app.input.menu();
    await settle(t);
    expect((stage.seen, picture.evaluate().length), (false, 0));
    expect(r.app.nav.notice.value, 'YouTube pauses when its picture is hidden.');
  });

  testWidgets('hidden, minimised or behind a keyboard it is not visible', (t) async {
    final stage = FakeStage(), r = rig(stage);
    await show(t, r);
    expect(stage.seen, isTrue);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    expect(stage.seen, isFalse);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await settle(t);
    expect(stage.seen, isTrue);
    t.view.viewInsets = const FakeViewPadding(bottom: 500);
    await settle(t);
    expect(stage.seen, isFalse);
  });

  testWidgets('it leaves with the song', (t) async {
    final stage = FakeStage(), r = rig(stage);
    await show(t, r);
    expect(picture, findsOneWidget);
    r.player.put(queue: songs, index: 0);
    await settle(t);
    expect((picture.evaluate().length, stage.seen), (0, false));
  });

  testWidgets('settings: sign in, refused, sign out', (t) async {
    final stage = FakeStage()..active.value = false;
    final r = Rig(youtube: stage);
    await show(t, r);
    unawaited(r.app.nav.push('Settings', (_) => const SettingsScreen()));
    await settle(t);
    await t.tap(find.text('YouTube'));
    await settle(t);
    await t.tap(find.text('Sign out'));
    await settle(t);
    expect(stage.signedOut, 1);
    await t.tap(find.text('Sign in to YouTube'));
    await settle(t);
    expect(find.text('Google'), findsOneWidget);
    stage.done!(false);
    await settle(t);
    expect(r.app.nav.notice.value, 'Google does not allow signing in here.');
    expect(find.text('Sign in to YouTube'), findsNothing);
    expect(find.textContaining('Google does not allow signing in from inside this app'), findsOneWidget);
  });
}
