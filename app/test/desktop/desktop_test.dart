/// The device as a loose object on a desktop: any size, dragged by its body, with its own two buttons.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundlounge/core/contracts.dart';
import 'package:soundlounge/desktop/desktop_window.dart';
import 'package:soundlounge/device/click_wheel.dart';
import 'package:soundlounge/device/device_shell.dart';
import 'package:soundlounge/device/dot_screen.dart';

import '../ui/fakes.dart';
import '../ui/shots_test.dart' show screens;
import '../ui/support.dart';

class FakeHousing implements Housing {
  final calls = <String>[];
  @override
  void drag() => calls.add('drag');
  @override
  void menu() => calls.add('menu');
  @override
  void minimise() => calls.add('minimise');
  @override
  void close() => calls.add('close');
}

void main() {
  late FakeHousing housing;
  setUpAll(loadFonts);
  setUp(() => desktopHousing = housing = FakeHousing());
  tearDown(() => desktopHousing = null);

  const sizes = {
    'start': Size(330, 620),
    'least_tall': Size(220, 390),
    'least_wide': Size(390, 220),
    'thin': Size(220, 1000),
    'flat': Size(1200, 220),
    'squarish': Size(390, 380),
    'large_tall': Size(800, 1400),
    'large_wide': Size(1800, 1000),
  };

  for (final MapEntry(key: name, value: size) in sizes.entries) {
    testWidgets('everything fits at $name, ${size.width.round()}x${size.height.round()}', (t) async {
      for (final e in screens.entries) {
        final r = Rig()..fill();
        await show(t, r, size: size, dpr: 1.25);
        await e.value(t, r);
        await settle(t);
        expect(t.takeException(), isNull, reason: e.key);
        if (e.key == 'home' || e.key == 'now') await shoot(t, 'desktop_${name}_${e.key}');
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('the wheel and the rows answer at $name', (t) async {
      final r = Rig()..fill();
      await show(t, r, size: size);
      await spin(t, 2);
      final wheel = t.getRect(find.byType(ClickWheel));
      expect(wheel.width, greaterThan(100));
      await t.tapAt(wheel.center);
      await settle(t);
      expect(r.app.nav.top.title.value, isNot('Home'));
      await t.tapAt(wheel.center - Offset(0, wheel.height * 0.3));
      await settle(t);
      expect(r.app.nav.top.title.value, 'Home');
      expect(housing.calls, isEmpty);
    });
  }

  testWidgets('the body moves the device; the screen and the wheel do not', (t) async {
    await show(t, Rig()..fill());
    final wheel = t.getRect(find.byType(ClickWheel)), screen = t.getRect(find.byType(DotScreen));
    // Beside the wheel, in the corner of its square, and on the rim of the screen.
    for (final at in [Offset(8, wheel.center.dy), wheel.topLeft + const Offset(4, 4), Offset(screen.left - 5, screen.center.dy)]) {
      housing.calls.clear();
      await t.tapAt(at, kind: PointerDeviceKind.mouse);
      expect(housing.calls, ['drag'], reason: '$at');
    }
    housing.calls.clear();
    await t.tapAt(screen.center, kind: PointerDeviceKind.mouse);
    await t.tapAt(wheel.centerLeft + const Offset(20, 0), kind: PointerDeviceKind.mouse);
    expect(housing.calls, isEmpty);
    await t.tapAt(Offset(8, wheel.center.dy), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    expect(housing.calls, ['menu']);
  });

  testWidgets('the two buttons on the top edge', (t) async {
    final handle = t.ensureSemantics();
    await show(t, Rig()..fill(), size: const Size(330, 620));
    for (final (i, label) in ['Minimise', 'Close'].indexed) {
      expect(find.bySemanticsLabel(label), findsOneWidget);
      await t.tap(find.byType(MouldedButton).at(i), kind: PointerDeviceKind.mouse);
    }
    expect(housing.calls, ['minimise', 'close']);
    // They never lie over the screen, where YouTube's picture may be.
    expect(t.getRect(find.byType(MouldedButton).last).overlaps(t.getRect(find.byType(DotScreen))), isFalse);
    handle.dispose();
  });

  testWidgets('on a phone the shell fills the screen and has no buttons', (t) async {
    desktopHousing = null;
    await show(t, Rig()..fill());
    expect(find.byType(MouldedButton), findsNothing);
  });

  test('a remembered place counts only on a screen that is still there', () {
    const one = [Rect.fromLTWH(0, 0, 1536, 824)];
    const two = [...one, Rect.fromLTWH(1536, 0, 1920, 1040)];
    expect(placeOnScreens('100.0,50.0,330.0,620.0', one), const Rect.fromLTWH(100, 50, 330, 620));
    expect(placeOnScreens('2000,50,330,620', two), isNotNull);
    expect(placeOnScreens('2000,50,330,620', one), isNull);
    expect(placeOnScreens('-300,50,330,620', one), isNull);
    expect(placeOnScreens('-200,50,330,620', one), isNotNull);
    // Too large for the screens: shrunk, so that its edges can be reached.
    final tall = placeOnScreens('240,16,880,13107', one)!;
    expect(tall.height, 824);
    expect(tall.width, greaterThanOrEqualTo(220));
    expect(one.single.contains(tall.topLeft), isTrue);
    expect(placeOnScreens('0,0,3000,900', two), const Rect.fromLTWH(0, 0, 3000, 900));
    for (final bad in ['', 'a,b,c,d', '1,2,3', '0,0,NaN,600', '0,0,5,5']) {
      expect(placeOnScreens(bad, one), isNull, reason: bad);
    }
  });

  test('closing leaves the music on, except for YouTube', () {
    PlayerSnapshot now(PlayerStatus s, {String source = 'audius'}) =>
        PlayerSnapshot(status: s, queue: [song(1, 'x', 'y', 10, source: source)], index: 0);
    expect(keepsPlaying(now(PlayerStatus.playing)), isTrue);
    expect(keepsPlaying(now(PlayerStatus.loading)), isTrue);
    expect(keepsPlaying(now(PlayerStatus.paused)), isFalse);
    expect(keepsPlaying(now(PlayerStatus.playing, source: 'youtube')), isFalse);
    expect(keepsPlaying(const PlayerSnapshot()), isFalse);
  });
}
