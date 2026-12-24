/// Turns finger movement around a centre into detents. No widgets, so it is easy to test.
library;

import 'dart:math' as math;
import 'dart:ui' show Offset;

const int detentsPerTurn = 24;
const double detentAngle = 2 * math.pi / detentsPerTurn;

/// One or more detents, with how fast the wheel was going.
class WheelTurn {
  const WheelTurn(this.detents, [this.turnsPerSecond = 0]);

  /// Positive is clockwise: down a list, louder, forwards.
  final int detents;
  final double turnsPerSecond;

  /// Rows to move in a list of [count]. Only lists longer than 30 rows speed up.
  int rows(int count) => count <= 30 ? detents : detents * accel(turnsPerSecond);

  static int accel(double turnsPerSecond) => switch (turnsPerSecond) {
        >= 3.0 => 8,
        >= 2.0 => 4,
        >= 1.2 => 2,
        _ => 1,
      };
}

/// The smallest signed angle from [from] to [to].
double angleDelta(double from, double to) {
  var d = (to - from) % (2 * math.pi);
  if (d > math.pi) d -= 2 * math.pi;
  return d;
}

class WheelTracker {
  double _last = 0;
  double _carry = 0;
  double _speed = 0;
  Duration _time = Duration.zero;

  /// How far the wheel has moved since [start], for telling a tap from a turn.
  double travelled = 0;

  void start(Offset fromCentre, Duration time) {
    _last = fromCentre.direction;
    _carry = 0;
    _speed = 0;
    _time = time;
    travelled = 0;
  }

  /// Returns the angle to rotate the wheel by, and the detents crossed.
  (double, WheelTurn?) move(Offset fromCentre, Duration time) {
    final now = fromCentre.direction;
    final d = angleDelta(_last, now);
    _last = now;
    travelled += d.abs();
    final dt = (time - _time).inMicroseconds / 1e6;
    _time = time;
    if (dt > 0) {
      final v = d.abs() / (2 * math.pi) / dt;
      // A long gap means the finger rested, so old speed does not count.
      _speed = dt > 0.15 ? v : _speed * 0.6 + v * 0.4;
    }
    _carry += d;
    // The nudge keeps rounding error from swallowing an exact detent.
    final n = ((_carry + _carry.sign * 1e-9) / detentAngle).truncate();
    if (n == 0) return (d, null);
    _carry -= n * detentAngle;
    return (d, WheelTurn(n, _speed));
  }
}

enum WheelZone { menu, next, playPause, previous }

/// Which printed control lies under a point on the ring.
WheelZone zoneAt(Offset fromCentre) {
  final a = fromCentre.direction; // -pi..pi, 0 = right, clockwise positive
  if (a >= -math.pi * 3 / 4 && a < -math.pi / 4) return WheelZone.menu;
  if (a >= -math.pi / 4 && a < math.pi / 4) return WheelZone.next;
  if (a >= math.pi / 4 && a < math.pi * 3 / 4) return WheelZone.playPause;
  return WheelZone.previous;
}
