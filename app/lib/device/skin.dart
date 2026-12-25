/// Colours and type for the device. Everything on the dot screen is drawn with the four [Skin.tones].
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

Color mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

class Skin {
  Skin(this.name, this.shell, this.shellShadow, this.wheel, this.accent, this.bg, this.ink)
      : tones = [bg, mix(bg, ink, 0.33), mix(bg, ink, 0.66), ink];

  final String name;
  final Color shell, shellShadow, wheel, accent, bg, ink;

  /// Screen palette: 0, 33, 66 and 100% ink.
  final List<Color> tones;

  /// Secondary text. Falls back to full ink where 66% would be hard to read.
  late final Color soft = contrast(tones[2], bg) >= 4.5 ? tones[2] : ink;

  /// Light print on dark glass, for a display that has to stand out from the others.
  late final Skin dark =
      bg.computeLuminance() > ink.computeLuminance() ? Skin(name, shell, shellShadow, wheel, accent, ink, bg) : this;

  /// Print on the shell and on the wheel, whichever of the two reads better.
  static const _light = Color(0xFFF4F2EC), _dark = Color(0xFF23262B);
  late final Color shellPrint = _printOn(shell, shellShadow);
  late final Color wheelPrint = contrast(_dark, wheel) >= contrast(_light, wheel) ? _dark : _light;

  static Color _printOn(Color a, Color b) {
    double worst(Color c) => math.min(contrast(c, a), contrast(c, b));
    return worst(_light) >= worst(_dark) ? _light : _dark;
  }

  static final List<Skin> all = [
    Skin('Field blue', const Color(0xFF3D5A94), const Color(0xFF2A4172), const Color(0xFFC9CDD3),
        const Color(0xFFF0672A), const Color(0xFFD9DECB), const Color(0xFF1E2A25)),
    Skin('Putty', const Color(0xFFCFC8B8), const Color(0xFFA9A18F), const Color(0xFFEFECE4),
        const Color(0xFFC23B2E), const Color(0xFFD6DCC8), const Color(0xFF23291F)),
    Skin('Tomato', const Color(0xFFC8412F), const Color(0xFF962C1F), const Color(0xFFE6DED0),
        const Color(0xFFF2B632), const Color(0xFFE3DDC8), const Color(0xFF2B1E1A)),
    Skin('Night', const Color(0xFF2A2D33), const Color(0xFF1B1D22), const Color(0xFF4A4E57),
        const Color(0xFFE8794A), const Color(0xFF20261F), const Color(0xFFC5D3AE)),
    // New ones go last: the library remembers the place in this list.
    Skin('Tuxedo', const Color(0xFF1A1B1E), const Color(0xFF0C0D0F), const Color(0xFF34373C),
        const Color(0xFFC9CED5), const Color(0xFF14171A), const Color(0xFFD9DEE3)),
    Skin('Sailor', const Color(0xFF1F5DB8), const Color(0xFF153F82), const Color(0xFFF2F4F7),
        const Color(0xFFFFFFFF), const Color(0xFF123056), const Color(0xFFF1F6FC)),
  ];

  static Skin at(int i) => all[i.clamp(0, all.length - 1)];
}

/// Paper colours for tape labels. [Mixtape.labelColor] is an index into this list.
const List<(String, Color)> tapeLabels = [
  ('Tomato', Color(0xFFD5563F)),
  ('Marigold', Color(0xFFE0A63A)),
  ('Moss', Color(0xFF7E9A52)),
  ('Sky', Color(0xFF6C9DBB)),
  ('Plum', Color(0xFF94709A)),
  ('Chalk', Color(0xFFD8D3C4)),
];

Color tapeLabel(int i) => tapeLabels[i.clamp(0, tapeLabels.length - 1)].$2;

class SkinScope extends InheritedWidget {
  const SkinScope({super.key, required this.skin, required super.child});
  final Skin skin;
  static Skin of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<SkinScope>()!.skin;
  @override
  bool updateShouldNotify(SkinScope old) => old.skin != skin;
}

/// System faces tried, in order, for scripts the bundled faces do not cover.
const _fallback = [
  'Atkinson Hyperlegible',
  'Segoe UI',
  'Yu Gothic UI',
  'Malgun Gothic',
  'Microsoft YaHei UI',
  'Nirmala UI',
  'Hiragino Sans',
  'Noto Sans CJK JP',
  'Noto Sans',
];

/// Pixel face: menus, headings, numbers.
TextStyle pixelText(Color color, double size, {double weight = 500, double? height}) => TextStyle(
      // Our own digits come first: in Pixelify Sans a 5 reads as an S.
      fontFamily: 'Pocket Digits',
      fontFamilyFallback: const ['Pixelify Sans', ..._fallback],
      fontVariations: [FontVariation('wght', weight)],
      // The joined fi and fl of this face are hard to read.
      fontFeatures: const [FontFeature.disable('liga')],
      fontSize: size,
      height: height ?? 1.15,
      color: color,
      decoration: TextDecoration.none,
      letterSpacing: 0,
    );

/// Reading face: artists, notes, help, errors. Never below 14.
TextStyle readingText(Color color, {double size = 15, bool bold = false, double height = 1.3}) => TextStyle(
      fontFamily: 'Atkinson Hyperlegible',
      fontFamilyFallback: _fallback.sublist(1),
      fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
      fontSize: size,
      height: height,
      color: color,
      decoration: TextDecoration.none,
      letterSpacing: 0,
    );

/// Printed on keys, knobs and the wheel. Its letters sit close by nature, so they are set apart: run together they are
/// hard to read with poor eyesight.
TextStyle printedText(Color color, {required double size, double height = 1}) => TextStyle(
      fontFamily: 'Righteous',
      fontFamilyFallback: _fallback,
      fontSize: size,
      height: height,
      color: color,
      decoration: TextDecoration.none,
      letterSpacing: size * 0.07,
    );

/// 3:07, or 1:02:09 for long recordings.
String clock(Duration d) {
  final s = math.max(0, d.inSeconds);
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = (s % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec' : '$m:$sec';
}
