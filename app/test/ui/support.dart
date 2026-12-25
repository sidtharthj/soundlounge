library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundlounge/device/click_wheel.dart';
import 'package:soundlounge/device/dot_screen.dart';
import 'package:soundlounge/screens/device_app.dart';

import 'fakes.dart';

bool _loaded = false;

/// The bundled faces, plus Windows ones for scripts they lack, so text measures as it will for real.
Future<void> loadFonts() async {
  if (_loaded) return;
  _loaded = true;
  Future<void> add(String family, List<String> paths) async {
    final l = FontLoader(family);
    for (final p in paths) {
      if (!File(p).existsSync()) return;
      l.addFont(File(p).readAsBytes().then((b) => ByteData.sublistView(b)));
    }
    await l.load();
  }

  await add('Pocket Digits', ['assets/fonts/PocketDigits.ttf']);
  await add('Pixelify Sans', ['assets/fonts/PixelifySans.ttf']);
  await add('Righteous', ['assets/fonts/Righteous-Regular.ttf']);
  await add('Atkinson Hyperlegible',
      ['assets/fonts/AtkinsonHyperlegible-Regular.ttf', 'assets/fonts/AtkinsonHyperlegible-Bold.ttf']);
  await add('Yu Gothic UI', ['C:/Windows/Fonts/YuGothR.ttc']);
  await add('Segoe UI', ['C:/Windows/Fonts/segoeui.ttf']);
}

Future<void> show(WidgetTester tester, Rig rig, {Size size = const Size(420, 800), double dpr = 1, double text = 1, bool still = false}) async {
  deviceClock = () => DateTime(2026, 5, 4, 21, 41);
  tester.view.physicalSize = size * dpr;
  tester.view.devicePixelRatio = dpr;
  tester.platformDispatcher.textScaleFactorTestValue = text;
  if (still) tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(rig.app.dispose);
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearAllTestValues();
  });
  await tester.pumpWidget(RepaintBoundary(key: shotKey, child: DeviceApp(app: rig.app)));
  await settle(tester);
}

final shotKey = GlobalKey();

/// Enough frames for a page change; pumpAndSettle would wait for the marquee for ever.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Lets covers be read, decoded and dithered for real.
Future<void> loadArt(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> shoot(WidgetTester tester, String name) async {
  await loadArt(tester);
  final box = shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await box.toImage(pixelRatio: tester.view.devicePixelRatio);
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    image.dispose();
    final file = File('build/shots/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(png.buffer.asUint8List());
  });
}

/// Turns the wheel by [detents] with a finger on the ring, a little at a time.
Future<void> spin(WidgetTester tester, int detents, {double start = -2.4}) async {
  final box = tester.getRect(find.byType(ClickWheel));
  Offset at(double a) => box.center + Offset.fromDirection(a, box.width * 0.33);
  final g = await tester.startGesture(at(start));
  const slice = 6;
  final n = detents.abs() * slice;
  for (var i = 1; i <= n; i++) {
    await g.moveTo(at(start + detents.sign * i * (3.14159265358979 / 12) / slice), timeStamp: Duration(milliseconds: 30 * i));
    await tester.pump(const Duration(milliseconds: 1));
  }
  await g.up();
  await settle(tester);
}
