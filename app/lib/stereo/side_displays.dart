/// The display on the right: the picture, and below it what comes next. Two parts behind one glass.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../device/cassette.dart';
import '../device/dithered_art.dart';
import '../device/dot_screen.dart';
import '../device/pixel.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import '../screens/app.dart';
import '../screens/deck_view.dart' show LoadedCassette;
import '../screens/now_playing.dart' show openQueue;
import '../screens/queue.dart';
import 'station.dart' show Derived;

/// The cassette of a playing tape, or the cover. YouTube's own picture lies over this while there is one.
class PictureDisplay extends StatelessWidget {
  const PictureDisplay({super.key, required this.app, this.joined = true});
  final App app;

  /// Whether the next songs go on below it.
  final bool joined;

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    return DotPanel(
      scale: 1,
      bottom: !joined,
      child: ListenableBuilder(
        listenable: Listenable.merge([app.player.state, app.library, app.deck.motion, app.nav]),
        builder: (context, _) {
          final s = app.player.state.value, t = s.current;
          return LayoutBuilder(builder: (context, box) {
            final w = box.maxWidth, h = box.maxHeight;
            final on = app.deck.loaded;
            if (t == null && on == null) return Center(child: PixelIcon(Glyph.tape, color: skin.tones[1], dot: (h / 16).floorToDouble()));
            // On Now playing the deck itself is on the main display, and the song's cover can be here.
            if (on != null && (t == null || app.nav.top.name != 'now')) {
              final wide = Cassette.widthFor(math.min(w - 12, (h - 12) * 92 / 56));
              return Center(
                child: _Wound(
                  app: app,
                  part: () => app.deck.wound,
                  builder: (wound) => LoadedCassette(app: app, tape: on.tape, side: on.side, width: wide, wound: wound),
                ),
              );
            }
            return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              DitheredArt(track: t!, size: math.min(w, h), store: app.art, pixels: app.library.setting('pixelArt', true)),
              if (w - h > 60) Expanded(child: Center(child: _number(skin, s))),
            ]);
          });
        },
      ),
    );
  }

  /// The place in the queue, set large like a disc player's track number.
  Widget _number(Skin skin, PlayerSnapshot s) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(children: [
            Text('${s.index + 1}'.padLeft(2, '0'),
                textScaler: TextScaler.noScaling, style: pixelText(skin.ink, 64, weight: 600, height: 0.95)),
            Text('of ${s.queue.length}', textScaler: TextScaler.noScaling, style: pixelText(skin.ink, 22)),
          ]),
        ),
      );
}

/// Winds the tape on in steps small enough for the eye, instead of at every tick of the player.
class _Wound extends StatefulWidget {
  const _Wound({required this.app, required this.part, required this.builder});
  final App app;
  final double Function() part;
  final Widget Function(double wound) builder;
  @override
  State<_Wound> createState() => _WoundState();
}

class _WoundState extends State<_Wound> {
  late final _at = Derived(widget.app.player.position, () => (widget.part() * 400).round());
  @override
  void didUpdateWidget(_Wound old) {
    super.didUpdateWidget(old);
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _at.update() : null);
  }

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder(valueListenable: _at, builder: (_, at, _) => widget.builder((at / 400).clamp(0.0, 1.0)));
}

class UpNextDisplay extends StatelessWidget {
  const UpNextDisplay({super.key, required this.app, required this.scale, this.joined = true});

  /// Whether it goes on below the picture.
  final bool joined;
  final App app;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context), text = MediaQuery.textScalerOf(context);
    final strip = StatusStrip.heightFor(text);
    final row = math.max(48.0, text.scale(19) * 1.15 + text.scale(14.5) * 1.25 + 10).roundToDouble();
    return DotPanel(
      scale: scale,
      top: !joined,
      child: ListenableBuilder(
        listenable: Listenable.merge([app.player.state, app.library]),
        builder: (context, _) {
          final s = app.player.state.value, first = s.index + 1, left = s.queue.length - first;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _heading(skin, s, math.max(strip, 44)),
            Expanded(
              child: left <= 0
                  ? _nothing(skin, s)
                  : LayoutBuilder(builder: (context, box) {
                      // Two columns where the display is wide, read like the pages of a book.
                      // A low one has the titles only, as many as go in.
                      final low = box.maxHeight < 3 * row, height = low ? math.max(44.0, text.scale(19) * 1.15 + 12) : row;
                      final lines = math.max(1, (box.maxHeight / height).floor());
                      final columns = box.maxWidth > 700 && left > lines ? 2 : 1;
                      final fit = lines * columns, whole = left <= fit || low;
                      final shown = whole ? math.min(left, fit) : fit - 1;
                      Widget at(int i) => i < shown
                          ? _Song(queueRow(app, s, first + i), height, brief: low)
                          : (i == shown && !whole
                              ? _Song(WheelRow('And ${left - shown} more', chevron: true, onSelect: () => openQueue(app)), height)
                              : SizedBox(height: height));
                      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        for (var c = 0; c < columns; c++)
                          Expanded(child: Column(children: [for (var i = 0; i < lines; i++) at(c * lines + i)])),
                      ]);
                    }),
            ),
          ]);
        },
      ),
    );
  }

  Widget _heading(Skin skin, PlayerSnapshot s, double height) {
    final style = pixelText(skin.ink, 18, weight: 600);
    return Semantics(
      container: true,
      button: true,
      header: true,
      label: 'Up next. Opens the queue',
      onTap: () => openQueue(app),
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => openQueue(app),
        child: Container(
          height: height,
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 5),
          decoration: BoxDecoration(
              border: Border(
                  top: joined ? BorderSide(color: skin.ink, width: 2) : BorderSide.none,
                  bottom: BorderSide(color: skin.ink, width: 2))),
          child: Row(children: [
            Expanded(child: Text('Up next', style: style, maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (s.queue.isNotEmpty) Text('${s.index + 1} of ${s.queue.length}', style: style),
            const SizedBox(width: 12),
            PixelIcon(Glyph.chevron, color: skin.ink),
          ]),
        ),
      ),
    );
  }

  String _afterSide(PlayerSnapshot s) {
    final next = app.deck.after(around: s.loop == LoopMode.all);
    if (next == null) return 'This is the last song on the tape.';
    if (next.side == app.deck.playing!.side) return 'This is the last song. After it the tape rewinds and starts again.';
    final side = sideName(next.side);
    return s.shuffle
        ? 'After this song the tape turns over to side $side.'
        : 'After this song the tape turns over. Side $side starts with ${next.tape.side(next.side).first.title}.';
  }

  Widget _nothing(Skin skin, PlayerSnapshot s) => ClipRect(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          child: Text(
            s.queue.isEmpty
                ? 'The queue is empty. Songs you play line up here.'
                : switch (s.loop) {
                    LoopMode.one => 'This is the last song, and it repeats.',
                    _ when app.deck.playing != null => _afterSide(s),
                    LoopMode.all => 'This is the last song. After it the queue starts again.',
                    LoopMode.off => 'This is the last song. Hold the scroll knob on another one to add it.',
                  },
            style: readingText(skin.ink, size: 16),
            overflow: TextOverflow.ellipsis,
            maxLines: 5,
          ),
        ),
      );
}

/// A row that turns dark while it is pressed; nothing here is ever selected.
class _Song extends StatefulWidget {
  const _Song(this.row, this.height, {this.brief = false});
  final WheelRow row;
  final double height;
  final bool brief;
  @override
  State<_Song> createState() => _SongState();
}

class _SongState extends State<_Song> {
  bool _down = false;
  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context), r = widget.row;
    final ink = _down ? skin.bg : skin.ink, soft = _down ? skin.bg : skin.soft;
    return Semantics(
      container: true,
      button: true,
      label: [r.label, ?r.sub, ?r.detail].join(', '),
      onTap: r.onSelect,
      onLongPress: r.onMore,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTap: () {
          setState(() => _down = false);
          r.onSelect?.call();
        },
        onLongPress: r.onMore,
        onSecondaryTap: r.onMore,
        child: Container(
          height: widget.height,
          color: _down ? skin.ink : skin.bg,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(children: [
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(r.label, style: pixelText(ink, 19), maxLines: 1, overflow: TextOverflow.ellipsis),
                if (r.sub case final s? when !widget.brief)
                  Text(s, style: readingText(soft, size: 14.5, height: 1.25), maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
            if (r.detail case final d?)
              Padding(padding: const EdgeInsets.only(left: 10), child: Text(d, style: pixelText(soft, 17)))
            else if (r.chevron)
              PixelIcon(Glyph.chevron, color: ink),
          ]),
        ),
      ),
    );
  }
}
