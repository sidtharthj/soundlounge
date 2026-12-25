/// The stereo: what the app is while it fills the screen. Everything it can do is the pocket player's;
/// only the object around it is another one.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../device/device_nav.dart';
import '../device/device_shell.dart';
import '../device/dot_screen.dart';
import '../device/skin.dart';
import '../device/wheel_input.dart';
import '../screens/app.dart';
import '../screens/home.dart';
import '../screens/now_playing.dart' show openSleep, turnRepeat;
import '../youtube/stage_layout.dart';
import 'front_key.dart';
import 'front_painter.dart';
import 'knob.dart';
import 'side_displays.dart';
import 'station.dart';
import 'stereo_layout.dart';
import 'stereo_scope.dart';

class Stereo extends StatelessWidget {
  const Stereo({super.key, required this.app, required this.housing});
  final App app;
  final Housing housing;

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context), text = MediaQuery.textScalerOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final input = app.input;
    return LayoutBuilder(builder: (context, box) {
      final l = StereoLayout(box.biggest, text), u = l.u;
      final knob = Size.square(l.knob);
      return Stack(children: [
        Positioned.fill(
          child: GestureDetector(
            // On release: the menu would swallow it, and Flutter would wait for it for ever.
            onSecondaryTap: housing.menu,
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            child: RepaintBoundary(child: CustomPaint(painter: FrontPainter(skin, l, dpr))),
          ),
        ),
        Positioned.fromRect(
          rect: l.station,
          child: SkinScope(skin: skin.dark, child: StationDisplay(app: app, scale: l.stationScale)),
        ),
        Positioned.fromRect(rect: l.main, child: StereoScope(child: _MainDisplay(app: app, scale: l.mainScale))),
        Positioned.fromRect(rect: l.next, child: UpNextDisplay(app: app, scale: l.nextScale, joined: l.joined)),
        Positioned.fromRect(rect: l.keys, child: _Deck(app: app, l: l)),
        Positioned.fromRect(
          rect: Rect.fromCenter(center: l.volume, width: knob.width, height: knob.height),
          child: VolumeKnob(input: input, diameter: l.knob),
        ),
        Positioned.fromRect(
          rect: Rect.fromCenter(center: l.tuning, width: knob.width, height: knob.height),
          child: Knob(
            diameter: l.knob,
            angle: input.angle,
            mark: KnobMark.hollow,
            label: 'Scroll',
            value: '',
            pressLabel: 'Select',
            onAngle: (angle, turn) {
              input.angle.value += angle;
              if (turn != null) input.detents(turn);
            },
            onStep: input.step,
            onScroll: input.scroll,
            onPress: input.select,
            onHold: input.hold,
          ),
        ),
        Positioned(
          // In the middle of the strip, but never cut off by the edge.
          top: math.max(0, l.lip / 2 - 22),
          right: 0,
          height: 44,
          child: Row(children: [
            MouldedButton('Minimise', print: KeyPrint.line, onTap: housing.minimise, width: 46 * _wider(u), scale: 1.35 * _wider(u)),
            MouldedButton('Back to pocket size',
                print: KeyPrint.shrink, onTap: housing.toggleBig, width: 46 * _wider(u), scale: 1.35 * _wider(u)),
            MouldedButton('Close', print: KeyPrint.cross, onTap: housing.close, width: 46 * _wider(u), scale: 1.35 * _wider(u)),
            SizedBox(width: 10 * u),
          ]),
        ),
        // Last, so that nothing can ever lie over it.
        Positioned.fromRect(rect: l.picture, child: _Picture(app: app, joined: l.joined)),
      ]);
    });
  }

  static double _wider(double u) => u < 1 ? 1 : u;
}

class _MainDisplay extends StatelessWidget {
  const _MainDisplay({required this.app, required this.scale});
  final App app;
  final double scale;
  @override
  Widget build(BuildContext context) => DotPanel(
        scale: scale,
        child: Column(children: [
          StatusStrip(nav: app.nav, player: app.player, brief: true),
          Expanded(
            child: Stack(fit: StackFit.expand, children: [
              // The very same pages as on the pocket player, moved here with their state.
              DevicePages(key: GlobalObjectKey(app.nav), nav: app.nav),
              Align(alignment: Alignment.bottomCenter, child: NoticeBar(nav: app.nav)),
            ]),
          ),
        ]),
      );
}

class _Picture extends StatelessWidget {
  const _Picture({required this.app, required this.joined});
  final App app;
  final bool joined;
  @override
  Widget build(BuildContext context) {
    final stage = app.youtube;
    return LayoutBuilder(
      builder: (context, box) => ListenableBuilder(
        listenable: Listenable.merge([stage?.active, app.player.state]),
        builder: (context, _) => stage != null && stageShowing(stage, app.player)
            ? StageView(
                key: GlobalObjectKey(stage),
                stage: stage,
                spot: (frame: Offset.zero & box.biggest, docked: false, room: StageRoom.full),
                player: app.player,
                nav: app.nav,
              )
            : PictureDisplay(app: app, joined: joined),
      ),
    );
  }
}

class VolumeKnob extends StatefulWidget {
  const VolumeKnob({super.key, required this.input, required this.diameter});
  final WheelInput input;
  final double diameter;
  @override
  State<VolumeKnob> createState() => _VolumeKnobState();
}

class _VolumeKnobState extends State<VolumeKnob> {
  Player get _player => widget.input.player;
  late final _angle = Derived(_player.state, () => volumeAngle(_player.state.value.volume));

  /// Turned, but not yet by a whole step.
  double _carry = 0, _scroll = 0;

  /// What to go back to after silence.
  double _before = 0.5;

  void _press() {
    final v = _player.state.value.volume;
    widget.input.feedback.press();
    if (v > 0) _before = v;
    _player.setVolume(v > 0 ? 0 : _before);
  }

  void _steps(int n) {
    if (n != 0) widget.input.turnVolume(n);
  }

  void _turn(double angle) {
    // The scale runs over three quarters of a turn, in the same 32 steps as everywhere.
    const step = 1.5 * 3.14159265358979 / 32;
    _carry += angle;
    final n = (_carry / step).truncate();
    _carry -= n * step;
    _steps(n);
    // Turning on against the stop must not have to be turned back.
    final v = _player.state.value.volume;
    if (v <= 0 && _carry < 0 || v >= 1 && _carry > 0) _carry = 0;
  }

  void _wheel(double dy, {required double perDetent}) {
    // Up is louder, whatever the list would do.
    _scroll -= dy;
    if (_scroll.abs() < perDetent) return;
    _steps(_scroll.sign.toInt());
    _scroll = 0;
  }

  @override
  void dispose() {
    _angle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: _angle,
        builder: (_, _, _) {
          final v = _player.state.value.volume;
          return Knob(
            diameter: widget.diameter,
            angle: _angle,
            mark: KnobMark.line,
            label: 'Volume',
            value: '${(v * 100).round()} percent',
            pressLabel: v > 0 ? 'Mute' : 'Sound on',
            onAngle: (angle, _) => _turn(angle),
            onStep: _steps,
            onScroll: _wheel,
            onPress: _press,
          );
        },
      );
}

/// The keys between the knobs: one for each page, and those for the song.
class _Deck extends StatelessWidget {
  const _Deck({required this.app, required this.l});
  final App app;
  final StereoLayout l;

  /// The entry the current page belongs to.
  static String? _where(DeviceNav nav, List<HomeEntry> entries) {
    for (final p in nav.pages.reversed) {
      if (entries.any((e) => e.name == p.name)) return p.name;
    }
    return null;
  }

  void _go(HomeEntry e) {
    app.feedback.press();
    if (e.onTop) return e.open(app);
    // Already somewhere in there: back to its first page.
    final root = app.nav.pages.where((p) => p.name == e.name).firstOrNull;
    root == null ? e.open(app, fresh: true) : app.nav.backTo(root);
  }

  @override
  Widget build(BuildContext context) {
    final u = l.u, gap = 8 * u;
    final grow = MediaQuery.textScalerOf(context).scale(20) / 20;
    return ListenableBuilder(
      listenable: Listenable.merge([app.nav, app.player.state, app.library, app.player.sleepRemaining, app.deck.motion]),
      builder: (context, _) {
        final entries = homeEntries(app), here = _where(app.nav, entries);
        // One size for a whole row. Short names where the keys are narrow.
        final perRow = l.tall ? (entries.length + 1) ~/ 2 : entries.length;
        final room = (l.keys.width + gap) / perRow - gap - 15 * u, least = math.max(13.0, 14 * u), most = least * 1.16 * grow;
        final long = keyText(entries.map((e) => e.long), room, least: math.max(13.0, 13 * u), most: most);
        final named = long ?? keyText(entries.map((e) => e.short ?? e.title), room, least: 12, most: most) ?? 12;
        final side = l.tall ? (l.keys.width + gap) / 7 - gap : l.keys.width * 0.36 / 4 - gap;
        final signed = keyText(const ['Shuffle', 'Options'], side - 11 * u, least: 12, most: least * grow) ?? 12;
        Widget row(List<Widget> keys, {List<int>? flex}) => Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (i, k) in keys.indexed) ...[
                if (i > 0) SizedBox(width: gap),
                Expanded(flex: flex?[i] ?? 1, child: k),
              ],
            ]);
        Widget preset(HomeEntry e) =>
            FrontKey(
            label: e.title, text: long == null ? e.short ?? e.title : e.long, size: named, u: u, lit: here == e.name, onTap: () => _go(e));

        final s = app.player.state.value, t = s.current, liked = t != null && app.library.isLiked(t.id);
        final playing = s.status == PlayerStatus.playing || s.status == PlayerStatus.loading;
        final sleep = app.player.sleepRemaining.value;
        final song = [
          FrontKey(
              label: liked ? 'Unlike' : 'Like',
              text: 'Like',
              size: signed,
              print: Print.heart,
              u: u,
              lit: liked,
              onTap: () => t == null ? app.nav.say('Nothing to like yet. Pick a song first.') : app.like(t)),
          FrontKey(
              label: 'Shuffle',
              text: 'Shuffle',
              size: signed,
              print: Print.shuffle,
              u: u,
              lit: s.shuffle,
              onTap: app.toggleShuffle),
          FrontKey(
              label: 'Repeat',
              text: 'Repeat',
              size: signed,
              print: s.loop == LoopMode.one ? Print.repeatOne : Print.repeat,
              state: switch (s.loop) { LoopMode.off => 'Off', LoopMode.all => app.deck.loaded == null ? 'All' : 'This side', LoopMode.one => 'This song' },
              u: u,
              lit: s.loop != LoopMode.off,
              onTap: () => turnRepeat(app)),
          FrontKey(
              label: 'Sleep timer',
              text: 'Sleep',
              size: signed,
              print: Print.moon,
              state: sleep == null ? 'Off' : '${sleep.inMinutes + 1} minutes left',
              u: u,
              lit: sleep != null,
              onTap: () => openSleep(app)),
        ];
        final transport = [
          FrontKey(label: 'Previous', print: Print.previous, u: u * 1.15, onTap: app.input.previous),
          FrontKey(
              label: playing ? 'Pause' : 'Play', print: Print.play, u: u * 1.15, accent: true, onTap: app.input.playPause),
          FrontKey(label: 'Next', print: Print.next, u: u * 1.15, onTap: app.input.next),
        ];
        final ways = [
          FrontKey(label: 'Options', text: 'Options', size: signed, print: Print.more, u: u, onTap: app.input.options),
          FrontKey(label: 'Back', text: 'Back', size: signed, print: Print.back, u: u, onTap: app.input.menu, onHold: app.input.home),
          FrontKey(label: 'Home', text: 'Home', size: signed, print: Print.home, u: u, onTap: app.input.home),
        ];
        if (l.tall) {
          final half = (entries.length + 1) ~/ 2;
          return Column(children: [
            Expanded(flex: 5, child: row([for (final e in entries.take(half)) preset(e)])),
            SizedBox(height: gap),
            Expanded(flex: 5, child: row([for (final e in entries.skip(half)) preset(e)])),
            SizedBox(height: gap * 1.6),
            Expanded(flex: 6, child: row(transport, flex: const [3, 4, 3])),
            SizedBox(height: gap),
            Expanded(flex: 6, child: row([...song, ...ways])),
          ]);
        }
        return Column(children: [
          Expanded(flex: 5, child: row([for (final e in entries) preset(e)])),
          SizedBox(height: gap * 1.7),
          Expanded(
            flex: 7,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(flex: 40, child: row(song)),
              SizedBox(width: gap * 2.4),
              Expanded(flex: 36, child: row(transport, flex: const [5, 7, 5])),
              SizedBox(width: gap * 2.4),
              Expanded(flex: 30, child: row(ways)),
            ]),
          ),
        ]);
      },
    );
  }
}
