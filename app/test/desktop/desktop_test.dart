/// The device as a loose object on a desktop: any size, dragged by its body, with its own buttons.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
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
import '../youtube/fake_stage.dart';

class FakeHousing implements Housing {
  final calls = <String>[];
  @override
  void drag() => calls.add('drag');
  @override
  void menu() => calls.add('menu');
  @override
  void minimise() => calls.add('minimise');
  @override
  void quit() {}
  @override
  void close() => calls.add('close');
  @override
  final ValueNotifier<bool> big = ValueNotifier(false);
  @override
  void toggleBig() {
    calls.add('toggleBig');
    big.value = !big.value;
  }

  @override
  void enlarge(Size least) => calls.add('enlarge');
  @override
  void shrinkBack() => calls.add('shrinkBack');
}

void main() {
  late FakeHousing housing;
  setUpAll(loadFonts);
  setUp(() => desktopHousing = housing = FakeHousing());
  tearDown(() => desktopHousing = null);

  const sizes = {
    'start': Size(261, 408),
    'least_tall': Size(250, 336),
    'least_wide': Size(336, 250),
    'thin': Size(250, 1000),
    'flat': Size(1200, 250),
    'squarish': Size(336, 326),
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

  testWidgets('the buttons on the top edge', (t) async {
    final handle = t.ensureSemantics();
    await show(t, Rig()..fill(), size: const Size(330, 620));
    for (final (i, label) in ['Minimise', 'Full screen', 'Close'].indexed) {
      expect(find.bySemanticsLabel(label), findsOneWidget);
      await t.tap(find.byType(MouldedButton).at(i), kind: PointerDeviceKind.mouse);
    }
    expect(housing.calls, ['minimise', 'toggleBig', 'close']);
    // They never lie over the screen, where YouTube's picture may be.
    expect(t.getRect(find.byType(MouldedButton).last).overlaps(t.getRect(find.byType(DotScreen))), isFalse);
    handle.dispose();
  });

  testWidgets('signing in gets a larger window, and gives it back however it ends', (t) async {
    final stage = FakeStage()..active.value = false;
    await show(t, Rig(youtube: stage)..fill(), size: const Size(261, 408), dpr: 2);
    await shoot(t, 'desktop_account_home');
    await t.tap(find.text('YouTube account'));
    await settle(t);
    for (final end in <Future<void> Function()>[
      () async => stage.done!(true),
      () async => stage.done!(false),
      () => t.sendKeyEvent(LogicalKeyboardKey.escape),
    ]) {
      housing.calls.clear();
      await t.tap(find.textContaining(RegExp('^Sign in (to YouTube|again)')));
      await settle(t);
      expect(housing.calls, ['enlarge']);
      expect(find.text('Google'), findsOneWidget);
      await end();
      await settle(t);
      expect(housing.calls, ['enlarge', 'shrinkBack']);
    }
  });

  testWidgets('with a browser window for signing in, the device keeps its size', (t) async {
    final window = FakeSignInWindow(), stage = FakeStage()..active.value = false..window = window;
    final r = Rig(youtube: stage)..fill();
    await show(t, r, size: const Size(261, 408));
    await t.tap(find.text('YouTube account'));
    await settle(t);
    Future<void> press(String label) async {
      await t.tap(find.text(label));
      await settle(t);
    }

    await press('Sign in to YouTube');
    await shoot(t, 'desktop_sign_in');
    await press('Open the window again');
    await press('I have signed in');
    expect(window.calls, ['show', 'show', 'check']);
    expect(r.app.nav.notice.value, startsWith('You are not signed in yet'));
    window.signedIn = null;
    await press('I have signed in');
    expect(r.app.nav.notice.value, startsWith('Google does not answer'));
    // Coming back to the app is enough.
    window.signedIn = true;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(t);
    expect(find.text('You are signed in'), findsOneWidget);
    expect(window.calls.last, 'close');
    window.broken = true;
    await press('Sign in again');
    expect(r.app.nav.notice.value, startsWith('The sign-in page could not be opened'));
    expect(find.text('You are signed in'), findsOneWidget);
    expect(housing.calls, isEmpty);
  });

  test('room is made around the middle, within the screen', () {
    const screen = Rect.fromLTWH(0, 0, 1536, 816), least = Size(440, 780);
    expect(roomFor(const Rect.fromLTWH(638, 204, 261, 408), least, screen), const Rect.fromLTWH(548.5, 18, 440, 780));
    expect(roomFor(const Rect.fromLTWH(1300, 500, 261, 408), least, screen), const Rect.fromLTWH(1096, 36, 440, 780));
    expect(roomFor(const Rect.fromLTWH(0, 0, 261, 408), least, const Rect.fromLTWH(0, 0, 1000, 600)).size, const Size(440, 600));
    const large = Rect.fromLTWH(10, 10, 700, 800);
    expect(roomFor(large, least, screen), large);
  });

  test('room asked for while the device fills the screen is made afterwards', () {
    const screens = [Rect.fromLTWH(0, 0, 1536, 816)], least = Size(440, 780);
    const pocket = Rect.fromLTWH(638, 204, 261, 408), large = Rect.fromLTWH(548.5, 18, 440, 780);
    // Asked for on the stereo; nothing moves until the device is small.
    final spare = SpareRoom()..least = least;
    expect(spare.next(pocket, screens), large);
    expect(spare.next(large, screens), isNull);
    // Large in between, and signing in ends there.
    spare.least = null;
    expect(spare.next(large, screens), pocket);
    expect(spare.next(pocket, screens), isNull);
    // Asked for and given back while large.
    spare
      ..least = least
      ..least = null;
    expect(spare.next(pocket, screens), isNull);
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
    expect(tall.width, greaterThanOrEqualTo(250));
    expect(one.single.contains(tall.topLeft), isTrue);
    expect(placeOnScreens('0,0,3000,900', two), const Rect.fromLTWH(0, 0, 3000, 900));
    for (final bad in ['', 'a,b,c,d', '1,2,3', '0,0,NaN,600', '0,0,5,5']) {
      expect(placeOnScreens(bad, one), isNull, reason: bad);
    }
  });

  test('after filling the screen the device goes back to where it lay', () {
    const screens = [Rect.fromLTWH(0, 0, 1536, 816)];
    const spot = Rect.fromLTWH(240, 160, 260.8, 408);
    expect(placeAfterBig(spot, spot, screens), isNull);
    expect(placeAfterBig(spot.translate(0.4, 0), spot, screens), isNull);
    // The scaling changed meanwhile, and Windows kept the number of pixels.
    expect(placeAfterBig(const Rect.fromLTWH(200, 133, 217, 340), spot, screens), spot);
    // Its screen is gone.
    const away = Rect.fromLTWH(2000, 100, 300, 500);
    expect(placeAfterBig(const Rect.fromLTWH(1236, 316, 300, 500), away, screens), const Rect.fromLTWH(618, 158, 300, 500));
    expect(placeAfterBig(away, away, const []), isNull);
  });

  test('on macOS the size tells the layout, not the moment the system says so', () {
    const pocket = Size(290, 453), screens = [Size(1512, 982), Size(1920, 1080)];
    bool big(Size now, {bool full = false, Size? was = pocket}) =>
        isBigOnMac(now, fullScreen: full, pocket: was, screens: screens);
    expect(big(pocket), isFalse);
    // On the way in, and on the way out.
    expect(big(const Size(1920, 1080)), isTrue);
    expect(big(pocket, full: true), isFalse);
    // Beside the camera, and sharing the screen with another window.
    expect(big(const Size(1512, 944)), isTrue);
    expect(big(const Size(756, 944), full: true), isTrue);
    expect(big(const Size(800, 900)), isFalse);
    expect(big(const Size(1920, 1080), full: true, was: null), isTrue);
  });

  test('closing leaves the music on, except for YouTube', () {
    PlayerSnapshot now(PlayerStatus s, {String source = 'file'}) =>
        PlayerSnapshot(status: s, queue: [song(1, 'x', 'y', 10, source: source)], index: 0);
    expect(keepsPlaying(now(PlayerStatus.playing)), isTrue);
    expect(keepsPlaying(now(PlayerStatus.loading)), isTrue);
    expect(keepsPlaying(now(PlayerStatus.paused)), isFalse);
    expect(keepsPlaying(now(PlayerStatus.playing, source: 'youtube')), isFalse);
    expect(keepsPlaying(const PlayerSnapshot()), isFalse);
  });
}
