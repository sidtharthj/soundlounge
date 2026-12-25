/// The front of the stereo: cabinet, loudspeakers, metal deck, and the frames of the displays.
/// All of it stands still, so it is painted once.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../device/click_wheel.dart' show drawFans, edgePaint;
import '../device/device_shell.dart' show shellGrain;
import '../device/skin.dart';
import 'stereo_layout.dart';

const _white = Color(0xFFFFFFFF), _black = Color(0xFF000000);

/// Knobs and trim. Where the accent is itself a metal or white, as on the black skin, it is the trim.
Color trimOf(Skin s) => HSVColor.fromColor(s.accent).saturation < 0.12 ? s.accent : s.wheel;

/// Whether a skin's accent can be told from its keys by colour. Lamps need another shape if not.
Color lampOff(Skin s) => mix(s.shellShadow, _black, 0.55);

/// Text cut into the front: the lower edge of each letter catches the light.
void engrave(Canvas canvas, String text, Offset at, Color ink, double size,
    {Alignment align = Alignment.center, TextStyle? face, Color? light}) {
  final style = face ?? printedText(ink, size: size);
  TextPainter lay(TextStyle style) =>
      TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr)..layout();
  final p = lay(style);
  final o = at - align.alongSize(p.size);
  if (light != null) {
    lay(style.copyWith(color: light))
      ..paint(canvas, o + Offset(0, size * 0.06))
      ..dispose();
  }
  p
    ..paint(canvas, o)
    ..dispose();
}

class FrontPainter extends CustomPainter {
  FrontPainter(this.skin, this.l, this.dpr);
  final Skin skin;
  final StereoLayout l;
  final double dpr;

  /// Fine horizontal scratches, made once and tiled.
  static ui.Image? _brush;
  static ui.Image get _brushed {
    if (_brush case final b?) return b;
    const w = 512, h = 256;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec), random = math.Random(11);
    final p = Paint()..isAntiAlias = false;
    for (var y = 0; y < h; y++) {
      // Every line of the metal has a shade of its own, and scratches of different length on top.
      final base = random.nextDouble();
      p.color = (base > 0.5 ? _white : _black).withValues(alpha: (base - 0.5).abs() * 0.10);
      c.drawRect(Rect.fromLTWH(0, y.toDouble(), w.toDouble(), 1), p);
      for (var i = 0; i < 3; i++) {
        final x = random.nextInt(w).toDouble(), length = 40.0 + random.nextInt(300);
        p.color = (random.nextBool() ? _white : _black).withValues(alpha: 0.02 + random.nextDouble() * 0.05);
        c.drawRect(Rect.fromLTWH(x, y.toDouble(), length, 1), p);
        c.drawRect(Rect.fromLTWH(x - w, y.toDouble(), length, 1), p);
      }
    }
    final pic = rec.endRecording();
    final image = pic.toImageSync(w, h);
    pic.dispose();
    return _brush = image;
  }

  @override
  void paint(Canvas canvas, Size size) {
    _cabinet(canvas, size);
    for (final g in l.grilles) {
      _grille(canvas, g);
    }
    for (final b in l.bezels) {
      _bezel(canvas, b);
    }
    _deck(canvas, l.deck);
    final u = l.u;
    engrave(canvas, 'SoundLounge', Offset(l.bezels.first.left + 2 * u, l.lip * 0.52), skin.shellPrint, math.max(16, 19 * u),
        align: Alignment.centerLeft,
        face: readingText(skin.shellPrint, size: math.max(16, 19 * u), bold: true, height: 1).copyWith(letterSpacing: 0.4 * u),
        light: mix(skin.shell, _white, 0.2).withValues(alpha: 0.5));
  }

  void _cabinet(Canvas canvas, Size size) {
    final all = Offset.zero & size, u = l.u;
    canvas.drawRect(
        all,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [skin.shell, skin.shellShadow],
          ).createShader(all));
    canvas.drawRect(all,
        Paint()..shader = ImageShader(shellGrain, TileMode.repeated, TileMode.repeated, Matrix4.identity().storage));
    // One light edge, one shadow edge.
    final e = 2.5 * u, light = mix(skin.shell, _white, 0.38), dark = mix(skin.shellShadow, _black, 0.4);
    canvas
      ..drawRect(Rect.fromLTWH(0, 0, size.width, e), Paint()..color = light)
      ..drawRect(Rect.fromLTWH(0, 0, e, size.height), Paint()..color = light)
      ..drawRect(Rect.fromLTWH(0, size.height - e, size.width, e), Paint()..color = dark)
      ..drawRect(Rect.fromLTWH(size.width - e, 0, e, size.height), Paint()..color = dark);
  }

  /// Slats in front of a dark cone.
  void _grille(Canvas canvas, Rect r) {
    final u = l.u, frame = RRect.fromRectAndRadius(r, Radius.circular(7 * u));
    _sunken(canvas, frame, 1.5 * u);
    canvas.save();
    canvas.clipRRect(frame.deflate(1.5 * u));
    canvas.drawRect(r, Paint()..color = mix(skin.shellShadow, _black, 0.78));
    // The cones behind, just light enough to be guessed at.
    final long = r.longestSide, short = r.shortestSide, tall = r.height > r.width;
    final n = math.max(1, (long / (short * 1.6)).floor()).clamp(1, 3);
    for (var i = 0; i < n; i++) {
      final at = long * (i + 0.5) / n;
      final c = tall ? Offset(r.center.dx, r.top + at) : Offset(r.left + at, r.center.dy);
      final radius = math.min(short * 0.62, long / n * 0.46);
      for (final (k, a) in const [(1.0, 0.10), (0.9, 0.0), (0.84, 0.07), (0.36, 0.16)]) {
        canvas.drawCircle(c, radius * k, Paint()..color = mix(mix(skin.shellShadow, _black, 0.78), _white, a));
      }
    }
    // One slat, repeated: opening, lit upper edge, face, shadow underneath.
    final pitch = (12 * u * dpr).roundToDouble() / dpr;
    const open = 0.40;
    final face = mix(skin.shell, skin.shellShadow, r.center.dx / l.size.width);
    final slats = Rect.fromLTWH(r.left, r.top, r.width, pitch);
    canvas.drawRect(
        r,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            tileMode: TileMode.repeated,
            colors: [
              _black.withValues(alpha: 0.55),
              _black.withValues(alpha: 0),
              mix(face, _white, 0.42),
              mix(face, _white, 0.16),
              mix(face, _black, 0.08),
              mix(face, _black, 0.42),
            ],
            stops: const [0, open, open, open + 0.1, 0.88, 1],
          ).createShader(slats));
    // The frame throws a shadow on the slats.
    _shade(canvas, r, Alignment.topCenter, 14 * u, 0.42);
    _shade(canvas, r, Alignment.centerLeft, 9 * u, 0.36);
    _shade(canvas, r, Alignment.centerRight, 5 * u, 0.16);
    canvas.restore();
    // Two struts keep the slats from rattling.
    if (tall && r.width > 130 * u) {
      for (final x in [r.left + r.width / 3, r.right - r.width / 3]) {
        final bar = Rect.fromCenter(center: Offset(x, r.center.dy), width: 5 * u, height: r.height - 3 * u);
        canvas.drawRect(bar.shift(Offset(2 * u, 0)), Paint()..color = _black.withValues(alpha: 0.35));
        canvas.drawRect(
            bar, Paint()..shader = LinearGradient(colors: [mix(face, _white, 0.3), mix(face, _black, 0.15)]).createShader(bar));
      }
    }
  }

  void _shade(Canvas canvas, Rect r, Alignment from, double depth, double alpha) {
    final band = switch (from) {
      Alignment.topCenter => Rect.fromLTWH(r.left, r.top, r.width, depth),
      Alignment.centerLeft => Rect.fromLTWH(r.left, r.top, depth, r.height),
      _ => Rect.fromLTWH(r.right - depth, r.top, depth, r.height),
    };
    canvas.drawRect(
        band,
        Paint()
          ..shader = LinearGradient(begin: from, end: -from, colors: [
            _black.withValues(alpha: alpha),
            _black.withValues(alpha: 0),
          ]).createShader(band));
  }

  /// The edge of an opening: dark where the light comes from, lit on the far side.
  void _sunken(Canvas canvas, RRect r, double width, {Color? light}) => canvas.drawRRect(
      r.inflate(width / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [mix(skin.shellShadow, _black, 0.62), light ?? mix(skin.shell, _white, 0.42)],
          stops: const [0.35, 1],
        ).createShader(r.outerRect));

  /// A metal lip with dark glass inside.
  void _bezel(Canvas canvas, Rect r) {
    final u = l.u, metal = trimOf(skin), lip = 3.5 * u;
    final outer = RRect.fromRectAndRadius(r, Radius.circular(9 * u));
    // The cabinet is cut a little wider than the frame.
    canvas.drawRRect(outer.inflate(1.5 * u), Paint()..color = mix(skin.shellShadow, _black, 0.5));
    canvas.drawRRect(
        outer.inflate(1.5 * u).shift(Offset(0, 1 * u)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 * u
          ..color = mix(skin.shell, _white, 0.32).withValues(alpha: 0.7));
    canvas.drawRRect(
        outer,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [mix(metal, _white, 0.6), metal, mix(metal, _black, 0.22), mix(metal, _white, 0.1), mix(metal, _black, 0.3)],
            stops: const [0, 0.2, 0.55, 0.8, 1],
          ).createShader(r));
    final glass = outer.deflate(lip);
    canvas.drawRRect(glass, Paint()..color = mix(skin.shellShadow, const Color(0xFF101114), 0.88));
    canvas.drawRRect(
        glass.deflate(0.6 * u),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 * u
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [_black.withValues(alpha: 0.8), _white.withValues(alpha: 0.14)],
          ).createShader(r));
  }

  void _deck(Canvas canvas, Rect r) {
    final u = l.u, metal = skin.wheel, plate = RRect.fromRectAndRadius(r, Radius.circular(8 * u));
    // Contact shadow: a plain ramp, not a blur.
    for (final (d, a) in const [(5.0, 0.12), (3.5, 0.16), (2.0, 0.24)]) {
      canvas.drawRRect(plate.inflate(0.5 * u).shift(Offset(d * u * 0.5, d * u)), Paint()..color = _black.withValues(alpha: a));
    }
    // Metal brushed sideways catches the light in broad upright bands.
    final hi = mix(metal, _white, 0.42), lo = mix(metal, _black, 0.13);
    canvas.drawRRect(
        plate,
        Paint()
          ..shader = LinearGradient(
            begin: const Alignment(-1, -0.5),
            end: const Alignment(1, 0.5),
            colors: [metal, hi, mix(metal, _white, 0.12), lo, metal, mix(metal, _white, 0.3), metal, lo],
            stops: const [0, 0.14, 0.3, 0.44, 0.6, 0.72, 0.86, 1],
          ).createShader(r));
    canvas.drawRRect(
        plate,
        Paint()
          ..shader = ImageShader(_brushed, TileMode.repeated, TileMode.repeated,
              Matrix4.diagonal3Values(math.max(1, u.roundToDouble()) / dpr, math.max(1, u.roundToDouble()) / dpr, 1).storage));
    canvas.drawRRect(
        plate,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_white.withValues(alpha: 0.10), _black.withValues(alpha: 0), _black.withValues(alpha: 0.09)],
            stops: const [0, 0.4, 1],
          ).createShader(r));
    canvas.drawRRect(plate.deflate(0.9 * u), edgePaint(r, mix(metal, _white, 0.8), mix(metal, _black, 0.42), 1.8 * u));

    final d = 13 * u;
    for (final (c, turn) in [
      (r.topLeft + Offset(d, d), 0.5),
      (r.topRight + Offset(-d, d), 2.2),
      (r.bottomLeft + Offset(d, -d), 1.1),
      (r.bottomRight + Offset(-d, -d), 2.8),
    ]) {
      _screw(canvas, c, 6.5 * u, turn);
    }

    final print = skin.wheelPrint, light = mix(metal, _white, 0.6).withValues(alpha: 0.6);
    _volumeMarks(canvas, print);
    final label = math.max(13.0, 15 * u);
    for (final (text, c) in [('Volume', l.volume), ('Scroll', l.tuning)]) {
      final y = math.min(c.dy + l.knob / 2 + label * 1.15, r.bottom - label * 0.8);
      engrave(canvas, text, Offset(c.dx, y), print, label, light: light);
    }
    // Two arrows, because this knob has no end to its turn.
    final ink = Paint()
      ..color = print
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8 * u;
    final radius = l.knob / 2 + 9 * u, box = Rect.fromCircle(center: l.tuning, radius: radius);
    for (final dir in const [1.0, -1.0]) {
      final from = -math.pi / 2 + dir * 0.22, sweep = dir * 0.62;
      canvas.drawArc(box, from, sweep, false, ink);
      final tip = l.tuning + Offset.fromDirection(from + sweep, radius);
      final along = Offset.fromDirection(from + sweep + dir * math.pi / 2);
      final out = Offset.fromDirection(from + sweep);
      canvas.drawPath(
          Path()
            ..moveTo(tip.dx + along.dx * 7 * u, tip.dy + along.dy * 7 * u)
            ..lineTo(tip.dx + out.dx * 4.5 * u, tip.dy + out.dy * 4.5 * u)
            ..lineTo(tip.dx - out.dx * 4.5 * u, tip.dy - out.dy * 4.5 * u)
            ..close(),
          Paint()..color = print);
    }
  }

  /// Where the volume knob can point: silent at half past seven, full at half past four.
  void _volumeMarks(Canvas canvas, Color print) {
    final u = l.u, r = l.knob / 2;
    for (var i = 0; i <= 20; i++) {
      final a = volumeAngle(i / 20), big = i.isEven;
      canvas.drawLine(
          l.volume + Offset.fromDirection(a, r + 5 * u),
          l.volume + Offset.fromDirection(a, r + (big ? 13 : 9) * u),
          Paint()
            ..color = print.withValues(alpha: big ? 1 : 0.7)
            ..strokeWidth = (big ? 2 : 1.3) * u);
    }
  }

  void _screw(Canvas canvas, Offset c, double r, double turn) {
    final metal = mix(trimOf(skin), const Color(0xFF9A9DA2), 0.25), box = Rect.fromCircle(center: c, radius: r);
    canvas.drawCircle(c, r * 1.18, edgePaint(box, mix(skin.wheel, _black, 0.5), mix(skin.wheel, _white, 0.6), r * 0.2));
    drawFans(canvas, c, r, [mix(metal, _black, 0.1), mix(metal, _white, 0.4), metal, mix(metal, _black, 0.25)]);
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(turn);
    final slot = Rect.fromCenter(center: Offset.zero, width: r * 1.7, height: r * 0.34);
    canvas.drawRect(slot, Paint()..color = mix(metal, _black, 0.72));
    canvas.restore();
  }

  @override
  bool shouldRepaint(FrontPainter o) => o.skin != skin || o.l != l || o.dpr != dpr;
}

/// Which way the volume knob points at [v], 0 to 1.
double volumeAngle(double v) => math.pi * (0.75 + 1.5 * v);
