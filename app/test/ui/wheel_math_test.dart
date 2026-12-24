import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:soundlounge/device/skin.dart';
import 'package:soundlounge/device/wheel_math.dart';

void main() {
  Offset at(double turns) => Offset.fromDirection(turns * 2 * math.pi, 100);

  /// Moves through [turns] in small steps; returns (total angle, detents).
  (double, int) go(double turns, {double from = 0, Duration step = const Duration(milliseconds: 16), int steps = 200}) {
    final w = WheelTracker()..start(at(from), Duration.zero);
    var angle = 0.0, detents = 0;
    for (var i = 1; i <= steps; i++) {
      final (d, t) = w.move(at(from + turns * i / steps), step * i);
      angle += d;
      detents += t?.detents ?? 0;
    }
    return (angle, detents);
  }

  test('one full turn is 24 detents either way, and the wheel follows one to one', () {
    for (final from in [0.0, 0.3, 0.49, 0.9]) {
      final (a, n) = go(1, from: from);
      expect(n, 24);
      expect(a, closeTo(2 * math.pi, 1e-6));
      expect(go(-1, from: from).$2, -24);
    }
  });

  test('a small movement carries over to the next one', () {
    final w = WheelTracker()..start(at(0), Duration.zero);
    expect(w.move(at(0.6 / 24), const Duration(milliseconds: 10)).$2, isNull);
    expect(w.move(at(1.1 / 24), const Duration(milliseconds: 20)).$2?.detents, 1);
  });

  test('crossing the half-turn line does not jump', () {
    expect(angleDelta(math.pi - 0.1, -math.pi + 0.1), closeTo(0.2, 1e-9));
    expect(angleDelta(-math.pi + 0.1, math.pi - 0.1), closeTo(-0.2, 1e-9));
  });

  test('only long lists speed up, and only when the wheel spins fast', () {
    expect(const WheelTurn(1, 5).rows(30), 1);
    expect(const WheelTurn(1, 0.5).rows(200), 1);
    expect(const WheelTurn(1, 1.5).rows(200), 2);
    expect(const WheelTurn(-1, 2.5).rows(200), -4);
    expect(const WheelTurn(1, 4).rows(200), 8);
  });

  test('speed is measured in turns per second', () {
    final w = WheelTracker()..start(at(0), Duration.zero);
    WheelTurn? last;
    for (var i = 1; i <= 60; i++) {
      last = w.move(at(i * 0.032), Duration(milliseconds: 16 * i)).$2 ?? last;
    }
    expect(last!.turnsPerSecond, closeTo(2, 0.1));
  });

  test('the printed controls sit where they are drawn', () {
    expect(zoneAt(const Offset(0, -80)), WheelZone.menu);
    expect(zoneAt(const Offset(80, 0)), WheelZone.next);
    expect(zoneAt(const Offset(0, 80)), WheelZone.playPause);
    expect(zoneAt(const Offset(-80, 1)), WheelZone.previous);
    expect(zoneAt(const Offset(-80, -1)), WheelZone.previous);
  });

  test('screen text and wheel print are readable on every skin', () {
    for (final s in Skin.all) {
      expect(contrast(s.ink, s.bg), greaterThan(4.5), reason: s.name);
      expect(contrast(s.soft, s.bg), greaterThanOrEqualTo(4.5), reason: s.name);
      expect(contrast(s.wheelPrint, s.wheel), greaterThan(4.5), reason: s.name);
    }
  });
}
