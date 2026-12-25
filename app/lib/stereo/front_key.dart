/// Keys that are pressed: in the colour of the cabinet, set into the metal deck.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../device/skin.dart';
import '../screens/app.dart';
import 'front_painter.dart' show lampOff;

/// Printed on a key, drawn rather than typed.
enum Print { previous, play, next, heart, shuffle, repeat, repeatOne, moon, more, back, home }

TextStyle keyStyle(Color ink, double size) => readingText(ink, size: size, bold: true, height: 1.12);

/// The largest size from [least] to [most] at which each of [words] fits in [width], or null when none does.
double? keyText(Iterable<String> words, double width, {required double least, required double most}) {
  var widest = 0.0;
  for (final w in words) {
    final p = TextPainter(text: TextSpan(text: w, style: keyStyle(const Color(0xFF000000), 20)), textDirection: TextDirection.ltr)
      ..layout();
    widest = math.max(widest, p.width);
    p.dispose();
  }
  final size = 20 * width / widest;
  return size < least ? null : math.min(size, most);
}

class FrontKey extends StatefulWidget {
  const FrontKey({
    super.key,
    required this.label,
    required this.onTap,
    required this.u,
    this.print,
    this.text,
    this.size = 15,
    this.lit,
    this.accent = false,
    this.onHold,
    this.state,
  });

  /// Read out, and printed unless [text] says otherwise.
  final String label;
  final VoidCallback onTap;

  /// One unit of the front.
  final double u;
  final Print? print;

  /// Null for a key that only carries its symbol.
  final String? text;

  /// Of the text. The same for a whole row of keys; see [keyText].
  final double size;

  /// Whether the lamp is on, or null for a key without one.
  final bool? lit;

  /// The one key that matters most.
  final bool accent;
  final VoidCallback? onHold;

  /// Read out after the label, for example On.
  final String? state;
  @override
  State<FrontKey> createState() => _FrontKeyState();
}

class _FrontKeyState extends State<FrontKey> {
  bool _down = false;
  Timer? _hold;

  void _press(bool down) {
    _hold?.cancel();
    if (down != _down) {
      final feedback = AppScope.of(context).feedback;
      down ? feedback.keyDown() : feedback.keyUp();
    }
    setState(() => _down = down);
  }

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context), w = widget, u = w.u;
    final face = w.accent ? skin.accent : skin.shell;
    final ink = _printOn(skin, face);
    return Semantics(
      container: true,
      button: true,
      label: w.label,
      value: w.state,
      toggled: w.print == null ? null : w.lit,
      onTap: w.onTap,
      onLongPress: w.onHold,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _press(true),
        onTapCancel: () => _press(false),
        onTap: () {
          _press(false);
          w.onTap();
        },
        onLongPress: w.onHold == null
            ? null
            : () {
                _press(false);
                w.onHold!();
              },
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _KeyPainter(skin, face, u, _down, w.lit),
            child: Transform.translate(
              offset: Offset(0, _down ? 1.2 * u : 0),
              child: Padding(
                padding: EdgeInsets.fromLTRB(5 * u, (w.lit == null ? 5 : 11) * u, 5 * u, 6 * u),
                child: Center(child: _content(ink)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(Color ink) {
    final w = widget, u = w.u;
    final symbol = w.print == null
        ? null
        : CustomPaint(size: Size.square((w.text == null ? 30 : 23) * u), painter: _PrintPainter(w.print!, ink));
    if (w.text == null) return symbol ?? const SizedBox();
    final words = Text(w.text!, style: keyStyle(ink, w.size), textScaler: TextScaler.noScaling, maxLines: 1, softWrap: false);
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: symbol == null ? words : Column(mainAxisSize: MainAxisSize.min, children: [symbol, SizedBox(height: 4 * u), words]),
    );
  }

  static Color _printOn(Skin s, Color face) {
    const light = Color(0xFFF7F5F0), dark = Color(0xFF1C1F24);
    if (face == s.shell) return s.shellPrint;
    return contrast(dark, face) >= contrast(light, face) ? dark : light;
  }
}

const _white = Color(0xFFFFFFFF), _black = Color(0xFF000000);

class _KeyPainter extends CustomPainter {
  _KeyPainter(this.skin, this.face, this.u, this.down, this.lit);
  final Skin skin;
  final Color face;
  final double u;
  final bool down;
  final bool? lit;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size, well = RRect.fromRectAndRadius(all, Radius.circular(5 * u));
    canvas.drawRRect(well, Paint()..color = mix(skin.wheel, _black, 0.78));
    canvas.drawRRect(
        well.inflate(0.5 * u),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 * u
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [mix(skin.wheel, _black, 0.45), mix(skin.wheel, _white, 0.7)],
          ).createShader(all));
    // Pressed, it goes down until its top edge lies in the shadow.
    final box = down
        ? Rect.fromLTRB(2 * u, 3.4 * u, size.width - 2 * u, size.height - 1.2 * u)
        : Rect.fromLTRB(1.6 * u, 1.4 * u, size.width - 1.6 * u, size.height - 3.2 * u);
    final key = RRect.fromRectAndRadius(box, Radius.circular(3.6 * u));
    if (!down) canvas.drawRRect(key.shift(Offset(0, 1.8 * u)), Paint()..color = mix(face, _black, 0.55));
    canvas.drawRRect(
        key,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: down
                ? [mix(face, _black, 0.26), mix(face, _black, 0.14)]
                : [mix(face, _white, 0.17), face, mix(face, _black, 0.12)],
          ).createShader(box));
    canvas.drawRRect(
        key.deflate(0.6 * u),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 * u
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: down
                ? [mix(face, _black, 0.4), mix(face, _black, 0.1)]
                : [mix(face, _white, 0.45), mix(face, _white, 0.08), mix(face, _black, 0.25)],
          ).createShader(box));
    if (lit case final on?) {
      final lamp = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(size.width / 2, box.top + 6.2 * u), width: 20 * u, height: 4.4 * u),
          Radius.circular(2.2 * u));
      canvas.drawRRect(lamp.inflate(0.9 * u), Paint()..color = mix(face, _black, 0.6));
      canvas.drawRRect(lamp, Paint()..color = on ? skin.accent : lampOff(skin));
      if (on) {
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromLTWH(lamp.left + 1.5 * u, lamp.top + 0.7 * u, lamp.width - 3 * u, 1.1 * u), Radius.circular(u)),
            Paint()..color = _white.withValues(alpha: 0.5));
      }
    }
  }

  @override
  bool shouldRepaint(_KeyPainter o) =>
      o.skin != skin || o.face != face || o.u != u || o.down != down || o.lit != lit;
}

/// Symbols on a grid of 24.
class _PrintPainter extends CustomPainter {
  _PrintPainter(this.print, this.ink);
  final Print print;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final fill = Paint()..color = ink;
    final line = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void poly(List<(double, double)> p) {
      final path = Path()..moveTo(p.first.$1, p.first.$2);
      for (final (x, y) in p.skip(1)) {
        path.lineTo(x, y);
      }
      canvas.drawPath(path..close(), fill);
    }

    switch (print) {
      case Print.previous:
        poly([(21, 5), (12, 12), (21, 19)]);
        poly([(12.5, 5), (3.5, 12), (12.5, 19)]);
        canvas.drawRect(const Rect.fromLTWH(1, 5, 2.6, 14), fill);
      case Print.next:
        poly([(3, 5), (12, 12), (3, 19)]);
        poly([(11.5, 5), (20.5, 12), (11.5, 19)]);
        canvas.drawRect(const Rect.fromLTWH(20.4, 5, 2.6, 14), fill);
      case Print.play:
        poly([(1, 4), (12, 12), (1, 20)]);
        canvas.drawRect(const Rect.fromLTWH(14, 4, 3.4, 16), fill);
        canvas.drawRect(const Rect.fromLTWH(20, 4, 3.4, 16), fill);
      case Print.heart:
        canvas.drawPath(
            Path()
              ..moveTo(12, 21)
              ..cubicTo(3, 14.5, 1, 10.5, 2.4, 7)
              ..cubicTo(4, 3, 9.6, 3, 12, 7.4)
              ..cubicTo(14.4, 3, 20, 3, 21.6, 7)
              ..cubicTo(23, 10.5, 21, 14.5, 12, 21)
              ..close(),
            fill);
      case Print.shuffle:
        canvas.drawPath(
            Path()
              ..moveTo(1.5, 6.5)
              ..lineTo(6, 6.5)
              ..lineTo(14, 17.5)
              ..lineTo(18, 17.5)
              ..moveTo(1.5, 17.5)
              ..lineTo(6, 17.5)
              ..lineTo(8, 14.8)
              ..moveTo(12, 9.2)
              ..lineTo(14, 6.5)
              ..lineTo(18, 6.5),
            line);
        poly([(17, 2.4), (23, 6.5), (17, 10.6)]);
        poly([(17, 13.4), (23, 17.5), (17, 21.6)]);
      case Print.repeat || Print.repeatOne:
        canvas.drawPath(
            Path()
              ..moveTo(3, 11)
              ..lineTo(3, 6.5)
              ..lineTo(17, 6.5)
              ..moveTo(21, 13)
              ..lineTo(21, 17.5)
              ..lineTo(7, 17.5),
            line);
        poly([(16, 2.4), (22, 6.5), (16, 10.6)]);
        poly([(8, 13.4), (2, 17.5), (8, 21.6)]);
        if (print == Print.repeatOne) {
          canvas.drawPath(
              Path()
                ..moveTo(10.4, 10.6)
                ..lineTo(12.4, 9.6)
                ..lineTo(12.4, 14.6),
              line..strokeWidth = 2);
        }
      case Print.moon:
        canvas.drawPath(
            Path.combine(PathOperation.difference, Path()..addOval(const Rect.fromLTWH(3, 2, 19, 20)),
                Path()..addOval(const Rect.fromLTWH(9.5, -0.5, 17, 17))),
            fill);
      case Print.more:
        for (final x in const [4.0, 12.0, 20.0]) {
          canvas.drawCircle(Offset(x, 12), 2.5, fill);
        }
      case Print.back:
        canvas.drawPath(
            Path()
              ..moveTo(8, 7)
              ..lineTo(16, 7)
              ..arcToPoint(const Offset(16, 18), radius: const Radius.circular(5.5))
              ..lineTo(5, 18),
            line);
        poly([(9, 2), (2, 7), (9, 12)]);
      case Print.home:
        poly([(12, 2.5), (23, 12), (1, 12)]);
        canvas.drawPath(
            Path()
              ..addRect(const Rect.fromLTWH(4.5, 11, 15, 10))
              ..addRect(const Rect.fromLTWH(10, 14.5, 4, 6.5))
              ..fillType = PathFillType.evenOdd,
            fill);
    }
  }

  @override
  bool shouldRepaint(_PrintPainter o) => o.print != print || o.ink != ink;
}
