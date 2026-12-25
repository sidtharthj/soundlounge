/// The deck as it is drawn: a well behind glass, and the cassette going in, turning and winding.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import '../device/cassette.dart';
import '../device/device_nav.dart' show StepCurve;
import '../device/pixel.dart';
import '../device/skin.dart';
import 'app.dart';
import 'deck.dart';

/// Follows the deck's moves and rebuilds as they go on. [t] is null while the tape just plays or stands still.
class DeckMoves extends StatefulWidget {
  const DeckMoves({super.key, required this.app, required this.builder});
  final App app;
  final Widget Function(BuildContext context, DeckMotion? motion, double t) builder;
  @override
  State<DeckMoves> createState() => _DeckMovesState();
}

class _DeckMovesState extends State<DeckMoves> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this);
  DeckMotion? _now;

  @override
  void initState() {
    super.initState();
    widget.app.deck.motion.addListener(_onMotion);
    _onMotion();
  }

  void _onMotion() {
    final m = widget.app.deck.motion.value;
    if (m == _now) return;
    _now = m;
    if (m == null) {
      _c.stop();
    } else {
      _c
        ..duration = m.length
        ..forward(from: 0);
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.app.deck.motion.removeListener(_onMotion);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      AnimatedBuilder(animation: _c, builder: (context, _) => widget.builder(context, _now, _now == null ? 0 : _c.value));
}

double _part(double t, double from, double to) => ((t - from) / (to - from)).clamp(0, 1);
const _steps = StepCurve(9);

/// A cassette outside the deck that goes along with what the deck does to it.
class LoadedCassette extends StatelessWidget {
  const LoadedCassette({super.key, required this.app, required this.tape, required this.side, required this.width, required this.wound});
  final App app;
  final Mixtape tape;
  final TapeSide side;
  final double width, wound;

  @override
  Widget build(BuildContext context) => DeckMoves(
        app: app,
        builder: (context, m, t) {
          final mine = m != null && m.tape.id == tape.id && m.side == side ? m : null;
          final s = app.player.state.value, on = playingTape(app.library, s);
          final playing = mine == null && s.status == PlayerStatus.playing && on?.tape.id == tape.id && on?.side == side;
          final turning = mine?.move == DeckMove.turn, back = turning && t < 0.5;
          final cassette = Cassette(
            title: tape.title,
            label: tapeLabel(tape.labelColor),
            side: sideName(back ? otherSide(side) : side),
            minutes: tape.minutes,
            width: width,
            wound: switch (mine?.move) { null => wound, DeckMove.rewind => mine!.from * (1 - t), _ => back ? mine!.from : 0 },
            turning: playing || mine?.move == DeckMove.rewind,
            rewinding: mine?.move == DeckMove.rewind,
          );
          return Transform.scale(
              scaleX: turning ? math.max(0.04, math.cos(_steps.transform(_part(t, 0.1, 0.9)) * math.pi).abs()) : 1, child: cassette);
        },
      );
}

/// The deck with the tape that is in it.
class DeckView extends StatelessWidget {
  const DeckView({super.key, required this.app, required this.size});
  final App app;
  final Size size;

  static const _w = 112, _h = 72;
  static double _dot(Size s) => math.max(1, (math.min(s.width / _w, s.height / _h) * 4).floor() / 4);

  /// What it takes of [room]. In quarters of a dot, which a reduced device still draws evenly.
  static Size sizeFor(Size room) => Size(_dot(room) * _w, _dot(room) * _h);

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context), dot = _dot(size);
    return SizedBox(
      width: dot * _w,
      height: dot * _h,
      child: ListenableBuilder(
        listenable: Listenable.merge([app.player.state, app.library]),
        builder: (context, _) => DeckMoves(
          app: app,
          builder: (context, m, t) {
            final on = app.deck.loaded, playing = m == null && app.player.state.value.status == PlayerStatus.playing;
            // How far the cassette is above its place, and how far the door is shut. The sounds match these moments.
            final (up, door, run) = switch (m?.move) {
              DeckMove.load => (1 - _steps.transform(_part(t, 0.04, 0.46)), _part(t, 0.5, 0.66), t > 0.8),
              DeckMove.turn => (
                  t < 0.36 ? _steps.transform(_part(t, 0.05, 0.32)) : 1 - _steps.transform(_part(t, 0.4, 0.68)),
                  t < 0.36 ? 1 - _part(t, 0, 0.05) : _part(t, 0.7, 0.8),
                  t > 0.86
                ),
              _ => (0.0, 1.0, playing || m != null),
            };
            final back = m?.move == DeckMove.turn && t < 0.36, rewinding = m?.move == DeckMove.rewind;
            return Stack(children: [
              Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: _WellPainter(skin, dot)))),
              if (on != null)
                Positioned(
                  left: dot * 9,
                  top: dot * 6,
                  width: dot * 94,
                  height: dot * 58,
                  child: ClipRect(
                    child: Stack(children: [
                      Positioned(
                        left: dot,
                        top: dot + (-up * 60).roundToDouble() * dot,
                        child: ListenableBuilder(
                          listenable: app.player.position,
                          builder: (_, _) => Cassette(
                            title: on.tape.title,
                            label: tapeLabel(on.tape.labelColor),
                            side: sideName(back ? otherSide(on.side) : on.side),
                            minutes: on.tape.minutes,
                            width: dot * Cassette.wide,
                            // In steps the eye can follow, not at every tick of the player.
                            wound: m == null
                                ? (app.deck.wound * 400).round() / 400
                                : (rewinding ? m.from * (1 - t) : (back ? m.from : 0)),
                            turning: run,
                            rewinding: rewinding,
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _DoorPainter(skin, dot, door, run)))),
            ]);
          },
        ),
      ),
    );
  }
}

/// The front plate, the dark well, and the spindles the reels go on.
class _WellPainter extends CustomPainter {
  _WellPainter(this.skin, this.dot);
  final Skin skin;
  final double dot;

  @override
  void paint(Canvas canvas, Size size) {
    final b = PixelBrush(canvas, dot);
    const well = Color(0xFF15171A), rail = Color(0xFF2B2F34), metal = Color(0xFFB9BDC2);
    b.box(0, 0, 112, 72, skin.ink, cut: 3);
    b.box(1, 1, 110, 70, skin.tones[1], cut: 3);
    b.box(7, 4, 98, 62, skin.ink, cut: 2);
    b.box(8, 5, 96, 60, well, cut: 2);
    for (final x in const [9, 101]) {
      b.rect(x, 7, 2, 56, rail);
    }
    b.rect(30, 60, 52, 3, rail);
    for (final x in const [41.5, 70.5]) {
      b.disc(x, 34.5, 5, rail);
      b.disc(x, 34.5, 3.4, metal);
      b.disc(x, 34.5, 1.5, well);
    }
  }

  @override
  bool shouldRepaint(_WellPainter o) => o.skin != skin || o.dot != dot;
}

/// The glass, [shut] from 0 to 1, and the lamp below it.
class _DoorPainter extends CustomPainter {
  _DoorPainter(this.skin, this.dot, this.shut, this.lit);
  final Skin skin;
  final double dot, shut;
  final bool lit;

  @override
  void paint(Canvas canvas, Size size) {
    final b = PixelBrush(canvas, dot);
    b.rect(52, 68, 8, 2, lit ? skin.accent : skin.tones[2]);
    if (shut <= 0) return;
    // It comes up from its hinge at the bottom.
    final h = (60 * shut).round(), top = 65 - h;
    const shine = Color(0x1CFFFFFF);
    for (var y = top; y < 65; y++) {
      final x = 84 - (y - 5) ~/ 2;
      b
        ..rect(x, y, 9, 1, shine)
        ..rect(x + 12, y, 3, 1, shine);
    }
    if (shut < 1) b.rect(8, top, 96, 2, const Color(0x88FFFFFF));
  }

  @override
  bool shouldRepaint(_DoorPainter o) => o.skin != skin || o.dot != dot || o.shut != shut || o.lit != lit;
}

/// The deck on the stereo's main display: the tape, its side laid flat, and where it is.
class TapePanel extends StatelessWidget {
  const TapePanel({super.key, required this.app});
  final App app;

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context), line = pixelText(skin.ink, 18);
    final low = MediaQuery.textScalerOf(context).scale(18) * 1.15;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: LayoutBuilder(
        builder: (_, box) => ListenableBuilder(
          listenable: Listenable.merge([app.player.state, app.deck.motion, app.library]),
          builder: (_, _) {
            final on = app.deck.loaded;
            if (on == null) return const SizedBox();
            final songs = on.tape.side(on.side), below = 14 + 12 + 10 + low;
            final deck = DeckView.sizeFor(Size(box.maxWidth, box.maxHeight - below));
            final now = app.deck.motion.value == null ? songs.indexOf(app.player.state.value.current!) : -1;
            return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.center, children: [
              DeckView(app: app, size: deck),
              if (box.maxHeight >= deck.height + below)
                SizedBox(
                  width: deck.width,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const SizedBox(height: 14),
                    TapeProgress(app: app, songs: songs, tape: on.tape, playing: now),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: low,
                      child: Text(deckLine(app), style: line, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
                    ),
                  ]),
                ),
            ]);
          },
        ),
      ),
    );
  }
}

/// The side laid flat, with the place it is at.
class TapeProgress extends StatelessWidget {
  const TapeProgress({super.key, required this.app, required this.songs, required this.tape, required this.playing});
  final App app;
  final List<Track> songs;
  final Mixtape tape;
  final int playing;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app.player.position,
        builder: (_, _) => TapeStrip(
          songs: [for (final t in songs) t.duration],
          total: tape.sideLength,
          playing: playing,
          head: app.deck.motion.value == null ? app.deck.wound : 0,
        ),
      );
}

/// What the deck is doing, in a few words.
String deckLine(App app) {
  final on = app.deck.loaded;
  if (on == null) return '';
  final side = 'ide ${sideName(on.side)}', s = app.player.state.value, songs = on.tape.side(on.side);
  return switch (app.deck.motion.value?.move) {
    DeckMove.load => 'Putting in s$side',
    DeckMove.turn => 'Turning over to s$side',
    DeckMove.rewind => 'Rewinding s$side',
    null when s.ended => 'S$side has ended',
    null => 'S$side, song ${songs.indexOf(s.current!) + 1} of ${songs.length}',
  };
}

/// What can be done with the tape in the deck; empty when there is none.
List<WheelRowData> deckActions(App app) {
  final on = app.deck.loaded;
  if (on == null) return const [];
  final other = otherSide(on.side);
  final swap = (
    label: 'Swap to side ${sideName(other)}',
    glyph: Glyph.swap,
    detail: on.tape.side(other).isEmpty ? 'Blank' : null,
    act: app.deck.swap,
  );
  final rewind = (label: 'Rewind side ${sideName(on.side)}', glyph: Glyph.rewind, detail: null, act: app.deck.rewind);
  return app.deck.ended ? [rewind, swap] : [swap, rewind];
}

typedef WheelRowData = ({String label, Glyph glyph, String? detail, VoidCallback act});
