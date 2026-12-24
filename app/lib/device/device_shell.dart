/// The whole object: shell, screen and wheel, upright or on its side.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import 'click_wheel.dart';
import 'dot_screen.dart';
import 'skin.dart';
import 'wheel_input.dart';
import 'wheel_list.dart';

/// Where the parts go for a given size. Pure, so tests can check it.
({bool wide, Rect screen, double wheel, Offset wheelCentre}) deviceLayout(Size s, EdgeInsets pad) {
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
  final m = (w * 0.04).clamp(12.0, 28.0);
  final screenH = h * 0.552 - m;
  final screenW = math.min(w - 2 * m, screenH * 1.35);
  final below = h - m - screenH;
  final wheel = math.min(math.min(w - 2 * m - 12, below - 2 * m), 560.0);
  return (
    wide: false,
    screen: Rect.fromLTWH(pad.left + (w - screenW) / 2, pad.top + m, screenW, screenH),
    wheel: wheel,
    wheelCentre: Offset(pad.left + w / 2, pad.top + m + screenH + below / 2),
  );
}

class DeviceShell extends StatelessWidget {
  const DeviceShell({super.key, required this.input, required this.player});
  final WheelInput input;
  final Player player;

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
    final skin = SkinScope.of(context);
    final pad = MediaQuery.viewPaddingOf(context);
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
          child: LayoutBuilder(builder: (context, box) {
            final size = box.biggest;
            final l = deviceLayout(size, pad);
            final lip = l.wide ? 30.0 : 23.0, side = l.wide ? 14.0 : 11.0;
            return Stack(children: [
              Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: _ShellPainter(skin, l)))),
              Positioned.fromRect(
                rect: l.screen,
                child: Stack(children: [
                  Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: _BezelPainter(skin)))),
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
                ]),
              ),
              Positioned.fromRect(
                rect: Rect.fromCircle(center: l.wheelCentre, radius: l.wheel / 2),
                child: ValueListenableBuilder(
                  valueListenable: player.state,
                  builder: (_, s, _) =>
                      ClickWheel(input: input, diameter: l.wheel, playing: s.status == PlayerStatus.playing),
                ),
              ),
            ]);
          }),
        ),
      ),
    );
  }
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
  _ShellPainter(this.skin, this.l);
  final Skin skin;
  final ({bool wide, Rect screen, double wheel, Offset wheelCentre}) l;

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
    final all = Offset.zero & size;
    canvas.drawRect(
        all,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [skin.shell, skin.shellShadow],
          ).createShader(all));
    canvas.drawRect(
        all,
        Paint()
          ..shader = ImageShader(_tile, TileMode.repeated, TileMode.repeated, Matrix4.identity().storage));
    // One light edge, one shadow edge.
    final light = Paint()..color = mix(skin.shell, _white, 0.38);
    final dark = Paint()..color = mix(skin.shellShadow, _black, 0.4);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, 2), light);
    canvas.drawRect(Rect.fromLTWH(0, 0, 2, size.height), light);
    canvas.drawRect(Rect.fromLTWH(0, size.height - 2, size.width, 2), dark);
    canvas.drawRect(Rect.fromLTWH(size.width - 2, 0, 2, size.height), dark);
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
  bool shouldRepaint(_ShellPainter o) => o.skin != skin || o.l != l;
}
