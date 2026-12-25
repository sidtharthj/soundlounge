/// Every way of driving the device ends up here: finger on the wheel, mouse wheel, keys, screen reader.
library;

import 'package:flutter/foundation.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import 'device_nav.dart';
import 'feedback.dart';
import 'wheel_math.dart';

class WheelInput {
  WheelInput({required this.nav, required this.player, required this.feedback, required this.openSearch, this.busy});
  final DeviceNav nav;
  final Player player;
  final WheelFeedback feedback;
  final VoidCallback openSearch;

  /// The cassette deck is moving. Its song starts by itself in a moment.
  final bool Function()? busy;

  /// Where the index notch points. Starts at two o'clock, clear of the printed controls.
  final ValueNotifier<double> angle = ValueNotifier(0.7);
  double _scroll = 0;

  /// From the finger: the wheel itself has already been turned.
  void detents(WheelTurn t) {
    feedback.tick();
    nav.top.port.onTurn?.call(t);
  }

  /// From keys or a mouse: turn the wheel along with it.
  void step(int n, [double speed = 0]) {
    angle.value += n * detentAngle;
    detents(WheelTurn(n, speed));
  }

  /// Mouse wheel or trackpad distance, in pixels.
  void scroll(double dy, {double perDetent = 60}) {
    // One notch of a mouse wheel is always one detent, whatever the system calls a notch.
    if (dy.abs() >= perDetent) {
      _scroll = 0;
      return step(dy.sign.toInt());
    }
    _scroll += dy;
    if (_scroll.abs() >= perDetent) {
      final n = _scroll.sign.toInt();
      _scroll = 0;
      step(n);
    }
  }

  void select() {
    feedback.press();
    nav.top.port.onSelect?.call();
  }

  void hold() {
    feedback.press();
    final port = nav.top.port;
    (port.onHold ?? port.onSelect)?.call();
  }

  void options() {
    feedback.press();
    final port = nav.top.port;
    if (port.onOptions case final open?) {
      if (!open()) nav.say('No options here.');
    } else {
      port.onHold?.call();
    }
  }

  void menu() {
    feedback.press(back: true);
    if (nav.top.port.onMenu?.call() ?? false) return;
    nav.pop();
  }

  void home() {
    feedback.press(back: true);
    nav.home();
  }

  /// 32 steps from silent to full.
  void turnVolume(int steps) {
    feedback.tick(volume: true);
    player.setVolume(((player.state.value.volume * 32).round() + steps).clamp(0, 32) / 32);
  }

  void playPause() => _control(player.toggle);
  void next() => _control(player.next);
  void previous() => _control(player.previous);

  void _control(Future<void> Function() act) {
    feedback.press();
    if (busy?.call() ?? false) return;
    if (player.state.value.current == null) {
      nav.say('Nothing to play yet. Pick a song first.');
      return;
    }
    act().catchError((Object e) => nav.say(e is AppFailure ? e.message : 'That did not work. Try again.'));
  }

  void dispose() => angle.dispose();
}
