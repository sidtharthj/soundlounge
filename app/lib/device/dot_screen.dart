/// The recessed screen: status strip, the current page, a passing notice, and the glass's dot pattern.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../screens/app.dart' show App, AppScope, otherSide, sideName;
import '../youtube/stage_layout.dart';
import '../youtube/youtube_stage.dart';
import 'device_nav.dart';
import 'dithered_art.dart';
import 'marquee.dart';
import 'pixel.dart';
import 'skin.dart';
import 'wheel_list.dart' show WheelInputScope;

/// Overridden in tests so pictures show the same time.
DateTime Function() deviceClock = DateTime.now;

class DotScreen extends StatelessWidget {
  const DotScreen({super.key, required this.nav, required this.player});
  final DeviceNav nav;
  final Player player;

  @override
  Widget build(BuildContext context) {
    // Not there yet on the start-up screen.
    final app = context.getInheritedWidgetOfExactType<AppScope>()?.app, stage = app?.youtube;
    return ListenableBuilder(
      listenable: Listenable.merge([nav, stage?.active, player.state, app?.deck.motion]),
      builder: (context, _) => _screen(context, stage, stageShowing(stage, player), app?.showsPicture ?? false),
    );
  }

  /// The picture stays where it is in the tree while it is not [wanted], so that its page is not loaded again.
  Widget _screen(BuildContext context, YouTubeStage? stage, bool showing, bool wanted) {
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
          final spot = wanted && nav.top.name != 'signin'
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
                          // Keyed, like the picture below, to move to the stereo and back with all that is in it.
                          DevicePages(key: GlobalObjectKey(nav), nav: nav),
                          if (spot?.room != StageRoom.bare)
                            Align(alignment: Alignment.bottomCenter, child: NoticeBar(nav: nav, lines: _noticeLines(spot))),
                        ]),
                      ),
                    ),
                    SizedBox(height: dock),
                  ]),
                ),
              ),
            ),
            IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: GlassPainter(skin, dpr)))),
            // Outside the enlarged content and above the glass, so that nothing is ever drawn over it.
            if (stage != null && showing)
              Positioned.fromRect(
                key: const ValueKey('youtube'),
                rect: spot?.frame ?? Rect.zero,
                child: StageView(key: GlobalObjectKey(stage), stage: stage, spot: spot, player: player, nav: nav),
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

/// A display of the stereo: the same glass and dots, with [child] enlarged by [scale].
class DotPanel extends StatelessWidget {
  const DotPanel({super.key, required this.scale, required this.child, this.top = true, this.bottom = true});
  final double scale;

  /// False where another one goes on behind the same glass.
  final bool top, bottom;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context), dpr = MediaQuery.devicePixelRatioOf(context);
    const round = Radius.circular(3);
    return ClipRRect(
      borderRadius: BorderRadius.vertical(top: top ? round : Radius.zero, bottom: bottom ? round : Radius.zero),
      child: ColoredBox(
        color: skin.bg,
        child: LayoutBuilder(
          builder: (context, box) => Stack(fit: StackFit.expand, children: [
            FittedBox(
              fit: BoxFit.fill,
              child: SizedBox(
                width: box.maxWidth / scale,
                height: box.maxHeight / scale,
                child: DotScale(scale: dpr * scale, child: child),
              ),
            ),
            IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: GlassPainter(skin, dpr, top: top)))),
          ]),
        ),
      ),
    );
  }
}

/// The screen's grid of dots, and the shadow its rim throws on it.
class GlassPainter extends CustomPainter {
  GlassPainter(this.skin, this.dpr, {this.top = true});
  final bool top;
  final Skin skin;
  final double dpr;

  /// One dot with its two lines, for the last colour and size asked for.
  static (Color, int, ui.Image)? _dot;
  static ui.Image _dotOf(Color ink, int pitch) {
    if (_dot case (final c, final n, final i) when c == ink && n == pitch) return i;
    final rec = ui.PictureRecorder(), n = pitch.toDouble();
    final line = Paint()
      ..isAntiAlias = false
      ..color = ink.withValues(alpha: 0.035);
    Canvas(rec)
      ..drawRect(Rect.fromLTWH(0, 0, 1, n), line)
      ..drawRect(Rect.fromLTWH(0, 0, n, 1), line);
    final p = rec.endRecording(), image = p.toImageSync(pitch, pitch);
    p.dispose();
    _dot = (ink, pitch, image);
    return image;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = ImageShader(_dotOf(skin.ink, (3 * dpr).round()), TileMode.repeated, TileMode.repeated,
              Matrix4.diagonal3Values(1 / dpr, 1 / dpr, 1).storage,
              filterQuality: FilterQuality.none));
    void shade(Rect r, Alignment from, Alignment to, double alpha) => canvas.drawRect(
        r,
        Paint()
          ..shader = LinearGradient(begin: from, end: to, colors: [
            const Color(0xFF000000).withValues(alpha: alpha),
            const Color(0x00000000),
          ]).createShader(r));
    if (top) shade(Rect.fromLTWH(0, 0, size.width, 9), Alignment.topCenter, Alignment.bottomCenter, 0.26);
    shade(Rect.fromLTWH(0, 0, 6, size.height), Alignment.centerLeft, Alignment.centerRight, 0.16);
  }

  @override
  bool shouldRepaint(GlassPainter o) => o.skin != skin || o.dpr != dpr || o.top != top;
}

class StatusStrip extends StatelessWidget {
  const StatusStrip({super.key, required this.nav, required this.player, this.song, this.brief = false});
  final DeviceNav nav;
  final Player player;

  /// Shown in place of the page's title, as are notices, when the picture leaves no other room for them.
  final String? song;

  /// Leaves out what the stereo shows on a display of its own.
  final bool brief;

  /// Fixed, so that whatever lies over the screen knows where the page begins.
  static double heightFor(TextScaler text) => math.max(34, (text.scale(18) * 1.15).ceilToDouble() + 13);

  /// Always in reach, however long the list below is.
  Widget _back(BuildContext context, Skin skin) {
    void go() => (WheelInputScope.maybeOf(context)?.menu ?? nav.pop)();
    return Semantics(
      button: true,
      label: 'Go back',
      onTap: go,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: go,
        child: SizedBox(width: 38, height: double.infinity, child: Center(child: PixelIcon(Glyph.back, color: skin.ink))),
      ),
    );
  }

  Widget _swap(App app, Skin skin, String to) => Semantics(
        button: true,
        label: 'Swap to side $to',
        onTap: app.deck.swap,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: app.deck.swap,
          child: SizedBox(width: 48, height: double.infinity, child: Center(child: PixelIcon(Glyph.swap, color: skin.ink))),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    final style = pixelText(skin.ink, 18, weight: 600);
    // Next to a picture that takes all the room, this strip alone can say that a tape is playing.
    final app = song == null ? null : AppScope.of(context), tape = app?.deck.loaded;
    return Container(
      height: heightFor(MediaQuery.textScalerOf(context)),
      padding: const EdgeInsets.only(right: 14),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: skin.ink, width: 2))),
      child: Row(children: [
        ListenableBuilder(listenable: nav, builder: (context, _) => nav.canPop ? _back(context, skin) : const SizedBox(width: 14)),
        Expanded(
          child: ListenableBuilder(
            listenable: Listenable.merge([nav, nav.notice]),
            builder: (_, _) {
              if (song case final now?) {
                final notice = nav.notice.value;
                final song = tape == null ? now : 'Side ${sideName(tape.side)}: $now';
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
        if (tape == null) const SizedBox(width: 10) else _swap(app!, skin, sideName(otherSide(tape.side))),
        if (!brief) ...[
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
        ],
        // The stereo has the time in large figures while nothing plays.
        if (tape == null && (!brief || player.state.value.current != null)) DeviceClock(style: style),
      ]),
    );
  }
}

/// The time of day.
class DeviceClock extends StatefulWidget {
  const DeviceClock({super.key, required this.style});
  final TextStyle style;
  @override
  State<DeviceClock> createState() => _DeviceClockState();
}

class _DeviceClockState extends State<DeviceClock> {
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

class NoticeBar extends StatelessWidget {
  const NoticeBar({super.key, required this.nav, this.lines = 3});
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
