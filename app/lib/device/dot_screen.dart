/// The recessed screen: status strip, the current page, a passing notice, and the glass's dot pattern.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../screens/app.dart' show AppScope;
import '../youtube/stage_layout.dart';
import '../youtube/youtube_stage.dart';
import 'device_nav.dart';
import 'dithered_art.dart';
import 'marquee.dart';
import 'pixel.dart';
import 'skin.dart';

/// Overridden in tests so pictures show the same time.
DateTime Function() deviceClock = DateTime.now;

class DotScreen extends StatelessWidget {
  const DotScreen({super.key, required this.nav, required this.player});
  final DeviceNav nav;
  final Player player;

  @override
  Widget build(BuildContext context) {
    // Not there yet on the start-up screen.
    final stage = context.getInheritedWidgetOfExactType<AppScope>()?.app.youtube;
    return ListenableBuilder(
      listenable: Listenable.merge([nav, stage?.active, player.state]),
      builder: (context, _) => _screen(context, stage, stageShowing(stage, player)),
    );
  }

  Widget _screen(BuildContext context, YouTubeStage? stage, bool showing) {
    final skin = SkinScope.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: ColoredBox(
        color: skin.bg,
        child: LayoutBuilder(builder: (context, box) {
          // Large windows get a larger screen, not a longer list: the content is scaled as a whole.
          final s = math.min(box.maxWidth / 400, box.maxHeight / 400).clamp(1.0, 1.7);
          final dpr = MediaQuery.devicePixelRatioOf(context);
          final text = MediaQuery.textScalerOf(context);
          // Google's page needs all the room there is.
          final spot = showing && nav.top.name != 'signin'
              ? stageSpot(
                  box.biggest,
                  scale: s,
                  strip: StatusStrip.heightFor(text),
                  text: text,
                  nowPlaying: nav.top.name == 'now',
                  shrink: dpr / View.of(context).devicePixelRatio,
                )
              : null;
          final dock = spot != null && spot.docked ? spot.frame.height / s : 0.0;
          return Stack(fit: StackFit.expand, children: [
            FittedBox(
              fit: BoxFit.fill,
              child: SizedBox(
                width: box.maxWidth / s,
                height: box.maxHeight / s,
                child: DotScale(
                  scale: dpr * s,
                  child: Column(children: [
                    StatusStrip(
                        nav: nav, player: player, song: spot?.room == StageRoom.bare ? player.state.value.current?.title : null),
                    Expanded(
                      child: StageScope(
                        spot: spot,
                        height: spot == null || spot.docked ? 0 : spot.frame.height / s,
                        child: Stack(fit: StackFit.expand, children: [
                          DevicePages(nav: nav),
                          if (spot?.room != StageRoom.bare)
                            Align(alignment: Alignment.bottomCenter, child: _Notice(nav: nav, lines: _noticeLines(spot))),
                        ]),
                      ),
                    ),
                    SizedBox(height: dock),
                  ]),
                ),
              ),
            ),
            IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: _GlassPainter(skin, dpr)))),
            // Outside the enlarged content and above the glass, so that nothing is ever drawn over it.
            if (stage != null && showing)
              Positioned.fromRect(
                key: const ValueKey('youtube'),
                rect: spot?.frame ?? Rect.zero,
                child: StageView(stage: stage, spot: spot, player: player, nav: nav),
              ),
          ]);
        }),
      ),
    );
  }

  /// On Now playing a notice has to fit below the picture.
  static int _noticeLines(StageSpot? spot) => switch (spot?.room) {
        StageRoom.title => 1,
        StageRoom.tight => 2,
        _ => 3,
      };
}

class _GlassPainter extends CustomPainter {
  _GlassPainter(this.skin, this.dpr);
  final Skin skin;
  final double dpr;
  @override
  void paint(Canvas canvas, Size size) {
    final px = 1 / dpr, pitch = (3 * dpr).round() / dpr;
    final grid = Paint()
      ..isAntiAlias = false
      ..color = skin.ink.withValues(alpha: 0.035);
    for (var x = 0.0; x < size.width; x += pitch) {
      canvas.drawRect(Rect.fromLTWH(x, 0, px, size.height), grid);
    }
    for (var y = 0.0; y < size.height; y += pitch) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, px), grid);
    }
    void shade(Rect r, Alignment from, Alignment to, double alpha) => canvas.drawRect(
        r,
        Paint()
          ..shader = LinearGradient(begin: from, end: to, colors: [
            const Color(0xFF000000).withValues(alpha: alpha),
            const Color(0x00000000),
          ]).createShader(r));
    shade(Rect.fromLTWH(0, 0, size.width, 9), Alignment.topCenter, Alignment.bottomCenter, 0.26);
    shade(Rect.fromLTWH(0, 0, 6, size.height), Alignment.centerLeft, Alignment.centerRight, 0.16);
  }

  @override
  bool shouldRepaint(_GlassPainter o) => o.skin != skin || o.dpr != dpr;
}

class StatusStrip extends StatelessWidget {
  const StatusStrip({super.key, required this.nav, required this.player, this.song});
  final DeviceNav nav;
  final Player player;

  /// Shown in place of the page's title, as are notices, when the picture leaves no other room for them.
  final String? song;

  /// Fixed, so that whatever lies over the screen knows where the page begins.
  static double heightFor(TextScaler text) => math.max(34, (text.scale(18) * 1.15).ceilToDouble() + 13);

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    final style = pixelText(skin.ink, 18, weight: 600);
    return Container(
      height: heightFor(MediaQuery.textScalerOf(context)),
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 5),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: skin.ink, width: 2))),
      child: Row(children: [
        Expanded(
          child: ListenableBuilder(
            listenable: Listenable.merge([nav, nav.notice]),
            builder: (_, _) {
              if (song case final song?) {
                final notice = nav.notice.value;
                return Semantics(
                    header: notice == null, liveRegion: notice != null, child: Marquee(notice ?? song, style: style));
              }
              return ValueListenableBuilder(
                valueListenable: nav.top.title,
                builder: (_, title, _) => Semantics(header: true, child: Marquee(title, style: style, run: false)),
              );
            },
          ),
        ),
        const SizedBox(width: 10),
        ValueListenableBuilder(
          valueListenable: player.sleepRemaining,
          builder: (_, left, _) => left == null
              ? const SizedBox()
              : Semantics(
                  label: 'Sleep timer, ${left.inMinutes + 1} minutes left',
                  child: Padding(padding: const EdgeInsets.only(right: 10), child: PixelIcon(Glyph.moon, color: skin.ink)),
                ),
        ),
        ValueListenableBuilder(
          valueListenable: player.state,
          builder: (_, s, _) => switch (s.status) {
            PlayerStatus.playing || PlayerStatus.loading => Semantics(
                label: 'Playing',
                child: Padding(padding: const EdgeInsets.only(right: 10), child: PixelIcon(Glyph.play, color: skin.accent)),
              ),
            PlayerStatus.paused => Semantics(
                label: 'Paused',
                child: Padding(padding: const EdgeInsets.only(right: 10), child: PixelIcon(Glyph.pause, color: skin.ink)),
              ),
            _ => const SizedBox(),
          },
        ),
        _Clock(style: style),
      ]),
    );
  }
}

class _Clock extends StatefulWidget {
  const _Clock({required this.style});
  final TextStyle style;
  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  Timer? _timer;
  void _next() {
    final now = deviceClock();
    _timer = Timer(Duration(seconds: 60 - now.second), () => setState(_next));
  }

  @override
  void initState() {
    super.initState();
    _next();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = deviceClock();
    final h = MediaQuery.alwaysUse24HourFormatOf(context) ? t.hour : (t.hour + 11) % 12 + 1;
    return Text('$h:${t.minute.toString().padLeft(2, '0')}', style: widget.style);
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.nav, this.lines = 3});
  final DeviceNav nav;
  final int lines;
  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    return ValueListenableBuilder(
      valueListenable: nav.notice,
      builder: (_, text, _) => text == null
          ? const SizedBox()
          : Semantics(
              liveRegion: true,
              child: IgnorePointer(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: skin.bg,
                    border: Border(top: BorderSide(color: skin.ink, width: 2)),
                  ),
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                  child: Text(text, style: readingText(skin.ink), maxLines: lines, overflow: TextOverflow.ellipsis),
                ),
              ),
            ),
    );
  }
}
