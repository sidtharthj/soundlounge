/// Where the parts of the stereo go. No widgets, so tests can check it at any size.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../youtube/stage_layout.dart' show stageFrame, stageMin;

/// The smallest window that can hold a stereo. In anything smaller the pocket player is the better tool,
/// and a window that is still growing passes through such sizes.
bool stereoFits(Size s) => s.width >= 700 && s.height >= 540 && s.width * s.height >= 700 * 640;

/// What the station display needs in height, in its own units.
double stationHeight(TextScaler text) =>
    (20 + text.scale(34) * 1.15 + text.scale(18) * 1.3 + 8 + scaleHeight(text)).ceilToDouble();

/// The tuning scale: its numbers, its marks and the bar underneath. Never less than a finger needs.
double scaleHeight(TextScaler text) => math.max(54, text.scale(16) * 1.15 + 36);

@immutable
class StereoLayout {
  const StereoLayout._({
    required this.size,
    required this.grow,
    required this.u,
    required this.lip,
    required this.rim,
    required this.station,
    required this.main,
    required this.picture,
    required this.next,
    required this.bezels,
    required this.grilles,
    required this.deck,
    required this.keys,
    required this.presetRows,
    required this.knob,
    required this.volume,
    required this.tuning,
    required this.stationScale,
    required this.mainScale,
    required this.nextScale,
  });

  final Size size;

  /// How much larger than normal the user wants text.
  final double grow;

  /// One unit of the front: 1 where it is 1536 by 864.
  final double u;

  /// Height of the strip above the displays, and width of the dark rim around each.
  final double lip, rim;

  /// The four displays. [picture] is what lies inside the rim; YouTube's own picture is [stageFrame] smaller.
  final Rect station, main, picture, next;

  /// The dark frames the displays sit in.
  final List<Rect> bezels;
  final List<Rect> grilles;
  final Rect deck;

  /// The part of the deck between the knobs.
  final Rect keys;
  final int presetRows;

  /// Diameter of a knob, and the centres of the two.
  final double knob;
  final Offset volume, tuning;
  final double stationScale, mainScale, nextScale;

  factory StereoLayout(Size size, TextScaler text, {int presets = 9}) => size.height > size.width * 1.15
      ? StereoLayout._tall(size, text, presets)
      : StereoLayout._wide(size, text, presets);

  /// Height and width of the frame around the picture. As wide as [w] allows, but the height comes first:
  /// YouTube asks for 200, and a film shape has no black bars.
  static Size _picture(double w, double rim, double most) {
    final edge = 2 * (rim + stageFrame);
    var width = math.min(w * 0.249, math.max(w * 0.235, stageMin * 16 / 9 + 1 + edge));
    var inner = (width - edge) * 9 / 16;
    if (inner > most) (width, inner) = (most * 16 / 9 + edge, most);
    // On the smallest windows YouTube's 200 is more than a quarter of the width.
    return Size(math.max(stageMin + edge, width.floorToDouble()).ceilToDouble(), math.max(stageMin, inner).ceilToDouble() + edge);
  }

  factory StereoLayout._wide(Size s, TextScaler text, int presets) {
    final w = s.width, h = s.height, grow = text.scale(20) / 20;
    final u = math.min(w / 1536, h / 864).clamp(0.72, 20.0);
    final m = 18 * u, gap = 14 * u, rim = math.max(8.0, 10 * u);
    final lip = math.max(34.0, 38 * u);
    final deckH = math.max(192 * u, 132.0), deck = Rect.fromLTRB(m, h - m * 0.8 - deckH, w - m, h - m * 0.8);
    final top = lip, bottom = deck.top - gap;

    final pic = _picture(w, rim, (bottom - top) * 0.46);
    // The wider the screen, the larger the loudspeakers.
    final cheek = (w < 1200 ? 46 * u : 84 * u) + math.max(0, w - h * 1.9) * 0.24;
    final left = m + cheek + gap, right = w - left;
    final column = Rect.fromLTRB(right - pic.width, top, right, bottom);
    final dial = Rect.fromLTRB(left, top, column.left - gap, bottom);

    final stationScale = math.max(u, 0.8);
    final stationH = stationHeight(text) * stationScale;
    final stationBezel = Rect.fromLTWH(dial.left, dial.top, dial.width, stationH + 2 * rim);
    final mainBezel = Rect.fromLTRB(dial.left, stationBezel.bottom + (h < 700 ? gap * 0.5 : gap), dial.right, dial.bottom);
    // The picture and the next songs share one screen.
    final glass = column.deflate(rim), split = glass.top + pic.height - 2 * rim;

    final knob = deckH * 0.71, side = math.max(knob * 1.5, (deck.width - 1120 * u) / 2);
    final cy = deck.top + deckH * 0.475;
    return StereoLayout._(
      size: s,
      grow: grow,
      u: u,
      lip: lip,
      rim: rim,
      station: stationBezel.deflate(rim),
      main: mainBezel.deflate(rim),
      picture: Rect.fromLTRB(glass.left, glass.top, glass.right, split),
      next: Rect.fromLTRB(glass.left, split, glass.right, glass.bottom),
      bezels: [stationBezel, mainBezel, column],
      grilles: [
        Rect.fromLTRB(m, top, m + cheek, bottom),
        Rect.fromLTRB(w - m - cheek, top, w - m, bottom),
      ],
      deck: deck,
      keys: Rect.fromLTRB(deck.left + side, deck.top + 16 * u, deck.right - side, deck.bottom - 16 * u),
      presetRows: 1,
      knob: knob,
      volume: Offset(deck.left + side / 2, cy),
      tuning: Offset(deck.right - side / 2, cy),
      stationScale: stationScale,
      mainScale: math.max(1, u * 1.16),
      nextScale: math.max(0.94, u),
    );
  }

  factory StereoLayout._tall(Size s, TextScaler text, int presets) {
    final w = s.width, h = s.height, grow = text.scale(20) / 20;
    final u = math.min(w / 1000, h / 1600).clamp(0.72, 20.0);
    final m = 18 * u, gap = 14 * u, rim = math.max(8.0, 10 * u);
    final lip = math.max(34.0, 38 * u);
    final pic = _picture(w, rim, h * 0.2);
    final picBezel = Rect.fromLTWH(w - m - pic.width, lip, pic.width, pic.height);
    final stationBezel = Rect.fromLTRB(m, lip, picBezel.left - gap, picBezel.bottom);
    final station = stationBezel.deflate(rim);
    final stationScale = math.min(station.height / stationHeight(text), station.width / 430);

    final deckH = math.max(292 * u, 232.0);
    final below = h - m - stationBezel.bottom - deckH - 2 * gap;
    // What the lists do not need belongs to the loudspeaker, unless there is too little to be worth one.
    final speaker = below * 0.26 > 110 * u && below > 700 ? below * 0.26 : 0.0;
    final lists = below - (speaker > 0 ? speaker + gap : 0) - gap;
    final mainBezel = Rect.fromLTWH(m, stationBezel.bottom + gap, w - 2 * m, lists * 0.66);
    final nextBezel = Rect.fromLTWH(m, mainBezel.bottom + gap, w - 2 * m, lists * 0.34);
    final deck = Rect.fromLTWH(m, nextBezel.bottom + gap, w - 2 * m, deckH);

    final knob = math.min(deckH * 0.58, w * 0.17), side = knob * 1.36;
    final cy = deck.top + deckH * 0.48;
    return StereoLayout._(
      size: s,
      grow: grow,
      u: u,
      lip: lip,
      rim: rim,
      station: station,
      main: mainBezel.deflate(rim),
      picture: picBezel.deflate(rim),
      next: nextBezel.deflate(rim),
      bezels: [stationBezel, mainBezel, picBezel, nextBezel],
      grilles: [if (speaker > 0) Rect.fromLTRB(m, deck.bottom + gap, w - m, h - m)],
      deck: deck,
      keys: Rect.fromLTRB(deck.left + side, deck.top + 18 * u, deck.right - side, deck.bottom - 18 * u),
      presetRows: 2,
      knob: knob,
      volume: Offset(deck.left + side / 2, cy),
      tuning: Offset(deck.right - side / 2, cy),
      stationScale: stationScale,
      mainScale: math.max(1, u * 1.16),
      nextScale: math.max(1, u * 1.05),
    );
  }

  bool get tall => presetRows > 1;

  /// Whether the next songs are right below the picture, behind the same glass.
  bool get joined => (next.top - picture.bottom).abs() < 0.01 && (next.left - picture.left).abs() < 0.01;

  @override
  bool operator ==(Object other) => other is StereoLayout && other.size == size && other.grow == grow;
  @override
  int get hashCode => Object.hash(size, grow);
}
