/// The whole object: shell, screen and wheel, upright or on its side.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../screens/app.dart' show AppScope;
import '../youtube/stage_layout.dart';
import 'click_wheel.dart';
import 'dot_screen.dart';
import 'skin.dart';
import 'wheel_input.dart';
import 'wheel_list.dart';

typedef DeviceLayout = ({bool wide, Rect screen, double wheel, Offset wheelCentre});

/// Where the parts go for a given size. Pure, so tests can check it. [leastScreen] is what the
/// dot screen needs in height, at the wheel's expense.
DeviceLayout deviceLayout(Size s, EdgeInsets pad, {double leastScreen = 0}) {
  final w = s.width - pad.horizontal, h = s.height - pad.vertical;
  final wide = s.width > s.height * 1.15;
  if (wide) {
    final m = (h * 0.035).clamp(12.0, 30.0);
    final wheel = math.min(math.min(h - 2 * m - 8, w * 0.38), 540.0);
    final column = wheel + math.max(2 * m, w * 0.07);
    final screen = math.min(w - m - column, (h - 2 * m) * 1.3);
    final spare = (w - m - column - screen) / 2;
    final r = Rect.fromLTWH(pad.left + m + math.max(0, spare), pad.top + m, screen, h - 2 * m);
    return (wide: true, screen: r, wheel: wheel, wheelCentre: Offset(r.right + column / 2, pad.top + h / 2));
  }
  var m = (w * 0.04).clamp(12.0, 28.0), screenH = h * 0.552 - m;
  final least = leastScreen + _screenSide + _screenLip + 1;
  final tight = leastScreen > 0 && screenH < least;
  final usual = math.min(w - 2 * m - 12, h - m - screenH - 2 * m);
  if (tight) (m, screenH) = (11, least);
  final screenW = math.min(w - 2 * m, screenH * 1.35);
  final below = h - m - screenH;
  final wheel = math.min(math.min(usual, below - 8), 560.0);
  return (
    wide: false,
    screen: Rect.fromLTWH(pad.left + (w - screenW) / 2, pad.top + m, screenW, screenH),
    wheel: wheel,
    wheelCentre: Offset(pad.left + w / 2, pad.top + m + screenH + below / 2),
  );
}

/// How much a device of size [s] has to shrink. Smaller than this the parts no longer fit, so the
/// whole device is drawn smaller instead.
double deviceScale(Size s) {
  final least = s.width > s.height * 1.15 ? const Size(640, 360) : const Size(360, 640);
  // A window can be a sliver for a moment. Nothing there is worth drawing, but it must not fail.
  return math.min(s.width / least.width, s.height / least.height).clamp(0.2, 1);
}

/// Corners of the loose device, in line with the corners of its screen.
/// Radius() in windows/runner/device_frame.cpp must give the same for the shadow.
double bodyRadius(Size s) => 12 + (s.shortestSide * 0.04).clamp(12.0, 28.0);

/// What the body can do where the device is an object of its own rather than the whole screen.
abstract interface class Housing {
  /// Called as the body is pressed; moves the device along with the pointer.
  void drag();
  void menu();
  void minimise();
  void close();

  /// Makes the device at least [least] for as long as something needs it, then gives it its size back.
  void enlarge(Size least);
  void shrinkBack();
}

class DeviceShell extends StatelessWidget {
  const DeviceShell({super.key, required this.input, required this.player, this.housing});
  final WheelInput input;
  final Player player;

  /// Null where the shell fills the whole screen, as on a phone.
  final Housing? housing;

  static bool get _typing =>
      FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>() != null;

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey, repeat = e is KeyRepeatEvent;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp) {
      input.step(k == LogicalKeyboardKey.arrowDown ? 1 : -1, repeat ? 1.3 : 0);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.escape) {
      if (!repeat) input.menu();
      return KeyEventResult.handled;
    }
    // While typing, every other key belongs to the text.
    if (_typing) return KeyEventResult.ignored;
    final VoidCallback act;
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      act = keys.isShiftPressed ? input.hold : input.select;
    } else if (k == LogicalKeyboardKey.contextMenu) {
      act = input.hold;
    } else if (k == LogicalKeyboardKey.backspace) {
      act = input.menu;
    } else if (k == LogicalKeyboardKey.home) {
      act = input.home;
    } else if (k == LogicalKeyboardKey.space) {
      act = input.playPause;
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      act = input.previous;
    } else if (k == LogicalKeyboardKey.arrowRight) {
      act = input.next;
    } else if (k == LogicalKeyboardKey.slash) {
      act = input.openSearch;
    } else {
      return KeyEventResult.ignored;
    }
    if (!repeat) act();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context), media = MediaQuery.of(context), housing = this.housing;
    // Not there yet on the start-up screen.
    final stage = context.getInheritedWidgetOfExactType<AppScope>()?.app.youtube;
    return FocusScope(
      autofocus: true,
      onKeyEvent: _onKey,
      child: WheelInputScope(
        input: input,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerSignal: (e) {
            if (e is PointerScrollEvent) {
              GestureBinding.instance.pointerSignalResolver
                  .register(e, (e) => input.scroll((e as PointerScrollEvent).scrollDelta.dy));
            }
          },
          onPointerPanZoomUpdate: (e) => input.scroll(-e.panDelta.dy, perDetent: 24),
          child: ListenableBuilder(
            listenable: Listenable.merge([input.nav, stage?.active, player.state]),
            builder: (_, _) => LayoutBuilder(builder: (context, box) {
              final scale = deviceScale(box.biggest), size = box.biggest / scale;
              // The loose device has room above the screen for its two buttons.
              final pad = housing == null ? media.viewPadding / scale : const EdgeInsets.only(top: _lip);
              // YouTube's picture may not shrink with the rest, so on a small device the wheel makes room for it,
              // but only while it is there.
              final picture = scale < 1 && input.nav.top.name == 'now' && stageShowing(stage, player);
              final l = deviceLayout(size, pad,
                  leastScreen: picture ? stageLeastHeight(strip: StatusStrip.heightFor(media.textScaler), shrink: scale) : 0);
              final radius = housing == null ? 0.0 : bodyRadius(size);
              return FittedBox(
                fit: BoxFit.fill,
                child: SizedBox.fromSize(
                  size: size,
                  child: MediaQuery(
                    data: media.copyWith(size: size, devicePixelRatio: media.devicePixelRatio * scale),
                    child: _parts(skin, l, radius, housing),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }

  Widget _parts(Skin skin, DeviceLayout l, double radius, Housing? housing) {
    final lip = l.wide ? 30.0 : _screenLip, side = l.wide ? 14.0 : _screenSide;
    return Stack(children: [
      Positioned.fill(
        child: GestureDetector(
          // On release: the menu would swallow it, and Flutter would wait for it for ever.
          onSecondaryTap: housing?.menu,
          excludeFromSemantics: true,
          child: Listener(
            onPointerDown: (e) {
              if (e.buttons == kPrimaryButton) housing?.drag();
            },
            child: RepaintBoundary(child: CustomPaint(painter: _ShellPainter(skin, l, radius))),
          ),
        ),
      ),
      Positioned.fromRect(
        rect: l.screen,
        child: Stack(children: [
          Positioned.fill(
            child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: _BezelPainter(skin)))),
          ),
          Positioned(
            left: side,
            right: side,
            top: side,
            bottom: lip,
            child: RepaintBoundary(child: DotScreen(nav: input.nav, player: player)),
          ),
          Positioned(
            left: side + 3,
            right: side + 3,
            bottom: 0,
            height: lip,
            child: IgnorePointer(
              child: MediaQuery.withNoTextScaling(
                child: Row(children: [
                  ExcludeSemantics(
                    child: Text('SoundLounge',
                        style: readingText(const Color(0xFFD9D7D0), size: l.wide ? 15 : 14, bold: true, height: 1)),
                  ),
                  const Spacer(),
                  _Lamp(player: player),
                ]),
              ),
            ),
          ),
        ]),
      ),
      Positioned.fromRect(
        rect: Rect.fromCircle(center: l.wheelCentre, radius: l.wheel / 2),
        // Round to the pointer as well: the shell shows in the corners.
        child: ClipOval(
          clipBehavior: Clip.none,
          child: ValueListenableBuilder(
            valueListenable: player.state,
            builder: (_, s, _) =>
                ClickWheel(input: input, diameter: l.wheel, playing: s.status == PlayerStatus.playing),
          ),
        ),
      ),
      if (housing != null)
        Positioned(
          top: 0,
          right: radius - 4,
          height: l.screen.top,
          child: Row(children: [
            MouldedButton('Minimise', cross: false, onTap: housing.minimise),
            MouldedButton('Close', cross: true, onTap: housing.close),
          ]),
        ),
    ]);
  }
}

/// Extra shell above the screen of a loose device.
const _lip = 9.0;

/// The black rim of an upright device's screen: at the top and sides, and at the bottom.
const _screenSide = 11.0, _screenLip = 23.0;

/// A small key moulded into the top edge of the body. Its print shows when the pointer is near.
class MouldedButton extends StatefulWidget {
  const MouldedButton(this.label, {super.key, required this.cross, required this.onTap});
  final String label;
  final bool cross;
  final VoidCallback onTap;
  @override
  State<MouldedButton> createState() => _MouldedButtonState();
}

class _MouldedButtonState extends State<MouldedButton> {
  bool _over = false, _down = false;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: widget.label,
        onTap: widget.onTap,
        excludeSemantics: true,
        child: MouseRegion(
          onEnter: (_) => setState(() => _over = true),
          onExit: (_) => setState(() => _over = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _down = true),
            onTapCancel: () => setState(() => _down = false),
            onTap: () {
              setState(() => _down = false);
              widget.onTap();
            },
            child: CustomPaint(
              size: const Size(32, double.infinity),
              painter: _KeyPainter(SkinScope.of(context), widget.cross, _over, _down),
            ),
          ),
        ),
      );
}

class _KeyPainter extends CustomPainter {
  _KeyPainter(this.skin, this.cross, this.over, this.down);
  final Skin skin;
  final bool cross, over, down;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2 + 1);
    final slot = RRect.fromRectAndRadius(Rect.fromCenter(center: c, width: 26, height: 11), const Radius.circular(5.5));
    canvas.drawRRect(slot, Paint()..color = mix(skin.shellShadow, _black, 0.45));
    canvas.drawRRect(slot.shift(const Offset(0, 0.75)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.75
          ..color = mix(skin.shell, _white, 0.3));
    final key = slot.deflate(down ? 1.6 : 1.1);
    canvas.drawRRect(
        key,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: down
                ? [mix(skin.shell, _black, 0.22), mix(skin.shell, _black, 0.1)]
                : [mix(skin.shell, _white, over ? 0.36 : 0.2), mix(skin.shell, _black, over ? 0.02 : 0.12)],
          ).createShader(key.outerRect));
    if (!over && !down) return;
    final ink = Paint()
      ..color = skin.shellPrint
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    if (cross) {
      canvas.drawLine(c + const Offset(-2.5, -2.5), c + const Offset(2.5, 2.5), ink);
      canvas.drawLine(c + const Offset(-2.5, 2.5), c + const Offset(2.5, -2.5), ink);
    } else {
      canvas.drawLine(c + const Offset(-3.5, 0), c + const Offset(3.5, 0), ink);
    }
  }

  @override
  bool shouldRepaint(_KeyPainter o) => o.skin != skin || o.over != over || o.down != down;
}

/// A small light in the bezel, on while music plays.
class _Lamp extends StatelessWidget {
  const _Lamp({required this.player});
  final Player player;
  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    return ValueListenableBuilder(
      valueListenable: player.state,
      builder: (_, s, _) => Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: s.status == PlayerStatus.playing ? skin.accent : const Color(0xFF3A3A3A),
          border: Border.all(color: const Color(0xFF000000), width: 0.5),
        ),
      ),
    );
  }
}

const _white = Color(0xFFFFFFFF), _black = Color(0xFF000000);

class _BezelPainter extends CustomPainter {
  _BezelPainter(this.skin);
  final Skin skin;
  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(12));
    canvas.drawRRect(r, Paint()..color = mix(skin.shellShadow, const Color(0xFF101114), 0.86));
    canvas.drawRRect(
        r.deflate(0.75),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [_black.withValues(alpha: 0.75), mix(skin.shell, _white, 0.42)],
            stops: const [0.4, 1],
          ).createShader(Offset.zero & size));
  }

  @override
  bool shouldRepaint(_BezelPainter o) => o.skin != skin;
}

class _ShellPainter extends CustomPainter {
  _ShellPainter(this.skin, this.l, this.radius);
  final Skin skin;
  final DeviceLayout l;

  /// Zero where the shell runs on past the edges of the screen.
  final double radius;

  /// Fine moulded-plastic grain, made once and tiled.
  static ui.Image? _grain;
  static ui.Image get _tile {
    if (_grain case final g?) return g;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    final random = math.Random(3);
    for (final colour in [_white.withValues(alpha: 0.05), _black.withValues(alpha: 0.055)]) {
      c.drawPoints(
        ui.PointMode.points,
        [for (var i = 0; i < 5200; i++) Offset(random.nextInt(160) + 0.5, random.nextInt(160) + 0.5)],
        Paint()
          ..color = colour
          ..isAntiAlias = false
          ..strokeWidth = 1,
      );
    }
    final p = rec.endRecording();
    final g = p.toImageSync(160, 160);
    p.dispose();
    return _grain = g;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size, body = RRect.fromRectAndRadius(all, Radius.circular(radius));
    canvas.drawRRect(
        body,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [skin.shell, skin.shellShadow],
          ).createShader(all));
    canvas.drawRRect(
        body,
        Paint()
          ..shader = ImageShader(_tile, TileMode.repeated, TileMode.repeated, Matrix4.identity().storage));
    // One light edge, one shadow edge.
    final light = mix(skin.shell, _white, 0.38), dark = mix(skin.shellShadow, _black, 0.4);
    if (radius > 0) {
      // They meet in the top right and bottom left corners.
      final across = Offset(size.height, size.width) / Offset(size.height, size.width).distance * radius;
      canvas.drawRRect(
          body.deflate(1),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..shader = ui.Gradient.linear(all.center - across, all.center + across, [light, dark]));
    } else {
      final lit = Paint()..color = light, unlit = Paint()..color = dark;
      canvas.drawRect(Rect.fromLTWH(0, 0, size.width, 2), lit);
      canvas.drawRect(Rect.fromLTWH(0, 0, 2, size.height), lit);
      canvas.drawRect(Rect.fromLTWH(0, size.height - 2, size.width, 2), unlit);
      canvas.drawRect(Rect.fromLTWH(size.width - 2, 0, 2, size.height), unlit);
    }
    _speaker(canvas, size);
  }

  /// Speaker slots, only where the shell has room for them.
  void _speaker(Canvas canvas, Size size) {
    if (!l.wide) return;
    final room = size.height - (l.wheelCentre.dy + l.wheel / 2);
    if (room < 96) return;
    const n = 6;
    final h = math.min(room * 0.42, 74.0), step = h * 0.26, slot = h * 0.11;
    final cy = l.wheelCentre.dy + l.wheel / 2 + room * 0.5;
    final x0 = l.wheelCentre.dx + l.wheel / 2 - (n - 1) * step - h * 0.3;
    for (var i = 0; i < n; i++) {
      canvas.save();
      canvas.translate(x0 + i * step, cy);
      canvas.rotate(0.42);
      final r = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: slot, height: h), Radius.circular(slot / 2));
      canvas.drawRRect(r.shift(const Offset(1, 1)), Paint()..color = mix(skin.shell, _white, 0.25));
      canvas.drawRRect(r, Paint()..color = mix(skin.shellShadow, _black, 0.62));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ShellPainter o) => o.skin != skin || o.l != l || o.radius != radius;
}
