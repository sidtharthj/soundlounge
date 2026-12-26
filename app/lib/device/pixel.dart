/// Things drawn dot by dot: icons, bars and the brush the cassette uses.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';

import 'skin.dart';

/// Draws on a coarse grid so shapes keep hard, stepped edges at any size.
class PixelBrush {
  PixelBrush(this.canvas, this.dot);
  final Canvas canvas;
  final double dot;
  final Paint _p = Paint()..isAntiAlias = false;

  void rect(num x, num y, num w, num h, Color c) =>
      canvas.drawRect(Rect.fromLTWH(x * dot, y * dot, w * dot, h * dot), _p..color = c);

  /// A box with [cut] stepped corners.
  void box(int x, int y, int w, int h, Color c, {int cut = 1}) {
    for (var i = 0; i < cut; i++) {
      rect(x + cut - i, y + i, w - 2 * (cut - i), 1, c);
      rect(x + cut - i, y + h - 1 - i, w - 2 * (cut - i), 1, c);
    }
    rect(x, y + cut, w, h - 2 * cut, c);
  }

  void disc(double cx, double cy, double r, Color c) {
    for (var y = (cy - r).floor(); y <= (cy + r).ceil(); y++) {
      final dy = y + 0.5 - cy;
      if (dy.abs() >= r) continue;
      final half = math.sqrt(r * r - dy * dy);
      final a = (cx - half).round(), b = (cx + half).round();
      if (b > a) rect(a, y, b - a, 1, c);
    }
  }

  /// Fills cells within [r] of the centre where [on] accepts the polar position.
  void polar(double cx, double cy, double r, Color c, bool Function(double angle, double radius) on) {
    for (var y = (cy - r).floor(); y <= (cy + r).ceil(); y++) {
      for (var x = (cx - r).floor(); x <= (cx + r).ceil(); x++) {
        final dx = x + 0.5 - cx, dy = y + 0.5 - cy;
        final d = math.sqrt(dx * dx + dy * dy);
        if (d <= r && on(math.atan2(dy, dx), d)) rect(x, y, 1, 1, c);
      }
    }
  }
}

/// Bitmap icons, one character per dot.
enum Glyph {
  chevron(['#....', '##...', '###..', '####.', '###..', '##...', '#....']),
  back(['....#', '...##', '..###', '.####', '..###', '...##', '....#']),
  rewind(['...##...##', '.####.####', '##########', '.####.####', '...##...##']),
  swap(['..#.......', '.########.', '..#....##.', '..........', '.##....#..', '.########.', '.......#..']),
  play(['##.....', '####...', '######.', '#######', '######.', '####...', '##.....']),
  pause(['##..##', '##..##', '##..##', '##..##', '##..##', '##..##', '##..##']),
  heart(['.##.##.', '#######', '#######', '#######', '.#####.', '..###..', '...#...']),
  heartOff(['.##.##.', '#..#..#', '#.....#', '#.....#', '.#...#.', '..#.#..', '...#...']),
  more(['##.##.##', '##.##.##']),
  down(['...#...', '...#...', '...#...', '#######', '.#####.', '..###..', '...#...', '', '#######']),
  check(['.......#', '......##', '#....##.', '##..##..', '.####...', '..##....']),
  plus(['...#...', '...#...', '...#...', '#######', '...#...', '...#...', '...#...']),
  search(['.####...', '#....#..', '#....#..', '#....#..', '#....#..', '.####...', '.....##.', '......##']),
  warn(['....#....', '...###...', '...#.#...', '..##.##..', '..##.##..', '.###.###.', '.#######.', '####.####', '#########']),
  shuffle(['......#..', '##..####.', '..##..#..', '...#.....', '..##..#..', '##..####.', '......#..']),
  loop(['..#......', '.#######.', '..#.....#', '#.....#..', '.#######.', '......#..']),
  moon(['..###..', '.##....', '##.....', '##.....', '##....#', '.#####.', '..###..']),
  tape(['##########', '#........#', '#.##..##.#', '#.##..##.#', '#........#', '#..####..#', '##########']),
  folder(['####.....', '#########', '#.......#', '#.......#', '#.......#', '#########']),
  speaker(['...#..#.', '..##...#', '####.#.#', '####.#.#', '####.#.#', '..##...#', '...#..#.']),
  move(['...#...', '..###..', '.#####.', '.......', '.#####.', '..###..', '...#...']),
  noSignal([
    '#...#....##',
    '.#.#.....##',
    '..#...##.##',
    '.#.#..##.##',
    '#...#.##.##',
    '......##.##',
    '...##.##.##',
    '##.##.##.##',
    '##.##.##.##',
  ]);

  const Glyph(this.rows);
  final List<String> rows;
  int get w => rows.fold(0, (m, r) => math.max(m, r.length));
  int get h => rows.length;
}

class PixelIcon extends StatelessWidget {
  const PixelIcon(this.glyph, {super.key, required this.color, this.dot = 2});
  final Glyph glyph;
  final Color color;
  final double dot;
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size(glyph.w * dot, glyph.h * dot), painter: _GlyphPainter(glyph, color, dot));
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.g, this.color, this.dot);
  final Glyph g;
  final Color color;
  final double dot;
  @override
  void paint(Canvas canvas, Size size) {
    final b = PixelBrush(canvas, dot);
    for (var y = 0; y < g.h; y++) {
      final row = g.rows[y];
      for (var x = 0; x < row.length;) {
        if (row[x] != '#') {
          x++;
          continue;
        }
        var e = x;
        while (e < row.length && row[e] == '#') {
          e++;
        }
        b.rect(x, y, e - x, 1, color);
        x = e;
      }
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter o) => o.g != g || o.color != color || o.dot != dot;
}

/// A bar made of blocks. Horizontal for progress, vertical for volume.
class StepBar extends StatelessWidget {
  const StepBar({
    super.key,
    required this.value,
    required this.on,
    required this.off,
    this.vertical = false,
    this.active = false,
    this.block = 4,
    this.gap = 2,
    this.onChanged,
    this.semanticLabel,
    this.semanticValue,
  });

  final double value;
  final Color on, off;
  final bool vertical;

  /// The wheel is driving this bar: taller, with a position marker.
  final bool active;
  final double block, gap;
  final ValueChanged<double>? onChanged;
  final String? semanticLabel, semanticValue;

  @override
  Widget build(BuildContext context) {
    final bar = RepaintBoundary(
      child: CustomPaint(
        painter: _StepPainter(value.clamp(0, 1), on, off, vertical, active, block, gap),
        size: Size.infinite,
      ),
    );
    return Semantics(
      label: semanticLabel,
      value: semanticValue,
      child: onChanged == null
          ? bar
          : LayoutBuilder(builder: (context, c) {
              void at(Offset p) =>
                  onChanged!((vertical ? 1 - p.dy / c.maxHeight : p.dx / c.maxWidth).clamp(0.0, 1.0));
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTapDown: (d) => at(d.localPosition),
                onHorizontalDragUpdate: vertical ? null : (d) => at(d.localPosition),
                onVerticalDragUpdate: vertical ? (d) => at(d.localPosition) : null,
                child: bar,
              );
            }),
    );
  }
}

class _StepPainter extends CustomPainter {
  _StepPainter(this.v, this.on, this.off, this.vertical, this.active, this.block, this.gap);
  final double v, block, gap;
  final Color on, off;
  final bool vertical, active;

  @override
  void paint(Canvas canvas, Size size) {
    final long = vertical ? size.height : size.width, wide = vertical ? size.width : size.height;
    final n = math.max(1, ((long + gap) / (block + gap)).floor());
    final step = (long + gap) / n;
    // Anything above zero lights the first block.
    final lit = v <= 0 ? 0 : math.max(1, (v * n).round());
    final p = Paint()..isAntiAlias = false;
    for (var i = 0; i < n; i++) {
      final isOn = i < lit;
      final head = active && i == lit - 1;
      final h = head
          ? wide
          : isOn
              ? (wide * (active ? 0.7 : 0.5)).roundToDouble()
              : math.min(4.0, wide);
      p.color = isOn ? on : off;
      final a = i * step, b = step - gap;
      canvas.drawRect(
        vertical ? Rect.fromLTWH((wide - h) / 2, long - a - b, h, b) : Rect.fromLTWH(a, (wide - h) / 2, b, h),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_StepPainter o) =>
      o.v != v || o.on != on || o.off != off || o.active != active || o.vertical != vertical;
}

/// Songs whose length is not known yet count as much as the others do on average.
List<Duration> evenedOut(List<Duration> songs) {
  final known = songs.where((d) => d > Duration.zero);
  if (known.length == songs.length) return songs;
  final usual = known.isEmpty ? const Duration(minutes: 3) : known.reduce((a, b) => a + b) ~/ known.length;
  return [for (final d in songs) d > Duration.zero ? d : usual];
}

/// Tape laid flat: each song is a block as long as its running time.
class TapeStrip extends StatelessWidget {
  const TapeStrip({super.key, required this.songs, this.playing = -1, this.head});
  final List<Duration> songs;
  final int playing;

  /// Playhead, 0..1 of the whole tape.
  final double? head;
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size(double.infinity, 12), painter: _StripPainter(this, SkinScope.of(context)));
}

class _StripPainter extends CustomPainter {
  _StripPainter(this.s, this.skin);
  final TapeStrip s;
  final Skin skin;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..isAntiAlias = false;
    canvas.drawRect(Rect.fromLTWH(0, size.height / 2 - 1, size.width, 2), p..color = skin.tones[1]);
    final songs = evenedOut(s.songs), whole = math.max(1, songs.fold(0, (n, d) => n + d.inMilliseconds));
    // So many songs that none could be told from the next are drawn as one.
    final one = songs.length * 4 > size.width;
    if (one) canvas.drawRect(Offset.zero & size, p..color = skin.tones[2]);
    Rect? now;
    var x = 0.0;
    for (final (i, d) in songs.indexed) {
      final w = size.width * d.inMilliseconds / whole;
      if (i == s.playing) now = Rect.fromLTWH(math.min(x, size.width - 3), 0, math.max(3, w - 2), size.height);
      if (!one) canvas.drawRect(Rect.fromLTWH(x, 0, math.max(2, w - 2), size.height), p..color = skin.tones[2]);
      x += w;
    }
    if (now != null) canvas.drawRect(now, p..color = skin.ink);
    if (s.head case final h?) {
      canvas.drawRect(
          Rect.fromLTWH((size.width * h).clamp(0, size.width - 3), -3, 3, size.height + 6), p..color = skin.accent);
    }
  }

  @override
  bool shouldRepaint(_StripPainter o) =>
      o.skin != skin ||
      o.s.playing != s.playing ||
      o.s.head != s.head ||
      !listEquals(o.s.songs, s.songs);
}
