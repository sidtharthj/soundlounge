/// The wheel. Metal, print and shadows are painted once; a spin only moves an already painted layer.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import 'skin.dart';
import 'wheel_input.dart';
import 'wheel_math.dart';

/// Sizes as parts of the outer radius.
const _ring = 0.95, _rim = 0.845, _print = 0.615, _gap = 0.375, _button = 0.355;

class ClickWheel extends StatefulWidget {
  const ClickWheel({super.key, required this.input, required this.diameter, required this.playing});
  final WheelInput input;
  final double diameter;
  final bool playing;
  @override
  State<ClickWheel> createState() => _ClickWheelState();
}

enum _Press { none, ring, centre }

class _ClickWheelState extends State<ClickWheel> {
  final _tracker = WheelTracker();
  final ValueNotifier<(_Press, WheelZone?)> _down = ValueNotifier((_Press.none, null));
  int? _pointer;
  _Press _press = _Press.none;
  WheelZone _zone = WheelZone.menu;
  bool _turning = false, _held = false;
  Offset _start = Offset.zero;
  Timer? _hold;

  Offset _fromCentre(PointerEvent e) => e.localPosition - Offset(widget.diameter / 2, widget.diameter / 2);

  void _onDown(PointerDownEvent e) {
    if (_pointer != null || e.buttons == kSecondaryMouseButton) return;
    final p = _fromCentre(e), r = p.distance / (widget.diameter / 2);
    if (r > 1.02) return;
    _pointer = e.pointer;
    _start = p;
    _turning = _held = false;
    if (r <= _gap) {
      _press = _Press.centre;
      _down.value = (_Press.centre, null);
      _hold = Timer(const Duration(milliseconds: 480), () {
        _held = true;
        _down.value = (_Press.none, null);
        widget.input.hold();
      });
    } else {
      _press = _Press.ring;
      _zone = zoneAt(p);
      _tracker.start(p, e.timeStamp);
      _down.value = (_Press.ring, _zone);
      if (_zone == WheelZone.menu) {
        _hold = Timer(const Duration(milliseconds: 600), () {
          _held = true;
          _down.value = (_Press.none, null);
          widget.input.home();
        });
      }
    }
  }

  void _onMove(PointerMoveEvent e) {
    if (e.pointer != _pointer || _press != _Press.ring || _held) return;
    final p = _fromCentre(e);
    // Close to the centre a tiny movement is a huge angle, so ignore it.
    if (p.distance < widget.diameter * 0.08) return;
    if (!_turning) {
      if ((p - _start).distance < 7) return;
      _turning = true;
      _hold?.cancel();
      _down.value = (_Press.none, null);
    }
    final (angle, turn) = _tracker.move(p, e.timeStamp);
    widget.input.angle.value += angle;
    if (turn != null) widget.input.detents(turn);
  }

  void _onUp(PointerEvent e) {
    if (e.pointer != _pointer) return;
    _hold?.cancel();
    final act = e is PointerUpEvent && !_held && !_turning;
    final press = _press;
    _pointer = null;
    _press = _Press.none;
    _down.value = (_Press.none, null);
    if (!act) return;
    final i = widget.input;
    if (press == _Press.centre) return i.select();
    switch (_zone) {
      case WheelZone.menu:
        i.menu();
      case WheelZone.next:
        i.next();
      case WheelZone.previous:
        i.previous();
      case WheelZone.playPause:
        i.playPause();
    }
  }

  @override
  void dispose() {
    _hold?.cancel();
    _down.dispose();
    super.dispose();
  }

  Widget _spot(String label, Alignment at, VoidCallback onTap, {VoidCallback? onHold}) {
    final d = widget.diameter;
    return Align(
      alignment: at,
      child: Semantics(
        button: true,
        label: label,
        onTap: onTap,
        onLongPress: onHold,
        child: SizedBox.square(dimension: math.max(44, d * 0.26)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context), input = widget.input;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: SizedBox.square(
        dimension: widget.diameter,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onDown,
          onPointerMove: _onMove,
          onPointerUp: _onUp,
          onPointerCancel: _onUp,
          child: Stack(fit: StackFit.expand, children: [
            RepaintBoundary(child: CustomPaint(painter: _MetalPainter(skin))),
            AnimatedBuilder(
              animation: input.angle,
              builder: (_, child) => Transform.rotate(angle: input.angle.value, child: child),
              child: RepaintBoundary(child: CustomPaint(painter: _TurningPainter(skin))),
            ),
            RepaintBoundary(child: CustomPaint(painter: _PrintPainter(skin, _down))),
            Semantics(
              slider: true,
              label: 'Wheel',
              value: '',
              increasedValue: '',
              decreasedValue: '',
              onIncrease: () => input.step(1),
              onDecrease: () => input.step(-1),
            ),
            _spot('Menu', const Alignment(0, -0.85), input.menu, onHold: input.home),
            _spot('Previous', const Alignment(-0.85, 0), input.previous),
            _spot('Next', const Alignment(0.85, 0), input.next),
            _spot(widget.playing ? 'Pause' : 'Play', const Alignment(0, 0.85), input.playPause),
            _spot('Select', Alignment.center, input.select, onHold: input.hold),
          ]),
        ),
      ),
    );
  }
}

const _white = Color(0xFFFFFFFF), _black = Color(0xFF000000);

/// A stroke lit from the top left, for raised edges; swap the colours for sunken ones.
Paint _edge(Rect r, Color topLeft, Color bottomRight, double width) => Paint()
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [topLeft, bottomRight])
      .createShader(r);

/// The well in the shell and the lit metal ring. Never moves, because the light does not.
class _MetalPainter extends CustomPainter {
  _MetalPainter(this.skin);
  final Skin skin;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = size.width / 2;
    Rect at(double k) => Rect.fromCircle(center: c, radius: r * k);
    // Well.
    canvas.drawCircle(c, r, Paint()..color = mix(skin.shellShadow, _black, 0.5));
    canvas.drawCircle(c, r - 0.75, _edge(at(1), mix(skin.shellShadow, _black, 0.6), mix(skin.shell, _white, 0.35), 1.5));
    // Contact shadow at the lower right, a plain ramp rather than a blur.
    canvas.drawCircle(
      c + Offset(r * 0.007, r * 0.012),
      r * 0.962,
      Paint()..color = mix(skin.shellShadow, _black, 0.72),
    );
    // Lathe-turned metal catches the light in two opposite fans.
    final w = skin.wheel;
    final hi = mix(w, _white, 0.55), mid = w, lo = mix(w, _black, 0.17);
    _drawFans(canvas, c, r * _ring, [mid, mix(w, _white, 0.22), mid, lo, mid, hi, mid, lo]);
    canvas.drawCircle(c, r * _ring - 0.75, _edge(at(_ring), mix(w, _white, 0.75), mix(w, _black, 0.4), 1.5));
    // Rim step: the knurled edge sits a little lower than the face.
    canvas.drawCircle(c, r * _rim, _edge(at(_rim), mix(w, _black, 0.32), mix(w, _white, 0.6), 1.5));
    canvas.drawCircle(c, r * _rim - 1.5, _edge(at(_rim), mix(w, _white, 0.7), mix(w, _black, 0.2), 1));
  }

  /// Blends evenly spaced [colors] around a disc. A SweepGradient would do, but Android's renderer
  /// leaves black pixels along some of its stops.
  static void _drawFans(Canvas canvas, Offset c, double radius, List<Color> colors) {
    const steps = 144;
    final points = <Offset>[], shades = <Color>[];
    (Offset, Color) rim(int i) {
      final t = i % steps / steps, at = t * colors.length, k = at.floor();
      final a = t * 2 * math.pi;
      return (
        c + Offset(math.cos(a), math.sin(a)) * (radius + 1),
        mix(colors[k], colors[(k + 1) % colors.length], at - k),
      );
    }

    for (var i = 0; i < steps; i++) {
      final (from, shade) = rim(i);
      final (to, next) = rim(i + 1);
      points.addAll([c, from, to]);
      shades.addAll([mix(shade, next, 0.5), shade, next]);
    }
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: radius)));
    canvas.drawColor(colors.first, BlendMode.srcOver);
    canvas.drawVertices(ui.Vertices(ui.VertexMode.triangles, points, colors: shades), BlendMode.dst, Paint());
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MetalPainter o) => o.skin != skin;
}

/// Everything that goes round: brushing, knurling and the index notch.
class _TurningPainter extends CustomPainter {
  _TurningPainter(this.skin);
  final Skin skin;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = size.width / 2;
    Offset polar(double a, double k) => c + Offset(math.cos(a), math.sin(a)) * (r * k);
    final random = math.Random(7);
    final line = Paint()..strokeWidth = math.max(0.6, r * 0.0036);
    for (var i = 0; i < 420; i++) {
      final a = i * 2 * math.pi / 420 + random.nextDouble() * 0.012;
      final light = random.nextBool();
      line.color = (light ? _white : _black).withValues(alpha: (light ? 0.07 : 0.03) + random.nextDouble() * 0.07);
      canvas.drawLine(polar(a, _gap + 0.02 + random.nextDouble() * 0.05), polar(a, _rim - 0.02), line);
    }
    final ridge = Paint()..strokeWidth = r * 0.012;
    const ridges = 120;
    for (var i = 0; i < ridges; i++) {
      final a = i * 2 * math.pi / ridges;
      canvas.drawLine(polar(a, _rim + 0.018), polar(a, _ring - 0.018), ridge..color = _black.withValues(alpha: 0.26));
      canvas.drawLine(polar(a + 0.018, _rim + 0.018), polar(a + 0.018, _ring - 0.018),
          ridge..color = _white.withValues(alpha: 0.30));
    }
    // Index notch, at angle zero minus a quarter turn: straight up.
    canvas.save();
    canvas.translate(c.dx, c.dy);
    final w = r * 0.034;
    final notch = RRect.fromRectAndRadius(
        Rect.fromLTRB(-w / 2, -r * (_ring - 0.022), w / 2, -r * (_rim - 0.055)), Radius.circular(w / 2));
    canvas.drawRRect(notch.inflate(r * 0.013), Paint()..color = mix(skin.wheel, _black, 0.55));
    canvas.drawRRect(notch, Paint()..color = skin.accent);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TurningPainter o) => o.skin != skin;
}

/// Printed controls, the centre button and the pressed state.
class _PrintPainter extends CustomPainter {
  _PrintPainter(this.skin, this.down) : super(repaint: down);
  final Skin skin;
  final ValueNotifier<(_Press, WheelZone?)> down;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = size.width / 2;
    Rect at(double k) => Rect.fromCircle(center: c, radius: r * k);
    final (press, zone) = down.value;
    if (press == _Press.ring && zone != null) {
      final from = switch (zone) {
        WheelZone.menu => -math.pi * 3 / 4,
        WheelZone.next => -math.pi / 4,
        WheelZone.playPause => math.pi / 4,
        WheelZone.previous => math.pi * 3 / 4,
      };
      const middle = (_rim + _gap) / 2;
      canvas.drawArc(
          at(middle),
          from,
          math.pi / 2,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = r * (_rim - _gap)
            ..color = _black.withValues(alpha: 0.10));
    }

    final ink = Paint()..color = skin.wheelPrint;
    final menu = TextPainter(
      text: TextSpan(
          text: 'MENU',
          style: readingText(skin.wheelPrint, size: math.max(12, r * 0.095), bold: true, height: 1)
              .copyWith(letterSpacing: r * 0.012)),
      textDirection: TextDirection.ltr,
    )..layout();
    menu.paint(canvas, c + Offset(-menu.width / 2, -r * _print - menu.height / 2));
    menu.dispose();

    final u = r * 0.052; // half the height of a printed symbol
    void tri(Offset o, double dir) => canvas.drawPath(
        Path()
          ..moveTo(o.dx - u * 0.8 * dir, o.dy - u)
          ..lineTo(o.dx + u * 0.8 * dir, o.dy)
          ..lineTo(o.dx - u * 0.8 * dir, o.dy + u)
          ..close(),
        ink);
    void bar(Offset o, double w) =>
        canvas.drawRect(Rect.fromCenter(center: o, width: w, height: u * 2), ink);
    for (final dir in const [1.0, -1.0]) {
      final o = c + Offset(r * _print * dir, 0);
      tri(o + Offset(-u * 1.15 * dir, 0), dir);
      tri(o + Offset(u * 0.45 * dir, 0), dir);
      bar(o + Offset(u * 1.55 * dir, 0), u * 0.42);
    }
    final p = c + Offset(0, r * _print);
    tri(p + Offset(-u * 1.0, 0), 1);
    bar(p + Offset(u * 0.55, 0), u * 0.5);
    bar(p + Offset(u * 1.45, 0), u * 0.5);

    // Centre button: a shallow dish, so the light falls on the far side.
    final pressed = press == _Press.centre;
    final a = skin.accent;
    canvas.drawCircle(c, r * _gap, Paint()..color = mix(skin.wheel, _black, 0.68));
    canvas.drawCircle(c, r * _gap, _edge(at(_gap), mix(skin.wheel, _black, 0.35), mix(skin.wheel, _white, 0.6), 1.5));
    final k = pressed ? _button - 0.008 : _button;
    canvas.drawCircle(
        c,
        r * k,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [mix(a, _white, pressed ? 0.02 : 0.22), mix(a, _black, pressed ? 0.3 : 0.2)],
          ).createShader(at(k)));
    canvas.drawCircle(
        c,
        r * (k - 0.035),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [mix(a, _black, pressed ? 0.2 : 0.09), mix(a, _white, pressed ? 0.0 : 0.09)],
          ).createShader(at(k)));
  }

  @override
  bool shouldRepaint(_PrintPainter o) => o.skin != skin;
}
