/// A turned metal knob. Face and shadow stand still under the light; only the grip and the mark go round.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../device/click_wheel.dart' show drawFans, edgePaint;
import '../device/device_keys.dart';
import '../device/skin.dart';
import '../device/wheel_math.dart';
import 'front_painter.dart' show trimOf;

/// The volume knob has a line that points at the scale. The scroll knob has a hollow for a fingertip.
enum KnobMark { line, hollow }

class Knob extends StatefulWidget {
  const Knob({
    super.key,
    required this.diameter,
    required this.angle,
    required this.mark,
    required this.label,
    required this.value,
    required this.pressLabel,
    required this.onAngle,
    required this.onStep,
    required this.onPress,
    required this.onScroll,
    this.onHold,
  });

  final double diameter;
  final ValueListenable<double> angle;
  final KnobMark mark;
  final String label, value;

  /// What a press does, for screen readers.
  final String pressLabel;

  /// Turned by a finger: by how much, and the detents crossed if there were any.
  final void Function(double angle, WheelTurn? turn) onAngle;

  /// One step from a screen reader.
  final ValueChanged<int> onStep;

  /// Mouse wheel or trackpad, in pixels.
  final void Function(double dy, {required double perDetent}) onScroll;
  final VoidCallback onPress;
  final VoidCallback? onHold;
  @override
  State<Knob> createState() => _KnobState();
}

class _KnobState extends State<Knob> {
  final _tracker = WheelTracker();
  final ValueNotifier<bool> _down = ValueNotifier(false);
  int? _pointer;
  bool _turning = false, _held = false;
  Offset _start = Offset.zero;
  Timer? _hold;

  Offset _fromCentre(PointerEvent e) => e.localPosition - Offset(widget.diameter / 2, widget.diameter / 2);

  void _onDown(PointerDownEvent e) {
    if (_pointer != null || e.buttons == kSecondaryMouseButton) return;
    final p = _fromCentre(e);
    if (p.distance > widget.diameter * 0.53) return;
    _pointer = e.pointer;
    _start = p;
    _turning = _held = false;
    _tracker.start(p, e.timeStamp);
    _down.value = true;
    if (widget.onHold case final hold?) {
      _hold = Timer(const Duration(milliseconds: 480), () {
        _held = true;
        _down.value = false;
        hold();
      });
    }
  }

  void _onMove(PointerMoveEvent e) {
    if (e.pointer != _pointer || _held) return;
    final p = _fromCentre(e);
    // Close to the centre a tiny movement is a huge angle, so ignore it.
    if (p.distance < widget.diameter * 0.08) return;
    if (!_turning) {
      if ((p - _start).distance < 6) return;
      _turning = true;
      _hold?.cancel();
      _down.value = false;
      _tracker.start(p, e.timeStamp);
      return;
    }
    final (angle, turn) = _tracker.move(p, e.timeStamp);
    widget.onAngle(angle, turn);
  }

  void _onUp(PointerEvent e) {
    if (e.pointer != _pointer) return;
    _hold?.cancel();
    _pointer = null;
    _down.value = false;
    if (e is PointerUpEvent && !_held && !_turning) widget.onPress();
  }

  @override
  void dispose() {
    _hold?.cancel();
    _down.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    return Semantics(
      container: true,
      slider: true,
      label: widget.label,
      value: widget.value,
      increasedValue: widget.value,
      decreasedValue: widget.value,
      onIncrease: () => widget.onStep(1),
      onDecrease: () => widget.onStep(-1),
      child: Semantics(
        container: true,
        button: true,
        label: widget.pressLabel,
        onTap: widget.onPress,
        onLongPress: widget.onHold,
        child: SizedBox.square(
          dimension: widget.diameter,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onDown,
            onPointerMove: _onMove,
            onPointerUp: _onUp,
            onPointerCancel: _onUp,
            onPointerSignal: (e) {
              if (e is PointerScrollEvent) {
                GestureBinding.instance.pointerSignalResolver
                    .register(e, (e) => widget.onScroll((e as PointerScrollEvent).scrollDelta.dy, perDetent: 60));
              }
            },
            onPointerPanZoomUpdate: (e) {
              DeviceKeys.take(e);
              widget.onScroll(-e.panDelta.dy, perDetent: 24);
            },
            child: Stack(fit: StackFit.expand, clipBehavior: Clip.none, children: [
              RepaintBoundary(child: CustomPaint(painter: _BodyPainter(skin))),
              AnimatedBuilder(
                animation: widget.angle,
                builder: (_, child) => Transform.rotate(angle: widget.angle.value, child: child),
                child: RepaintBoundary(child: CustomPaint(painter: _GripPainter(skin))),
              ),
              RepaintBoundary(child: CustomPaint(painter: _FacePainter(skin, _down))),
              RepaintBoundary(child: CustomPaint(painter: _MarkPainter(skin, widget.mark, widget.angle))),
            ]),
          ),
        ),
      ),
    );
  }
}

const _white = Color(0xFFFFFFFF), _black = Color(0xFF000000);

/// Parts of the outer radius.
const _grip = 0.97, _face = 0.80;

class _BodyPainter extends CustomPainter {
  _BodyPainter(this.skin);
  final Skin skin;
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = size.width / 2, metal = trimOf(skin);
    Rect at(double k) => Rect.fromCircle(center: c, radius: r * k);
    // It stands clear of the plate, so its shadow falls to the lower right. A ramp, not a blur.
    for (final (d, a) in const [(0.11, 0.07), (0.085, 0.09), (0.06, 0.12), (0.035, 0.18), (0.015, 0.3)]) {
      canvas.drawCircle(c + Offset(r * d * 0.7, r * d * 1.15), r * _grip, Paint()..color = _black.withValues(alpha: a));
    }
    final dark = mix(metal, _black, 0.42);
    drawFans(canvas, c, r * _grip, [mix(dark, _black, 0.1), dark, dark, mix(dark, _black, 0.35), dark, mix(metal, _white, 0.1), metal, dark]);
    canvas.drawCircle(c, r * _grip, edgePaint(at(_grip), mix(metal, _white, 0.4), mix(metal, _black, 0.7), r * 0.014));
  }

  @override
  bool shouldRepaint(_BodyPainter o) => o.skin != skin;
}

class _GripPainter extends CustomPainter {
  _GripPainter(this.skin);
  final Skin skin;
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = size.width / 2;
    const ridges = 84;
    final dark = <Offset>[], light = <Offset>[];
    for (var i = 0; i < ridges; i++) {
      final a = i * 2 * math.pi / ridges;
      dark.addAll([c + Offset.fromDirection(a, r * (_face + 0.01)), c + Offset.fromDirection(a, r * (_grip - 0.012))]);
      light.addAll([c + Offset.fromDirection(a + 0.028, r * (_face + 0.01)), c + Offset.fromDirection(a + 0.028, r * (_grip - 0.012))]);
    }
    void lines(List<Offset> p, Color color, double w) {
      final path = Path();
      for (var i = 0; i < p.length; i += 2) {
        path
          ..moveTo(p[i].dx, p[i].dy)
          ..lineTo(p[i + 1].dx, p[i + 1].dy);
      }
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = w
            ..color = color);
    }

    lines(dark, _black.withValues(alpha: 0.42), r * 0.030);
    lines(light, _white.withValues(alpha: 0.26), r * 0.018);
  }

  @override
  bool shouldRepaint(_GripPainter o) => o.skin != skin;
}

/// Turned on a lathe: rings, and two opposite fans of light that stay where the lamp is.
class _FacePainter extends CustomPainter {
  _FacePainter(this.skin, this.down) : super(repaint: down);
  final Skin skin;
  final ValueNotifier<bool> down;
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = size.width / 2;
    final metal = down.value ? mix(trimOf(skin), _black, 0.12) : trimOf(skin);
    Rect at(double k) => Rect.fromCircle(center: c, radius: r * k);
    canvas.drawCircle(c, r * (_face + 0.012), Paint()..color = mix(metal, _black, 0.5));
    // The chamfer.
    canvas.drawCircle(
        c,
        r * _face,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [mix(metal, _white, 0.85), mix(metal, _white, 0.1), mix(metal, _black, 0.36)],
          ).createShader(at(_face)));
    drawFans(canvas, c, r * (_face - 0.045), [
      mix(metal, _black, 0.03),
      mix(metal, _white, 0.18),
      metal,
      mix(metal, _black, 0.2),
      mix(metal, _black, 0.03),
      mix(metal, _white, 0.62),
      metal,
      mix(metal, _black, 0.2),
    ]);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.5, r * 0.006);
    final random = math.Random(5);
    for (var k = 0.05; k < _face - 0.06; k += 0.026) {
      final light = random.nextBool();
      canvas.drawCircle(c, r * k, ring..color = (light ? _white : _black).withValues(alpha: 0.05 + random.nextDouble() * 0.05));
    }
    if (down.value) canvas.drawCircle(c, r * (_face - 0.045), Paint()..color = _black.withValues(alpha: 0.07));
  }

  @override
  bool shouldRepaint(_FacePainter o) => o.skin != skin;
}

/// Goes round without being turned itself, so that the light in the hollow stays put.
class _MarkPainter extends CustomPainter {
  _MarkPainter(this.skin, this.mark, this.angle) : super(repaint: angle);
  final Skin skin;
  final KnobMark mark;
  final ValueListenable<double> angle;
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = size.width / 2, metal = trimOf(skin);
    final to = Offset.fromDirection(angle.value);
    if (mark == KnobMark.line) {
      final a = c + to * (r * 0.42), b = c + to * (r * 0.70);
      Paint line(double w, Color color) => Paint()
        ..strokeWidth = r * w
        ..strokeCap = StrokeCap.round
        ..color = color;
      canvas
        ..drawLine(a, b, line(0.105, mix(metal, _white, 0.7)))
        ..drawLine(a - Offset(r * 0.008, r * 0.01), b - Offset(r * 0.008, r * 0.01), line(0.095, mix(metal, _black, 0.62)))
        ..drawLine(a, b, line(0.055, skin.accent));
      return;
    }
    final o = c + to * (r * 0.5), box = Rect.fromCircle(center: o, radius: r * 0.17);
    canvas
      ..drawCircle(
          o,
          r * 0.17,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [mix(metal, _black, 0.5), mix(metal, _black, 0.08), mix(metal, _white, 0.55)],
              stops: const [0, 0.55, 1],
            ).createShader(box))
      ..drawCircle(o, r * 0.17, edgePaint(box, mix(metal, _black, 0.55), mix(metal, _white, 0.85), r * 0.014));
  }

  @override
  bool shouldRepaint(_MarkPainter o) => o.skin != skin || o.mark != mark;
}
