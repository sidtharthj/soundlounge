/// The cassette deck: which tape is in it, and what is being done with it. Tapes are played through here,
/// so that putting one in, turning it over and rewinding take their moment, wherever they were asked for.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import '../device/feedback.dart';
import 'app.dart';

/// Works out which tape and side is playing, if any.
({Mixtape tape, TapeSide side})? playingTape(Library lib, PlayerSnapshot s) {
  final label = s.sourceLabel, now = s.current;
  if (label == null || now == null) return null;
  for (final m in lib.mixtapes) {
    for (final side in TapeSide.values) {
      if (label == sideLabel(m, side) && m.side(side).contains(now)) return (tape: m, side: side);
    }
  }
  return null;
}

/// Tape used before the current song, for the reels and the playhead.
Duration tapeBefore(Mixtape m, TapeSide side, Track now) =>
    m.side(side).takeWhile((t) => t != now).fold(Duration.zero, (a, t) => a + t.duration);

enum DeckMove { load, turn, rewind }

/// Something the deck is doing. Compared by identity, so that the same move twice is two moves.
class DeckMotion {
  DeckMotion(this.move, this.tape, this.side, this.length, this.from);
  final DeckMove move;
  final Mixtape tape;

  /// The side that plays afterwards.
  final TapeSide side;
  final Duration length;

  /// How far the tape was wound, 0 to 1.
  final double from;
}

class TapeDeck {
  TapeDeck(this._app) {
    _app.player.beforeRepeat = _beforeRepeat;
  }
  final App _app;

  /// Null while the tape just plays or stands still.
  final ValueNotifier<DeckMotion?> motion = ValueNotifier(null);
  int _run = 0;

  Player get _player => _app.player;

  ({Mixtape tape, TapeSide side})? get loaded {
    if (motion.value case final m?) return (tape: _app.library.mixtape(m.tape.id) ?? m.tape, side: m.side);
    return playingTape(_app.library, _player.state.value);
  }

  /// The side has played to its end and nobody has turned or rewound it yet.
  bool get ended => motion.value == null && _player.state.value.ended && loaded != null;

  /// How far the tape in the deck is wound, 0 to 1.
  double get wound {
    final on = playingTape(_app.library, _player.state.value);
    if (on == null) return 0;
    final at = tapeBefore(on.tape, on.side, _player.state.value.current!) + _player.position.value;
    return (at.inMilliseconds / on.tape.sideLength.inMilliseconds).clamp(0, 1);
  }

  static Duration lengthOf(DeckMove move, double from) => switch (move) {
        DeckMove.load => const Duration(milliseconds: 1800),
        DeckMove.turn => const Duration(milliseconds: 1650),
        DeckMove.rewind => Duration(milliseconds: 700 + (1700 * from).round()),
      };

  /// Puts the tape in, or turns it over when it is in already, and plays from song [start] on.
  Future<void> play(Mixtape m, TapeSide side, [int start = 0]) async {
    if (m.side(side).isEmpty) return;
    final on = loaded, same = on != null && on.tape.id == m.id;
    if (same && on.side == side && motion.value == null) {
      cancel();
      return _start(m, side, start);
    }
    if (await _do(same ? DeckMove.turn : DeckMove.load, m, side)) await _start(m, side, start);
  }

  void swap() {
    final on = loaded;
    if (on == null || motion.value != null) return;
    final to = otherSide(on.side);
    if (on.tape.side(to).isEmpty) return _app.nav.say('Side ${sideName(to)} is blank. Put songs on it first.');
    unawaited(play(on.tape, to));
  }

  /// Back to the first song of this side, which then plays.
  Future<void> rewind() async {
    final on = loaded;
    if (on == null || motion.value != null) return;
    if (await _do(DeckMove.rewind, on.tape, on.side)) await _start(on.tape, on.side, 0);
  }

  /// Nobody watches while the app is hidden, and a phone with its screen off might fall asleep in the silence.
  static bool get _seen => switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
        _ => false,
      };

  /// With repeat on, the tape has to be rewound before it can start again.
  Future<void>? _beforeRepeat() {
    final on = loaded;
    if (on == null || motion.value != null || !_seen) return null;
    return _do(DeckMove.rewind, on.tape, on.side, playerWaits: true).then((mine) {
      if (mine) motion.value = null;
    });
  }

  /// Something else is going to play.
  void cancel() {
    if (motion.value == null) return;
    _run++;
    motion.value = null;
    _app.feedback.tape(TapeSound.stop, 0);
  }

  /// Shows and sounds one move. False when something else came in between.
  Future<bool> _do(DeckMove move, Mixtape m, TapeSide side, {bool playerWaits = false}) async {
    final run = ++_run, from = wound, s = _player.state.value;
    if (!playerWaits && (s.status == PlayerStatus.playing || s.status == PlayerStatus.loading)) _player.toggle().ignore();
    final length = lengthOf(move, from);
    final still = WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;
    _app.feedback.tape(
        switch (move) { DeckMove.load => TapeSound.load, DeckMove.turn => TapeSound.turn, DeckMove.rewind => still ? TapeSound.stop : TapeSound.rewind },
        s.volume);
    motion.value = DeckMotion(move, m, side, length, from);
    if (!still) await Future<void>.delayed(length);
    if (run != _run) return false;
    if (move == DeckMove.rewind && !still) _app.feedback.tape(TapeSound.stop, s.volume);
    return true;
  }

  Future<void> _start(Mixtape was, TapeSide side, int start) async {
    // It may have been changed meanwhile.
    final m = _app.library.mixtape(was.id) ?? was, songs = m.side(side);
    final run = _run;
    await _app.attempt(() async {
      // A tape cannot be shuffled: its songs are where they are.
      if (_player.state.value.shuffle) _player.setShuffle(false).ignore();
      final playing = _player.playAll(songs, start: start, label: sideLabel(m, side));
      // The player has the song by now, so the picture goes over without a gap.
      if (run == _run) motion.value = null;
      await playing;
    });
  }

  void dispose() {
    _run++;
    _player.beforeRepeat = null;
    motion.dispose();
  }
}
