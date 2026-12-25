/// Keys, mouse wheel and trackpad. They lie above whichever face the device has, pocket player or stereo,
/// so that both answer alike and typing goes on when the face changes.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'device_shell.dart' show Housing;
import 'wheel_input.dart';
import 'wheel_list.dart';

class DeviceKeys extends StatelessWidget {
  const DeviceKeys({super.key, required this.input, this.housing, required this.child});
  final WheelInput input;
  final Housing? housing;
  final Widget child;

  static PointerEvent? _taken;

  /// For a control that turns by itself: this trackpad movement is not for the list as well.
  static void take(PointerEvent e) => _taken = e.original ?? e;

  static bool get _typing =>
      FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>() != null;

  /// F11, and on a Mac also what every other app uses there.
  static bool _asksForBig(LogicalKeyboardKey k, HardwareKeyboard keys) {
    if (k == LogicalKeyboardKey.f11) {
      return !keys.isControlPressed && !keys.isAltPressed && !keys.isMetaPressed && !keys.isShiftPressed;
    }
    return defaultTargetPlatform == TargetPlatform.macOS &&
        k == LogicalKeyboardKey.keyF &&
        keys.isControlPressed &&
        keys.isMetaPressed &&
        !keys.isAltPressed &&
        !keys.isShiftPressed;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey, repeat = e is KeyRepeatEvent;
    final keys = HardwareKeyboard.instance;
    if (housing case final housing? when _asksForBig(k, keys)) {
      if (!repeat) housing.toggleBig();
      return KeyEventResult.handled;
    }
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
    final louder = k == LogicalKeyboardKey.add || k == LogicalKeyboardKey.equal || k == LogicalKeyboardKey.numpadAdd;
    if (louder || k == LogicalKeyboardKey.minus || k == LogicalKeyboardKey.numpadSubtract) {
      input.turnVolume(louder ? 1 : -1);
      return KeyEventResult.handled;
    }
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
  Widget build(BuildContext context) => FocusScope(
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
            onPointerPanZoomUpdate: (e) {
              if (!identical(e.original ?? e, _taken)) input.scroll(-e.panDelta.dy, perDetent: 24);
            },
            child: child,
          ),
        ),
      );
}
