/// The station display: what is playing, how far it is, and a tuning scale whose needle is the place in the song.
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../device/dithered_art.dart' show DotScale;
import '../device/dot_screen.dart';
import '../device/marquee.dart';
import '../device/pixel.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart' show BusyBlocks;
import '../screens/app.dart';
import '../screens/now_playing.dart' show ScreenButton, wayOut;
import 'stereo_layout.dart' show scaleHeight;

/// Follows [source], but only speaks up when [read] gives something new, so that a display is drawn
/// again when it would look different and not at every tick of the player.
class Derived<T> extends ValueNotifier<T> {
  Derived(this.source, this.read) : super(read()) {
    source.addListener(update);
  }
  final Listenable source;
  final T Function() read;
  void update() => value = read();
  @override
  void dispose() {
    source.removeListener(update);
    super.dispose();
  }
}

class StationDisplay extends StatefulWidget {
  const StationDisplay({super.key, required this.app, required this.scale});
  final App app;
  final double scale;
  @override
  State<StationDisplay> createState() => _StationDisplayState();
}

class _StationDisplayState extends State<StationDisplay> {
  App get app => widget.app;
  Player get _player => app.player;

  /// Where the needle is being dragged to.
  final ValueNotifier<Duration?> _target = ValueNotifier(null);
  late final _clocks = Listenable.merge([_player.position, _player.duration, _player.state, _target]);
  late final _place = Derived(_clocks, () => (_at.inSeconds, _length));

  /// Which song, or null when it cannot be played.
  Object? _song() {
    final s = _player.state.value;
    return s.current == null || s.status == PlayerStatus.failed ? null : (s.index, s.current!.id);
  }

  Object? _was;
  void _onState() {
    final now = _song();
    // A place in the last song means nothing in this one.
    if (now != _was) _target.value = null;
    _was = now;
  }

  @override
  void initState() {
    super.initState();
    _was = _song();
    _player.state.addListener(_onState);
  }

  Duration get _at => _target.value ?? _player.position.value;
  Duration get _length {
    final d = _player.duration.value;
    return d > Duration.zero ? d : _player.state.value.current?.duration ?? Duration.zero;
  }

  Future<void> _seek(Duration to) async {
    _target.value = to;
    await app.attempt(() => _player.seek(to));
    if (mounted && _target.value == to) _target.value = null;
  }

  @override
  void dispose() {
    _player.state.removeListener(_onState);
    _place.dispose();
    _target.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DotPanel(
        scale: widget.scale,
        child: ValueListenableBuilder(
          valueListenable: _player.state,
          builder: (context, s, _) => Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
            child: s.status == PlayerStatus.failed && s.current != null ? _failed(context, s) : _tuned(context, s),
          ),
        ),
      );

  Widget _tuned(BuildContext context, PlayerSnapshot s) {
    final skin = SkinScope.of(context), text = MediaQuery.textScalerOf(context), t = s.current;
    final on = s.status == PlayerStatus.playing || s.status == PlayerStatus.loading;
    final artist = readingText(skin.ink, size: 18);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Semantics(
              container: true,
              label: t == null ? null : '${on ? 'Playing' : 'Paused'}: ${t.title}, ${t.artist}',
              excludeSemantics: t != null,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Marquee(t?.title ?? 'Nothing playing',
                    style: pixelText(skin.ink, 34, weight: 600), run: s.status == PlayerStatus.playing),
                Row(children: [
                  if (t != null) ...[
                    if (s.status == PlayerStatus.loading)
                      const BusyBlocks(count: 4)
                    else
                      PixelIcon(on ? Glyph.play : Glyph.pause, color: on ? skin.accent : skin.ink),
                    const SizedBox(width: 12),
                  ],
                  Flexible(
                    child: Text(t?.artist ?? 'Pick a song below, or go straight to a page with the long row of keys.',
                        style: artist, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  if (t != null && s.sourceLabel != null) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: SizedBox(width: 2, height: 16, child: ColoredBox(color: skin.tones[2])),
                    ),
                    Flexible(
                      child: Text(s.sourceLabel!,
                          style: artist.copyWith(color: skin.soft), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ],
                ]),
              ]),
            ),
          ),
          const SizedBox(width: 18),
          _counter(skin, s),
        ]),
      ),
      const SizedBox(height: 8),
      SizedBox(
        height: scaleHeight(text),
        child: TuningScale(position: _clocks, at: () => _at, length: () => _length, drag: _target, song: _song, onSeek: _seek),
      ),
    ]);
  }

  /// The time as large as a frequency, and what is switched on.
  Widget _counter(Skin skin, PlayerSnapshot s) {
    final large = pixelText(skin.ink, 54, weight: 600, height: 0.86);
    final small = pixelText(skin.ink, 18, height: 1.1);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        if (s.current == null)
          Expanded(child: DeviceClock(style: large))
        else ...[
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.topRight,
              child: ValueListenableBuilder(
                valueListenable: _place,
                builder: (_, place, _) => Text(clock(Duration(seconds: place.$1)), style: large, semanticsLabel: 'Time ${clock(Duration(seconds: place.$1))}'),
              ),
            ),
          ),
          const SizedBox(height: 3),
          Row(mainAxisSize: MainAxisSize.min, children: [
            if (s.shuffle)
              _sign('Shuffle on', PixelIcon(Glyph.shuffle, color: skin.ink)),
            if (s.loop != LoopMode.off)
              _sign(
                s.loop == LoopMode.one ? 'Repeating this song' : 'Repeating all',
                Row(mainAxisSize: MainAxisSize.min, children: [
                  PixelIcon(Glyph.loop, color: skin.ink),
                  if (s.loop == LoopMode.one) Text(' 1', style: small),
                ]),
              ),
            ValueListenableBuilder(
              valueListenable: _player.sleepRemaining,
              builder: (_, left, _) => left == null
                  ? const SizedBox()
                  : _sign(
                      'Sleep timer, ${left.inMinutes + 1} minutes left',
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        PixelIcon(Glyph.moon, color: skin.ink),
                        Text(' ${left.inMinutes + 1}', style: small),
                      ])),
            ),
            _sign(
              'Volume ${(s.volume * 100).round()} percent',
              Row(mainAxisSize: MainAxisSize.min, children: [
                PixelIcon(Glyph.speaker, color: skin.ink),
                Text(' ${(s.volume * 100).round()}', style: small),
              ]),
            ),
          ]),
        ],
      ]),
    );
  }

  Widget _sign(String label, Widget child) => Semantics(
      label: label, excludeSemantics: true, child: Padding(padding: const EdgeInsets.only(left: 14), child: child));

  /// The reason takes the place of the scale, with the ways out beside it.
  Widget _failed(BuildContext context, PlayerSnapshot s) {
    final skin = SkinScope.of(context), out = wayOut(app, s);
    return Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Marquee(s.current!.title, style: pixelText(skin.ink, 34, weight: 600), run: false),
          const SizedBox(height: 6),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.only(top: 4, right: 14), child: PixelIcon(Glyph.warn, color: skin.ink)),
              Expanded(
                child: Text(s.failure?.message ?? 'This song could not be played.',
                    style: readingText(skin.ink, size: 18), maxLines: 3, overflow: TextOverflow.ellipsis),
              ),
            ]),
          ),
        ]),
      ),
      const SizedBox(width: 22),
      Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
        ScreenButton(out.label, filled: true, onTap: out.act),
        if (s.index + 1 < s.queue.length) ...[
          const SizedBox(height: 10),
          ScreenButton('Skip', onTap: () => app.attempt(_player.next)),
        ],
      ]),
    ]);
  }
}

/// Numbers, marks and a needle, as on a radio, but what it is tuned to is a place in the song.
class TuningScale extends StatefulWidget {
  const TuningScale({
    super.key,
    required this.position,
    required this.at,
    required this.length,
    required this.drag,
    required this.song,
    required this.onSeek,
  });
  final Listenable position;
  final Duration Function() at, length;
  final ValueNotifier<Duration?> drag;
  final Object? Function() song;
  final ValueChanged<Duration> onSeek;
  @override
  State<TuningScale> createState() => _TuningScaleState();
}

class _TuningScaleState extends State<TuningScale> {
  double _width = 1, _dots = 1;

  /// The needle moves from dot to dot of the display, so it is drawn only when it gets to the next one.
  late final _needle = Derived<double?>(widget.position, _x);
  late final _length = Derived(widget.position, () => widget.length());

  static const _pad = 6.0;

  double? _x() {
    final length = widget.length();
    if (length <= Duration.zero) return null;
    final part = (widget.at().inMilliseconds / length.inMilliseconds).clamp(0.0, 1.0);
    return ((_pad + part * (_width - 2 * _pad)) * _dots).roundToDouble() / _dots;
  }

  Duration _from(double x) =>
      widget.length() * ((x - _pad) / math.max(1, _width - 2 * _pad)).clamp(0.0, 1.0);

  /// The song the finger came down on. When it ends under the finger, the drag is over.
  Object? _dragged;

  void _aim(double x, {bool first = false}) {
    if (first) _dragged = widget.song();
    if (_dragged != widget.song()) return;
    if (widget.length() > Duration.zero) widget.drag.value = _from(x);
  }

  void _go([double? x]) {
    if (x != null) _aim(x, first: true);
    if (widget.drag.value case final to?) widget.onSeek(to);
  }

  /// A twentieth of the song, but at least five seconds.
  void _step(int way) {
    final length = widget.length(), to = widget.at() + (length ~/ 20 < const Duration(seconds: 5) ? const Duration(seconds: 5) : length ~/ 20) * way;
    if (length > Duration.zero) widget.onSeek(to < Duration.zero ? Duration.zero : (to > length ? length : to));
  }

  @override
  void dispose() {
    _needle.dispose();
    _length.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context), text = MediaQuery.textScalerOf(context);
    _dots = DotScale.of(context);
    return LayoutBuilder(builder: (context, box) {
      _width = box.maxWidth;
      // Not while the display is being laid out: whoever listens would ask to be drawn again.
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _needle.update() : null);
      return ValueListenableBuilder(
        valueListenable: _length,
        builder: (_, length, _) => _Slider(
          position: widget.position,
          at: widget.at,
          length: length,
          onStep: _step,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            dragStartBehavior: DragStartBehavior.down,
            onTapUp: (d) => _go(d.localPosition.dx),
            onHorizontalDragStart: (d) => _aim(d.localPosition.dx, first: true),
            onHorizontalDragUpdate: (d) => _aim(d.localPosition.dx),
            onHorizontalDragEnd: (_) => _go(),
            onHorizontalDragCancel: () => widget.drag.value = null,
            child: Stack(fit: StackFit.expand, children: [
              RepaintBoundary(child: CustomPaint(painter: _MarksPainter(skin, length, text, _pad))),
              RepaintBoundary(child: CustomPaint(painter: _NeedlePainter(skin, _needle, _pad, text.scale(16) * 1.15, _x))),
            ]),
          ),
        ),
      );
    });
  }
}

/// Only what a screen reader needs, brought up to date every five seconds.
class _Slider extends StatefulWidget {
  const _Slider({required this.position, required this.at, required this.length, required this.onStep, required this.child});
  final Listenable position;
  final Duration Function() at;
  final Duration length;
  final ValueChanged<int> onStep;
  final Widget child;
  @override
  State<_Slider> createState() => _SliderState();
}

class _SliderState extends State<_Slider> {
  late final _fives = Derived(widget.position, () => widget.at().inSeconds ~/ 5);
  @override
  void dispose() {
    _fives.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: _fives,
        builder: (_, _, child) {
          final on = widget.length > Duration.zero;
          final value = on ? '${clock(widget.at())} of ${clock(widget.length)}' : 'No song';
          return Semantics(
            container: true,
            slider: true,
            label: 'Place in the song',
            value: value,
            increasedValue: value,
            decreasedValue: value,
            onIncrease: on ? () => widget.onStep(1) : null,
            onDecrease: on ? () => widget.onStep(-1) : null,
            child: child,
          );
        },
        child: widget.child,
      );
}

/// How far apart the numbers are, how many marks lie between two of them, and what they count.
({Duration step, int parts, bool seconds}) scaleSteps(Duration length, double width, {double apart = 58}) {
  const choices = [(10, 5), (15, 3), (30, 3), (60, 6), (120, 4), (300, 5), (600, 5), (900, 3), (1800, 6), (3600, 6), (7200, 4), (18000, 5)];
  final fits = width / apart;
  // Songs of up to two minutes are counted in seconds.
  if (length <= const Duration(seconds: 120)) {
    for (final (s, parts) in choices.take(3)) {
      if (length.inSeconds / s <= fits) return (step: Duration(seconds: s), parts: parts, seconds: true);
    }
  }
  for (final (s, parts) in choices.skip(3)) {
    if (length.inSeconds / s <= fits) return (step: Duration(seconds: s), parts: parts, seconds: false);
  }
  return (step: length, parts: 4, seconds: false);
}

const _bar = 8.0;

class _MarksPainter extends CustomPainter {
  _MarksPainter(this.skin, this.length, this.text, this.pad);
  final Skin skin;
  final Duration length;
  final TextScaler text;
  final double pad;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..isAntiAlias = false;
    final foot = size.height - _bar - 2, long = foot - text.scale(16) * 1.15 - 1;
    final w = size.width - 2 * pad;
    if (length <= Duration.zero) {
      // Not tuned to anything: marks without numbers.
      for (var i = 0; i <= 80; i++) {
        final h = i % 10 == 0 ? long : (i % 5 == 0 ? long * 0.7 : long * 0.45);
        canvas.drawRect(Rect.fromLTWH((pad + w * i / 80).roundToDouble(), foot - h, 2, h), p..color = skin.tones[1]);
      }
      return;
    }
    TextPainter print(String s) => TextPainter(
          text: TextSpan(text: s, style: pixelText(skin.ink, 16, height: 1.15)),
          textDirection: TextDirection.ltr,
          textScaler: text,
        )..layout();
    final (:step, :parts, :seconds) = scaleSteps(length, w, apart: text.scale(56));
    final unit = print(seconds ? 'sec' : 'min');
    final small = step ~/ parts;
    final n = length.inMilliseconds ~/ math.max(1, small.inMilliseconds);
    final dense = w / math.max(1, n) < 7;
    var end = 0.0;
    for (var i = 0; i <= n; i++) {
      final major = i % parts == 0;
      if (dense && !major) continue;
      final x = (pad + w * (small * i).inMilliseconds / length.inMilliseconds).roundToDouble();
      final h = major ? long : long * (parts.isEven && i % parts == parts ~/ 2 ? 0.7 : 0.45);
      canvas.drawRect(Rect.fromLTWH(x - 1, foot - h, 2, h), p..color = major ? skin.ink : skin.tones[2]);
      if (!major) continue;
      final at = small * i;
      final label = print('${seconds ? at.inSeconds : at.inMinutes}');
      final left = (x - label.width / 2).clamp(0.0, math.max(0.0, size.width - label.width)).roundToDouble();
      label.paint(canvas, Offset(left, 0));
      end = left + label.width;
      label.dispose();
    }
    // The numbers come first; the clock above says what they are.
    if (end < size.width - unit.width - 8) unit.paint(canvas, Offset(size.width - unit.width, 0));
    unit.dispose();
  }

  @override
  bool shouldRepaint(_MarksPainter o) => o.skin != skin || o.length != length || o.text != text;
}

class _NeedlePainter extends CustomPainter {
  _NeedlePainter(this.skin, Listenable needle, this.pad, this.numbers, this.x) : super(repaint: needle);
  final Skin skin;
  final double pad;

  /// Asked while painting, because the width may have changed since.
  final double? Function() x;

  /// Height of the numbers. The needle stays below them, so it never hides the one it stands on.
  final double numbers;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..isAntiAlias = false, top = size.height - _bar;
    canvas.drawRect(Rect.fromLTRB(pad, top + 3, size.width - pad, top + 5), p..color = skin.tones[1]);
    final x = this.x();
    if (x == null) return;
    canvas.drawRect(Rect.fromLTRB(pad, top, x, size.height), p..color = skin.ink);
    // Blank on both sides, so that it is never lost among the marks.
    canvas.drawRect(Rect.fromLTRB(x - 5, numbers, x + 5, size.height), p..color = skin.bg);
    canvas.drawRect(Rect.fromLTRB(x - 2, numbers, x + 2, size.height), p..color = skin.accent);
    canvas.drawRect(Rect.fromLTRB(x - 5, numbers, x + 5, numbers + 4), p);
  }

  @override
  bool shouldRepaint(_NeedlePainter o) => o.skin != skin;
}
