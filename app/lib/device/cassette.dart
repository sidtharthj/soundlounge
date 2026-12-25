/// A cassette drawn in screen dots. Only the label carries colour.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'pixel.dart';
import 'skin.dart';

class Cassette extends StatefulWidget {
  const Cassette({
    super.key,
    required this.title,
    required this.label,
    required this.wound,
    this.side = 'A',
    this.minutes = 60,
    this.turning = false,
    this.rewinding = false,
    this.width = 276,
    this.dot,
  });

  final String title;
  final Color label;

  /// 0..1: how much tape sits on the right-hand reel.
  final double wound;
  final String side;
  final int minutes;
  final bool turning;

  /// While [turning]: fast, and the other way.
  final bool rewinding;
  final double width;

  /// The size of a dot where something else has settled it, as the deck does. Otherwise it follows from [width].
  final double? dot;

  /// Dots across and down.
  static const _w = 92, _h = 56;
  static double widthFor(double width) => _dot(width) * _w;
  static double heightFor(double width) => _dot(width) * _h;
  static double _dot(double width) => math.max(1, (width / _w * 2).floor() / 2);

  @override
  State<Cassette> createState() => _CassetteState();
}

class _CassetteState extends State<Cassette> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  void _sync() {
    final go = widget.turning && !MediaQuery.disableAnimationsOf(context);
    final turn = Duration(milliseconds: widget.rewinding ? 380 : 2400);
    if (go && (!_c.isAnimating || _c.duration != turn)) {
      _c
        ..duration = turn
        ..repeat();
    }
    if (!go && _c.isAnimating) _c.stop();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(Cassette old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    final dot = widget.dot ?? Cassette._dot(widget.width);
    final pen = penOn(widget.label);
    return Semantics(
      label: 'Tape ${widget.title}, side ${widget.side}, ${widget.minutes} minutes',
      excludeSemantics: true,
      child: SizedBox(
        width: dot * Cassette._w,
        height: dot * Cassette._h,
        child: MediaQuery.withNoTextScaling(
          child: Stack(children: [
            Positioned.fill(
              child: RepaintBoundary(child: CustomPaint(painter: _BodyPainter(skin, widget.label, dot))),
            ),
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(painter: _ReelPainter(skin, widget.wound.clamp(0, 1), dot, _c, widget.rewinding)),
              ),
            ),
            Positioned(
              left: dot * 9,
              right: dot * 9,
              top: dot * 5,
              height: dot * 10,
              child: Row(children: [
                Text(widget.side, style: pixelText(pen, dot * 8, weight: 700, height: 1)),
                SizedBox(width: dot * 4),
                Expanded(
                  child: Text(widget.title,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: pixelText(pen, dot * 6.5, height: 1.1)),
                ),
                SizedBox(width: dot * 3),
                Text('${widget.minutes}', style: pixelText(pen, dot * 6.5, height: 1.1)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Ink for a label, dark or light, whichever can be read better.
Color penOn(Color label) {
  const dark = Color(0xFF0B0C0E), light = Color(0xFFFFFFFF);
  return contrast(dark, label) >= contrast(light, label) ? dark : light;
}

class _BodyPainter extends CustomPainter {
  _BodyPainter(this.skin, this.label, this.dot);
  final Skin skin;
  final Color label;
  final double dot;

  @override
  void paint(Canvas canvas, Size size) {
    final b = PixelBrush(canvas, dot);
    final dark = skin.ink.computeLuminance() < skin.bg.computeLuminance();
    final edge = dark ? skin.ink : skin.tones[2];
    final body = dark ? skin.tones[2] : skin.tones[1];
    final rule = mix(label, const Color(0xFF23262B), 0.35);
    b.box(0, 0, 92, 56, edge, cut: 2);
    b.box(1, 1, 90, 54, body, cut: 2);
    b.rect(3, 1, 86, 1, mix(body, const Color(0xFFFFFFFF), 0.25));
    // Label: a strip to write on, and the same colour below.
    b.box(6, 4, 80, 38, edge);
    b.box(7, 5, 78, 36, label);
    b.rect(9, 14, 74, 1, rule);
    b.rect(7, 16, 78, 1, edge);
    b.rect(7, 37, 78, 1, rule);
    b.rect(7, 39, 78, 1, rule);
    // Head opening.
    b.rect(20, 46, 52, 9, edge);
    b.rect(18, 50, 56, 5, edge);
    b.rect(21, 47, 50, 8, skin.tones[1]);
    b.rect(19, 51, 54, 4, skin.tones[1]);
    for (final x in const [25, 34, 56, 65]) {
      b.rect(x, 50, 2, 2, edge);
    }
    for (final (x, y) in const [(3, 3), (87, 3), (3, 51), (87, 51)]) {
      b.rect(x, y, 2, 2, edge);
    }
  }

  @override
  bool shouldRepaint(_BodyPainter o) => o.skin != skin || o.label != label || o.dot != dot;
}

class _ReelPainter extends CustomPainter {
  _ReelPainter(this.skin, this.wound, this.dot, this.turn, this.back) : super(repaint: turn);
  final Skin skin;
  final double wound, dot;
  final Animation<double> turn;
  final bool back;

  @override
  void paint(Canvas canvas, Size size) {
    const x = 20, y = 20, w = 52, h = 15;
    const glass = Color(0xFFD9D4C6), tape = Color(0xFF3A3630), hub = Color(0xFFF4F1E8), edge = Color(0xFF23262B);
    final b = PixelBrush(canvas, dot);
    b.box(x - 1, y - 1, w + 2, h + 2, edge);
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(x * dot, y * dot, w * dot, h * dot), doAntiAlias: false);
    b.rect(x, y, w, h, glass);
    // Tape is wound by area, so the radius follows the square root.
    double pack(double part) => math.sqrt(36 + part * (18 * 18 - 36));
    const cy = 27.5;
    // Twelve positions a turn keeps the reels stepping like the rest of the screen.
    final a = (turn.value * 12).floor() / 12 * math.pi * (back ? -2 : 2);
    for (final (cx, part) in [(31.5, 1 - wound), (60.5, wound)]) {
      b.disc(cx, cy, pack(part), tape);
      b.disc(cx, cy, 5.5, hub);
      b.polar(cx, cy, 5.5, edge, (angle, r) {
        // Four teeth pointing inwards from the rim of the hub.
        final m = (angle - a) % (math.pi / 2);
        return r <= 4.4 && (r < 2.6 || m > math.pi / 4.4);
      });
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ReelPainter o) => o.skin != skin || o.wound != wound || o.dot != dot || o.back != back;
}
