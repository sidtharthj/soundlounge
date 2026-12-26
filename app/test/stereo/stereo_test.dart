/// The stereo: that everything has its place at every size, that every control does its job, and that
/// changing faces changes nothing else.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phonl/core/contracts.dart';
import 'package:phonl/core/models.dart';
import 'package:phonl/desktop/desktop_window.dart';
import 'package:phonl/device/click_wheel.dart';
import 'package:phonl/device/device_nav.dart';
import 'package:phonl/device/device_shell.dart';
import 'package:phonl/device/dithered_art.dart';
import 'package:phonl/device/cassette.dart';
import 'package:phonl/device/wheel_list.dart';
import 'package:phonl/screens/home.dart';
import 'package:phonl/screens/tracks.dart';
import 'package:phonl/stereo/front_key.dart';
import 'package:phonl/stereo/knob.dart';
import 'package:phonl/stereo/side_displays.dart';
import 'package:phonl/stereo/station.dart';
import 'package:phonl/stereo/stereo.dart';
import 'package:phonl/stereo/stereo_layout.dart';
import 'package:phonl/youtube/stage_layout.dart';

import '../ui/fakes.dart';
import '../ui/shots_test.dart' show screens, youTubeSongs, sideTitle;
import '../ui/support.dart';
import '../youtube/fake_stage.dart';
import 'support.dart';

/// Remembers everything it is told, and whether its picture was ever thrown away.
class WatchedStage extends FakeStage {
  final told = <bool>[];
  int made = 0, gone = 0;
  @override
  set visible(bool v) {
    told.add(v);
    super.visible = v;
  }

  @override
  Widget build(BuildContext context) => _Web(this);
}

class _Web extends StatefulWidget {
  const _Web(this.stage);
  final WatchedStage stage;
  @override
  State<_Web> createState() => _WebState();
}

class _WebState extends State<_Web> {
  @override
  void initState() {
    super.initState();
    widget.stage.made++;
  }

  @override
  void dispose() {
    widget.stage.gone++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const ColoredBox(key: ValueKey('picture'), color: Color(0xFF8A2020));
}

const sizes = [
  Size(1024, 576),
  Size(1280, 720),
  laptop,
  Size(1920, 1080),
  Size(2560, 1080),
  Size(3840, 2160),
  Size(1280, 1024),
  Size(1080, 1920),
];

void main() {
  setUpAll(loadFonts);
  final picture = find.byKey(const ValueKey('picture'));

  Rig rig({FakeStage? stage, List<Track>? queue, int index = 0}) => Rig(youtube: stage ?? (FakeStage()..active.value = false))
    ..fill()
    ..player.put(queue: queue ?? songs, index: index, status: PlayerStatus.playing, label: 'Search: hits');

  String title(Rig r) => r.app.nav.top.title.value;
  int row(WidgetTester t) => t.stateList<WheelListState>(find.byType(WheelList)).last.selected;
  Finder key(String label) => find.byWidgetPredicate((w) => w is FrontKey && w.label == label);
  final volume = find.byType(VolumeKnob), tuning = find.byType(Knob).last;

  test('at any size the picture is at the top right, large enough, never more than a quarter wide, and clear of the rest', () {
    for (var w = 700.0; w < 5200; w += 83) {
      for (var h = 540.0; h < 2900; h += 71) {
        for (final text in const [1.0, 1.5]) {
          final size = Size(w, h);
          if (!stereoFits(size)) continue;
          final l = StereoLayout(size, TextScaler.linear(text));
          final why = '$size, text $text', web = l.picture.deflate(stageFrame), frame = l.picture.inflate(l.rim);
          expect(web.width > 199.99 && web.height > 199.99, isTrue, reason: '$why $web');
          if (w >= 1000) expect(frame.width / w, lessThanOrEqualTo(0.25), reason: why);
          expect(frame.width / w, lessThan(0.34), reason: why);
          expect(frame.center.dx, greaterThan(w * 0.7), reason: why);
          expect(frame.top, lessThan(h * 0.1), reason: why);
          final parts = [l.station, l.main, l.picture, l.next, l.keys];
          for (final p in [...parts, ...l.grilles, ...l.bezels]) {
            expect(p.left >= 0 && p.top >= 0 && p.right <= w + 0.01 && p.bottom <= h + 0.01, isTrue, reason: '$why $p');
            expect(p.width > 0 && p.height > 0, isTrue, reason: '$why $p');
          }
          for (var i = 0; i < parts.length; i++) {
            for (var j = i + 1; j < parts.length; j++) {
              expect(parts[i].deflate(0.01).overlaps(parts[j]), isFalse, reason: '$why $i $j');
            }
          }
          for (final c in [l.volume, l.tuning]) {
            final knob = Rect.fromCircle(center: c, radius: l.knob / 2);
            expect(l.deck.contains(knob.topLeft) && l.deck.contains(knob.bottomRight), isTrue, reason: why);
            expect(knob.overlaps(l.keys), isFalse, reason: why);
            expect(l.knob, greaterThanOrEqualTo(80), reason: why);
          }
          // Four rows of a list at the very least, three with the largest text.
          final rows = (l.main.height / l.mainScale - 34 * text) / (44 * (text > 1 ? 1.23 : 1));
          expect(rows, greaterThan(text > 1 ? 2 : 3), reason: why);
        }
      }
    }
  });

  test('where the screen allows it, the picture has the shape of a film', () {
    for (final size in const [Size(1512, 851), laptop, Size(1920, 1080), Size(2560, 1080), Size(3840, 2160), Size(3440, 1440)]) {
      final web = StereoLayout(size, TextScaler.noScaling).picture.deflate(stageFrame);
      expect(web.width / web.height, closeTo(16 / 9, size.width < 1600 ? 0.05 : 0.02), reason: '$size');
      expect(StereoLayout(size, TextScaler.noScaling).picture.width / size.width, greaterThan(0.17), reason: '$size');
    }
  });

  for (final size in sizes) {
    for (final text in const [1.0, 1.5]) {
      testWidgets('nothing overflows at ${size.width.round()}x${size.height.round()}, text $text', (t) async {
        for (final e in screens.entries) {
          final r = rig();
          await showBig(t, r, size: size, text: text);
          await e.value(t, r);
          await settle(t);
          expect(t.takeException(), isNull, reason: e.key);
          expect(find.byType(Stereo), findsOneWidget);
          await t.pumpWidget(const SizedBox());
        }
      }, timeout: const Timeout(Duration(minutes: 2)));
    }

    testWidgets('YouTube plays on whatever is open at ${size.width.round()}x${size.height.round()}', (t) async {
      final stage = WatchedStage(), r = rig(stage: stage, queue: youTubeSongs);
      await showBig(t, r, size: size);
      final box = t.getRect(picture);
      expect(box.width > 199.99 && box.height > 199.99, isTrue, reason: '$box');
      for (final e in homeEntries(r.app)) {
        await t.tap(key(e.title));
        await settle(t);
        r.app.nav.say('A long notice that goes on for a while, so that it needs more than one line on every screen there is.');
        await t.pump();
        expect(t.getRect(picture), box, reason: e.title);
        for (final at in [box.center, box.topLeft + const Offset(1, 1), box.bottomRight - const Offset(1, 1), box.topRight + const Offset(-1, 1)]) {
          expect(t.hitTestOnBinding(at).path.first.target, t.renderObject(picture), reason: e.title);
        }
      }
      expect((stage.told.contains(false), stage.made, stage.gone), (false, 1, 0));
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('the picture is YouTube\'s, else the tape, else the cover, and in the same place', (t) async {
    final stage = FakeStage(), r = rig(stage: stage, queue: youTubeSongs);
    await showBig(t, r);
    expect(picture, findsOneWidget);
    final box = t.getRect(find.byType(StageView));
    stage.active.value = false;
    await settle(t);
    expect((picture.evaluate().length, find.byType(DitheredArt).evaluate().length), (0, 1));
    expect(t.getRect(find.byType(PictureDisplay)), box);
    r.player.put(queue: r.library.mixtapes.first.sideA, index: 1, status: PlayerStatus.playing, label: sideTitle(r.library.mixtapes.first));
    await settle(t);
    expect(find.descendant(of: find.byType(PictureDisplay), matching: find.byType(Cassette)), findsOneWidget);
    r.player.put(queue: const [], index: -1, status: PlayerStatus.idle);
    await settle(t);
    expect(find.byType(DitheredArt), findsNothing);
    expect(find.text('Nothing playing'), findsOneWidget);
  });

  group('changing faces', () {
    testWidgets('leaves YouTube\'s page, the pages, the selection and the music alone', (t) async {
      final stage = WatchedStage(), r = rig(stage: stage, queue: youTubeSongs);
      final housing = BigHousing(big: false);
      desktopHousing = housing;
      addTearDown(() => desktopHousing = null);
      await show(t, r, size: const Size(420, 800));
      homeEntries(r.app).firstWhere((e) => e.name == 'Liked songs').open(r.app);
      await settle(t);
      r.app.input.step(5);
      await settle(t);
      final list = t.state(find.byType(WheelList).last), pages = t.state(find.byType(DevicePages));
      final before = r.player.state.value, open = [...r.app.nav.pages];
      expect((find.byType(DeviceShell).evaluate().length, stage.seen), (1, true));
      stage.told.clear();

      // The window and the face need not change in the same frame, in either order.
      for (final windowFirst in const [true, false]) {
        for (final big in const [true, false]) {
          void window() => t.view.physicalSize = big ? laptop : const Size(420, 800);
          windowFirst ? window() : housing.toggleBig();
          await t.pump();
          windowFirst ? housing.toggleBig() : window();
          await t.pump();
          await settle(t);
          expect(find.byType(Stereo).evaluate().length, big ? 1 : 0);
          expect(find.byType(DeviceShell).evaluate().length, big ? 0 : 1);
          expect(t.state(find.byType(WheelList).last), same(list));
          expect(t.state(find.byType(DevicePages)), same(pages));
          expect((row(t), title(r)), (5, 'Liked songs'));
          final at = t.getRect(find.text(songs[5].title).last), screen = t.getRect(find.byType(DevicePages));
          expect(at.top >= screen.top && at.bottom <= screen.bottom, isTrue, reason: 'the selected row is in view');
          expect(t.takeException(), isNull);
        }
      }
      expect(r.app.nav.pages, open);
      expect(r.player.state.value, same(before));
      expect(r.player.calls, isEmpty);
      expect((stage.told.contains(false), stage.made, stage.gone), (false, 1, 0));
    });

    testWidgets('on Now playing: the wheel and the knob each get what is theirs', (t) async {
      final r = rig();
      final housing = BigHousing(big: false);
      desktopHousing = housing;
      addTearDown(() => desktopHousing = null);
      await show(t, r, size: laptop);
      r.app.openNowPlaying();
      await settle(t);
      for (var i = 0; i < 2; i++) {
        r.app.input.step(2);
        expect(r.player.state.value.volume, 0.5 + 0.0625 * (i + 1));
        housing.toggleBig();
        await settle(t);
        final from = row(t);
        r.app.input.step(1);
        await t.pump();
        expect((row(t), r.player.state.value.volume), (from + 1, 0.5 + 0.0625 * (i + 1)));
        housing.toggleBig();
        await settle(t);
      }
    });

    testWidgets('does not interrupt typing', (t) async {
      final r = rig();
      final housing = await showBig(t, r);
      r.app.openSearch();
      await settle(t);
      await t.enterText(find.byType(EditableText), 'harb');
      final field = t.state<EditableTextState>(find.byType(EditableText));
      for (var i = 0; i < 2; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.f11);
        await settle(t);
        expect(t.state(find.byType(EditableText)), same(field));
        expect((field.widget.focusNode.hasPrimaryFocus, field.widget.controller.text), (true, 'harb'));
        // These belong to the text on either face.
        await t.sendKeyEvent(LogicalKeyboardKey.space);
        expect(r.player.calls, isEmpty);
      }
      expect(housing.calls, ['toggleBig', 'toggleBig']);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(t);
      expect(title(r), 'Home');
    });

    testWidgets('by key and by button', (t) async {
      final handle = t.ensureSemantics();
      final housing = await showBig(t, rig());
      await t.sendKeyEvent(LogicalKeyboardKey.f11);
      await settle(t);
      expect(find.byType(DeviceShell), findsOneWidget);
      await t.tap(find.bySemanticsLabel('Full screen'));
      await settle(t);
      expect(find.byType(Stereo), findsOneWidget);
      await t.tap(find.bySemanticsLabel('Back to pocket size'));
      await settle(t);
      expect(find.byType(DeviceShell), findsOneWidget);
      // With other keys held down it is not ours.
      await t.sendKeyDownEvent(LogicalKeyboardKey.alt);
      await t.sendKeyEvent(LogicalKeyboardKey.f11);
      await t.sendKeyUpEvent(LogicalKeyboardKey.alt);
      expect(housing.big.value, isFalse);
      handle.dispose();
    });

    testWidgets('with Control, Command and F on a Mac', (t) async {
      final housing = await showBig(t, rig());
      Future<void> press() async {
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyF);
        await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }

      await press();
      expect(housing.calls, [if (defaultTargetPlatform == TargetPlatform.macOS) 'toggleBig']);
    }, variant: const TargetPlatformVariant({TargetPlatform.macOS, TargetPlatform.windows}));

    testWidgets('a window that is too small for a stereo keeps the pocket player', (t) async {
      final housing = await showBig(t, rig(), size: const Size(330, 620));
      expect((housing.big.value, find.byType(Stereo).evaluate().length), (true, 0));
      expect(t.takeException(), isNull);
      t.view.physicalSize = laptop;
      await settle(t);
      expect(find.byType(Stereo), findsOneWidget);
    });
  });

  group('knobs', () {
    /// Turns a knob by [degrees] with the mouse.
    Future<void> turn(WidgetTester t, Finder knob, double degrees) async {
      final c = t.getCenter(knob), r = t.getSize(knob).width * 0.36;
      Offset at(double a) => c + Offset.fromDirection(a, r);
      const start = -2.0;
      final g = await t.startGesture(at(start), kind: PointerDeviceKind.mouse);
      // The first few pixels only tell a turn from a press.
      const slack = 0.2;
      final way = degrees.sign;
      await g.moveTo(at(start + way * slack));
      for (var i = 1; i <= 30; i++) {
        await g.moveTo(at(start + way * slack + degrees * math.pi / 180 * i / 30), timeStamp: Duration(milliseconds: 30 * i));
      }
      await g.up();
      await t.pump();
    }

    testWidgets('volume: turn, scroll, press to mute and back', (t) async {
      final r = rig();
      await showBig(t, r);
      await turn(t, volume, 67.6);
      expect(r.player.state.value.volume, 0.75);
      await turn(t, volume, -400);
      expect(r.player.state.value.volume, 0);
      await turn(t, volume, 135.1);
      expect(r.player.state.value.volume, 0.5);
      final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(t.getCenter(volume));
      await t.sendEventToBinding(mouse.scroll(const Offset(0, -100)));
      expect(r.player.state.value.volume, 0.53125);
      expect(row(t), 0, reason: 'the list stays where it is');
      await t.tapAt(t.getCenter(volume));
      expect(r.player.state.value.volume, 0);
      await t.tapAt(t.getCenter(volume));
      expect(r.player.state.value.volume, 0.53125);
      await t.sendKeyEvent(LogicalKeyboardKey.minus);
      await t.sendKeyEvent(LogicalKeyboardKey.minus);
      await t.sendKeyEvent(LogicalKeyboardKey.equal);
      expect(r.player.state.value.volume, 0.5);
      await settle(t);
    });

    testWidgets('tuning: turn to move, press to select, hold for options', (t) async {
      final r = rig();
      await showBig(t, r);
      await turn(t, tuning, 4 * 15.1);
      expect(row(t), 4);
      await t.tapAt(t.getCenter(tuning));
      await settle(t);
      expect(title(r), 'Liked songs');
      await turn(t, tuning, 2 * 15.1);
      await turn(t, tuning, -15.1);
      expect(row(t), 1);
      final g = await t.startGesture(t.getCenter(tuning));
      await t.pump(const Duration(milliseconds: 520));
      await g.up();
      await settle(t);
      expect(title(r), 'Song options');
      expect(find.text(songs[1].title), findsWidgets);
    });

    testWidgets('the mouse wheel moves the list anywhere else', (t) async {
      final r = rig();
      await showBig(t, r);
      final places = [t.getCenter(tuning), const Offset(60, 300), t.getCenter(find.byType(UpNextDisplay)), t.getCenter(find.byType(WheelList))];
      for (final (i, at) in places.indexed) {
        final mouse = TestPointer(i + 1, PointerDeviceKind.mouse)..hover(at);
        await t.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
        await t.pump();
        expect(row(t), i + 1, reason: '$at');
      }
    });
  });

  testWidgets('every key does what it says', (t) async {
    final r = rig();
    final housing = await showBig(t, r);
    for (final label in ['Next', 'Pause', 'Play', 'Previous']) {
      await t.tap(key(label));
      await t.pump();
    }
    expect(r.player.calls, ['next', 'toggle', 'toggle', 'previous']);
    final now = r.player.state.value.current!;
    await t.tap(key(r.library.isLiked(now.id) ? 'Unlike' : 'Like'));
    await settle(t);
    expect(r.library.isLiked(now.id), isFalse);
    await t.tap(key('Like'));
    await settle(t);
    expect(r.library.isLiked(now.id), isTrue);
    await t.tap(key('Shuffle'));
    expect(r.player.state.value.shuffle, isTrue);
    for (final to in [LoopMode.all, LoopMode.one, LoopMode.off]) {
      await t.tap(key('Repeat'));
      await t.pump();
      expect(r.player.state.value.loop, to);
    }
    await t.tap(key('Sleep timer'));
    await settle(t);
    await t.tap(find.text('20 minutes'));
    await settle(t);
    expect(r.player.sleepRemaining.value, const Duration(minutes: 20));
    expect((title(r), t.widget<FrontKey>(key('Sleep timer')).lit), ('Sleep timer', true));
    await t.tap(key('Home'));
    await settle(t);
    await t.tap(key('Liked songs'));
    await settle(t);
    await t.tap(key('Options'));
    await settle(t);
    expect(title(r), 'Song options');
    await t.tap(key('Back'));
    await settle(t);
    expect(title(r), 'Liked songs');
    await t.tap(key('Home'));
    await settle(t);
    expect(r.app.nav.canPop, isFalse);
    // The small keys at the top, and a right-click on the cabinet.
    for (final i in const [0, 2]) {
      await t.tap(find.byType(MouldedButton).at(i));
    }
    await t.tapAt(const Offset(500, 12), buttons: kSecondaryButton);
    expect(housing.calls, ['minimise', 'close', 'menu']);
  });

  testWidgets('with nothing playing the song keys say why nothing happens', (t) async {
    final r = Rig()..fill();
    await showBig(t, r);
    for (final label in ['Previous', 'Play', 'Next', 'Like']) {
      await t.tap(key(label));
      await t.pump();
      expect(r.app.nav.notice.value, startsWith('Nothing to'), reason: label);
      r.app.nav.hush();
      await t.pump();
    }
    expect(r.player.calls, isEmpty);
  });

  testWidgets('every page of home has its key, lit while one is there', (t) async {
    final r = rig();
    await showBig(t, r);
    final entries = homeEntries(r.app);
    expect(entries.length, 8);
    for (final e in entries) {
      await t.tap(key(e.title));
      await settle(t);
      expect(r.app.nav.top.name, e.name);
      expect([for (final k in t.widgetList<FrontKey>(find.byType(FrontKey))) if ((k.lit ?? false) && k.print == null) k.label], [e.title]);
      expect(t.takeException(), isNull);
    }
    // From deep inside, the key of a page leads back to it, and Back from there goes home.
    await t.tap(key('Mixtapes'));
    await settle(t);
    await t.tap(find.text('Kitchen, late'));
    await settle(t);
    await t.tap(key('Mixtapes'));
    await settle(t);
    expect((r.app.nav.top.name, r.app.nav.pages.length), ('Mixtapes', 2));
    await t.tap(key('Settings'));
    await settle(t);
    expect(r.app.nav.pages.length, 2);
    // Search and Now playing lie on top, so Back returns to where one was.
    await t.tap(key('Search'));
    await settle(t);
    await t.tap(key('Back'));
    await settle(t);
    expect(r.app.nav.top.name, 'Settings');
  });

  testWidgets('the needle: press, drag, and what the scale says', (t) async {
    final r = rig();
    r.player.position.value = const Duration(seconds: 83);
    await showBig(t, r);
    final scale = t.getRect(find.byType(TuningScale));
    final length = songs[0].duration.inSeconds;
    await t.tapAt(scale.center);
    await t.pump();
    expect(r.player.position.value.inSeconds, closeTo(length / 2, 1));
    final g = await t.startGesture(scale.center);
    for (var i = 1; i <= 10; i++) {
      await g.moveBy(Offset(scale.width * 0.025, 0));
    }
    await t.pump();
    expect(r.player.position.value.inSeconds, closeTo(length / 2, 1), reason: 'not before it is let go');
    expect(find.text('2:47'), findsOneWidget, reason: 'the clock shows where it would go');
    await g.up();
    await t.pump();
    expect(r.player.position.value.inSeconds, closeTo(length * 0.75, 2));
    await settle(t);
  });

  testWidgets('a drag ends with the song it began in', (t) async {
    final r = rig();
    await showBig(t, r);
    final scale = t.getRect(find.byType(TuningScale));
    Future<TestGesture> drag() async {
      final g = await t.startGesture(scale.center);
      for (var i = 0; i < 4; i++) {
        await g.moveBy(const Offset(30, 0));
      }
      await t.pump();
      return g;
    }

    var g = await drag();
    await r.player.next();
    r.player.position.value = const Duration(seconds: 1);
    await g.moveBy(const Offset(30, 0));
    await g.up();
    await t.pump();
    expect(r.player.position.value, const Duration(seconds: 1), reason: 'the next song keeps its place');
    expect(find.text('0:01'), findsOneWidget);

    // A failed song takes the scale away from under the finger.
    g = await drag();
    final before = r.player.state.value;
    r.player.state.value = PlayerSnapshot(queue: before.queue, index: before.index, status: PlayerStatus.failed);
    await t.pump();
    await g.up();
    r.player.state.value = before;
    r.player.position.value = const Duration(seconds: 2);
    await t.pump();
    expect(find.text('0:02'), findsOneWidget, reason: 'the clock goes on');
    await settle(t);
  });

  testWidgets('two fingers on a knob turn the knob and leave the list alone', (t) async {
    final r = rig();
    await showBig(t, r);
    final volume = r.player.state.value.volume, at = row(t);
    final g = await t.createGesture(kind: PointerDeviceKind.trackpad);
    final over = t.getCenter(find.byType(Knob).first);
    await g.panZoomStart(over);
    for (var i = 1; i <= 6; i++) {
      await g.panZoomUpdate(over, pan: Offset(0, -20.0 * i));
    }
    await g.panZoomEnd();
    await t.pump();
    expect(r.player.state.value.volume, isNot(volume));
    expect(row(t), at);
    // Anywhere else they move the list.
    final list = t.getCenter(find.byType(WheelList).last);
    await g.panZoomStart(list);
    await g.panZoomUpdate(list, pan: const Offset(0, -60));
    await g.panZoomEnd();
    await t.pump();
    expect(row(t), greaterThan(at));
    await settle(t);
  });

  testWidgets('the Options key never does anything but open options', (t) async {
    final r = rig();
    await showBig(t, r);
    await t.tap(key('Options'));
    await t.pump();
    expect(r.app.nav.canPop, isFalse, reason: 'Home has no options, and the row is not opened instead');
    expect(find.text('No options here.'), findsOneWidget);
    await settle(t);
  });

  test('the scale has room for its numbers, whatever the length', () {
    for (final s in [1, 9, 40, 119, 121, 222, 600, 3500, 3700, 20000, 90000]) {
      for (final w in [400.0, 860.0, 1300.0]) {
        final (:step, :parts, seconds: _) = scaleSteps(Duration(seconds: s), w);
        expect(s / step.inSeconds * 58, lessThanOrEqualTo(math.max(w, 58)), reason: '$s $w');
        expect(step.inSeconds % parts, 0, reason: '$s $w');
      }
    }
  });

  testWidgets('up next: press plays, right-click offers more, the heading opens the queue', (t) async {
    final r = rig();
    await showBig(t, r);
    final next = find.byType(UpNextDisplay);
    Finder there(String s) => find.descendant(of: next, matching: find.text(s));
    await t.tap(there(songs[2].title));
    await settle(t);
    expect(r.player.state.value.index, 2);
    expect(there(songs[2].title), findsNothing);
    await t.tap(there(songs[4].title), buttons: kSecondaryButton);
    await settle(t);
    expect(title(r), 'Song options');
    r.app.input.step(20);
    await t.pump();
    await t.tap(find.text('Remove from queue'));
    await settle(t);
    expect(r.player.state.value.queue.contains(songs[4]), isFalse);
    await t.tap(there('Up next'));
    await settle(t);
    expect(title(r), 'Queue');
  });

  testWidgets('up next says what the tape does after its last song', (t) async {
    final r = Rig()..fill();
    final [m, one, ...] = r.library.mixtapes;
    await showBig(t, r);
    Future<void> says(String what, List<Track> side, String label, {LoopMode loop = LoopMode.off, bool shuffle = false}) async {
      r.player.put(queue: side, index: side.length - 1, status: PlayerStatus.playing, label: label, loop: loop, shuffle: shuffle);
      await t.pump();
      expect(find.descendant(of: find.byType(UpNextDisplay), matching: find.text(what)), findsOneWidget);
    }

    final (a, b) = ('${m.title}, side A', '${m.title}, side B');
    await says('After this song the tape turns over. Side B starts with Low tide.', m.sideA, a);
    await says('After this song the tape turns over to side B.', m.sideA, a, shuffle: true);
    await shoot(t, 'stereo_tape_end');
    await says('This is the last song on the tape.', m.sideB, b);
    await says('After this song the tape turns over. Side A starts with Last bus home.', m.sideB, b, loop: LoopMode.all);
    await says('This is the last song, and it repeats.', m.sideB, b, loop: LoopMode.one);
    await says('This is the last song on the tape.', one.sideA, sideTitle(one));
    await says('This is the last song. After it the tape rewinds and starts again.', one.sideA, sideTitle(one), loop: LoopMode.all);
  });

  testWidgets('a tape can be shuffled, and repeats both of its sides', (t) async {
    final r = Rig()..fill();
    final [m, one, ...] = r.library.mixtapes;
    r.player.put(queue: m.sideA, index: 0, status: PlayerStatus.playing, label: sideTitle(m), loop: LoopMode.all);
    await showBig(t, r);
    await t.tap(key('Shuffle'));
    await t.pump();
    expect((r.player.state.value.shuffle, t.widget<FrontKey>(key('Shuffle')).lit), (true, true));
    expect(t.widget<FrontKey>(key('Repeat')).state, 'Both sides');
    r.player.put(queue: one.sideA, index: 0, label: sideTitle(one));
    await t.pump();
    expect(t.widget<FrontKey>(key('Repeat')).state, 'This side');
  });

  testWidgets('Now playing is about the song, and sets volume and place with the knob', (t) async {
    final r = rig();
    await showBig(t, r);
    await t.tap(key('Now playing'));
    await settle(t);
    // The only cover is the one at the top right.
    expect(find.byType(DitheredArt), findsOneWidget);
    Future<void> pick(String label) async {
      final rows = t.widgetList<WheelList>(find.byType(WheelList)).last.rows;
      r.app.input.step(rows.indexWhere((r) => r.label == label) - row(t));
      await t.pump();
      r.app.input.select();
      await settle(t);
    }

    await pick('Volume');
    r.app.input.step(4);
    await t.pump();
    expect(r.player.state.value.volume, 0.625);
    expect(find.text('< 63 >'), findsOneWidget);
    r.app.input.menu();
    await settle(t);
    expect(title(r), 'Now playing', reason: 'back only lets go of the volume');
    await pick('Place in the song');
    r.app.input.step(3);
    await t.pump(const Duration(milliseconds: 400));
    expect(r.player.position.value, const Duration(seconds: 6));
    r.app.input.select();
    await t.pump();
    final from = row(t);
    r.app.input.step(-1);
    await t.pump();
    expect(row(t), from - 1);
  });

  testWidgets('a failure is explained on the station display, with the ways out', (t) async {
    final r = rig(queue: youTubeSongs);
    await showBig(t, r);
    r.player.put(status: PlayerStatus.failed, failure: const AppFailure(FailureKind.unavailable, 'Only on YouTube itself.'));
    await settle(t);
    final station = find.byType(StationDisplay);
    Finder there(String s) => find.descendant(of: station, matching: find.text(s));
    expect(there('Only on YouTube itself.'), findsOneWidget);
    await t.tap(there('Open in YouTube'));
    expect(r.system.opened, hasLength(1));
    await t.tap(there('Skip'));
    expect(r.player.calls, ['next']);
    await settle(t);
  });

  testWidgets('screen readers find every control, and can turn the knobs', (t) async {
    final handle = t.ensureSemantics();
    final r = rig();
    r.player.position.value = const Duration(seconds: 100);
    await showBig(t, r);
    for (final label in [
      'Volume', 'Mute', 'Scroll', 'Select', 'Place in the song', 'Like', 'Shuffle', 'Repeat', 'Sleep timer', 'Previous', 'Pause', //
      'Next', 'Options', 'Back', 'Home', 'Minimise', 'Back to pocket size', 'Close', 'Up next. Opens the queue',
      for (final e in homeEntries(r.app)) e.title,
    ]) {
      final found = find.bySemanticsLabel(label == 'Like' ? 'Unlike' : label);
      expect(found, findsWidgets, reason: label);
      final size = t.getSemantics(found.last).rect.size;
      if (label != 'Mute') expect(size.width >= 44 && size.height >= 43.9, isTrue, reason: '$label $size');
    }
    t.semantics.increase(find.semantics.byLabel('Volume'));
    expect(r.player.state.value.volume, 0.53125);
    t.semantics.increase(find.semantics.byLabel('Scroll'));
    await t.pump();
    expect(row(t), 1);
    t.semantics.decrease(find.semantics.byLabel('Place in the song'));
    expect(r.player.position.value.inSeconds, 100 - songs[0].duration.inMilliseconds ~/ 20000 - 1);
    await settle(t);
    handle.dispose();
  });

  testWidgets('every control is large enough for a finger on the smallest screen', (t) async {
    await showBig(t, rig(), size: const Size(1024, 576));
    for (final e in find.byType(FrontKey).evaluate()) {
      final size = e.size!;
      expect(size.width >= 44 && size.height >= 43.9, isTrue, reason: '${(e.widget as FrontKey).label} $size');
    }
  });

  testWidgets('at rest nothing moves, and playing on redraws the needle only', (t) async {
    final r = Rig()..fill();
    await showBig(t, r);
    await t.pump(const Duration(seconds: 1));
    expect(t.binding.hasScheduledFrame, isFalse);
    r.player.put(queue: songs, index: 0, status: PlayerStatus.playing);
    await settle(t);
    await t.pump(const Duration(seconds: 1));
    expect(t.binding.hasScheduledFrame, isFalse);
    r.player.position.value += const Duration(milliseconds: 20);
    expect(t.binding.hasScheduledFrame, isFalse, reason: 'less than a dot on');
    r.player.position.value += const Duration(milliseconds: 900);
    expect(t.binding.hasScheduledFrame, isTrue);
    await t.pump();
  });

  testWidgets('reduced motion: no reels, no running title', (t) async {
    final r = rig(index: 1);
    final m = r.library.mixtapes.first;
    r.player.put(queue: m.sideA, index: 0, label: sideTitle(m));
    await showBig(t, r, still: true);
    unawaited(r.app.nav.push('Liked songs', (_) => const LikedScreen()));
    await t.pump();
    await t.pump();
    expect(r.app.nav.leaving, isNull);
    await t.pump(const Duration(seconds: 1));
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('the pocket player has three buttons, clear of the screen at its smallest', (t) async {
    final handle = t.ensureSemantics();
    final housing = BigHousing(big: false);
    desktopHousing = housing;
    addTearDown(() => desktopHousing = null);
    for (final size in const [Size(250, 336), Size(336, 250), Size(420, 800)]) {
      final r = rig();
      await show(t, r, size: size);
      final screen = t.getRect(find.byType(DevicePages));
      final buttons = [for (final l in ['Minimise', 'Full screen', 'Close']) t.getRect(find.bySemanticsLabel(l))];
      for (final b in buttons) {
        expect(b.bottom <= screen.top && b.left > 0 && b.right < size.width, isTrue, reason: '$size $b');
        expect(b.overlaps(t.getRect(find.byType(ClickWheel))), isFalse);
      }
      expect(buttons[0].right <= buttons[1].left + 0.01 && buttons[1].right <= buttons[2].left + 0.01, isTrue);
      await t.pumpWidget(const SizedBox());
    }
    handle.dispose();
  });
}
