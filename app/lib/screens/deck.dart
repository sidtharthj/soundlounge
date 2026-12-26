/// The cassette deck: which tape is in it, and what is being done with it. Tapes are played through here,
/// so that putting one in, turning it over and rewinding take their moment, wherever they were asked for.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import '../device/feedback.dart';
import '../device/pixel.dart' show evenedOut;
import 'app.dart';

typedef OnTape = ({Mixtape tape, TapeSide side});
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
    _player.onward = _onward;
    _app.library.addListener(_follow);
    _life = AppLifecycleListener(onHide: () => _hurry?.call());
    try {
      if (jsonDecode(_app.library.setting(_tapeKey, '')) case [final String id, final String title]) _put = (id: id, title: title);
    } on FormatException {
      // Nothing noted yet.
    }
  }
  final App _app;
  final _random = Random();

  /// Stays on this device, as every setting of the player does.
  static const _tapeKey = 'playerTape';

  /// The player only knows the name of what it plays, which several tapes can have. This is the one that was put
  /// in, with its name at that time.
  ({String id, String title})? _put;

  /// The same, but found by its name.
  ({String id, String title})? _found;

  /// Null while the tape just plays or stands still.
  final ValueNotifier<DeckMotion?> motion = ValueNotifier(null);
  int _run = 0;

  /// Ends the current move early.
  VoidCallback? _hurry;
  late final AppLifecycleListener _life;

  Player get _player => _app.player;

  OnTape? get loaded {
    if (motion.value case final m?) return (tape: _app.library.mixtape(m.tape.id) ?? m.tape, side: m.side);
    return playing;
  }

  /// The tape and side the queue came from, also while a song plays that was queued in between.
  OnTape? get playing {
    final s = _player.state.value, now = s.current;
    if (now == null || s.sourceLabel == null) return null;
    final at = readSideLabel(s.sourceLabel!);
    if (at == null) return null;
    final known = _put?.title == at.title ? _put : (_found?.title == at.title ? _found : _find(at.title, at.side, now));
    final tape = known == null ? null : _app.library.mixtape(known.id);
    return tape == null ? null : (tape: tape, side: at.side);
  }

  /// Of several with that name, the one that has the song.
  ({String id, String title})? _find(String title, TapeSide side, Track now) {
    final named = [for (final m in _app.library.mixtapes) if (m.title == title) m];
    if (named.isEmpty) return null;
    final m = named.firstWhere((m) => m.side(side).contains(now), orElse: () => named.first);
    return _found = (id: m.id, title: title);
  }

  void _remember(Mixtape m, TapeSide side) {
    _put = (id: m.id, title: m.title);
    _songs = m.side(side);
    _app.library.setSetting(_tapeKey, jsonEncode([m.id, m.title])).ignore();
  }

  /// The songs of the playing side when the player got them. Null after a restart.
  List<Track>? _songs;

  /// The side was changed while it plays: what was taken off it does not play any more, and new songs do.
  void _follow() {
    final was = _songs, on = playing;
    if (was == null || on == null || motion.value != null || on.tape.id != _put?.id) return;
    final now = on.tape.side(on.side);
    if (identical(now, was)) return;
    _songs = now;
    final had = was.toSet(), has = now.toSet(), s = _player.state.value;
    for (var i = s.queue.length - 1; i > s.index; i--) {
      if (had.contains(s.queue[i]) && !has.contains(s.queue[i])) _player.removeAt(i).ignore();
    }
    final queued = s.queue.toSet();
    for (final t in now) {
      if (!had.contains(t) && !queued.contains(t)) _player.addToQueue(t).ignore();
    }
  }

  /// What plays once the current side is over; null when that is the end. [around] is set when the tape is to start
  /// again then.
  OnTape? after({required bool around}) {
    final on = playing;
    if (on == null) return null;
    final other = otherSide(on.side), blank = on.tape.side(other).isEmpty;
    if (!around && (blank || on.side == TapeSide.b)) return null;
    final side = blank ? on.side : other;
    return on.tape.side(side).isEmpty ? null : (tape: on.tape, side: side);
  }

  /// The side has played to its end and nobody has turned or rewound it yet.
  bool get ended => motion.value == null && _player.state.value.ended && loaded != null;

  PlayerSnapshot? _measured;
  List<Duration> _lengths = const [];
  Duration _before = Duration.zero, _whole = Duration.zero;

  /// How long each song of the queue is. The tape runs in this order, whichever one the side has.
  List<Duration> get lengths {
    final s = _player.state.value;
    if (!identical(s, _measured)) {
      _measured = s;
      _lengths = evenedOut([for (final t in s.queue) t.duration]);
      _whole = _lengths.fold(Duration.zero, (a, d) => a + d);
      _before = _lengths.take(max(0, s.index)).fold(Duration.zero, (a, d) => a + d);
    }
    return _lengths;
  }

  /// How far the tape in the deck is wound, 0 to 1.
  double get wound {
    if (playing == null) return 0;
    final song = lengths[_player.state.value.index], known = _player.duration.value;
    final part = _player.position.value.inMilliseconds / max(1, (known > Duration.zero ? known : song).inMilliseconds);
    return ((_before + song * part.clamp(0.0, 1.0)).inMilliseconds / max(1, _whole.inMilliseconds)).clamp(0.0, 1.0);
  }

  static Duration lengthOf(DeckMove move, double from) => switch (move) {
        DeckMove.load => const Duration(milliseconds: 1800),
        DeckMove.turn => const Duration(milliseconds: 1650),
        DeckMove.rewind => Duration(milliseconds: 700 + (1700 * from).round()),
      };

  /// Puts the tape in, or turns it over when it is in already, and plays from song [start] on. Without [shuffle] its
  /// songs are mixed or not as it is set, and without [start] they begin with the first, or any one when mixed.
  Future<void> play(Mixtape m, TapeSide side, {int? start, bool? shuffle}) async {
    if (m.side(side).isEmpty) return;
    final on = loaded, same = on != null && on.tape.id == m.id;
    if (same && on.side == side && motion.value == null) {
      return _start(m, side, start, shuffle);
    }
    if (await _do(same ? DeckMove.turn : DeckMove.load, m, side)) await _start(m, side, start, shuffle);
  }

  void swap() {
    final on = loaded;
    if (on == null || motion.value != null) return;
    final to = otherSide(on.side);
    if (_blank(on.tape, to)) return;
    unawaited(play(on.tape, to));
  }

  bool _blank(Mixtape m, TapeSide side) {
    if (m.side(side).isNotEmpty) return false;
    _app.nav.say('Side ${sideName(side)} is blank. Put songs on it first.');
    return true;
  }

  /// Back to the first song of this side, which then plays.
  Future<void> rewind() async {
    final on = loaded;
    if (on == null || motion.value != null || _blank(on.tape, on.side)) return;
    if (await _do(DeckMove.rewind, on.tape, on.side)) await _start(on.tape, on.side);
  }

  /// Nobody watches while the app is hidden, and a phone with its screen off might fall asleep in the silence.
  static bool get _seen => switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
        _ => false,
      };

  /// The side is over. The tape is turned over, or rewound when there is nothing on the back.
  Onward? _onward({required bool around}) {
    if (motion.value != null) return null;
    if (_leftOut() case final rest? when rest.isNotEmpty) return (tracks: rest, label: _player.state.value.sourceLabel, wait: null);
    final to = after(around: around);
    if (to == null) return null;
    final move = to.side == playing!.side ? DeckMove.rewind : DeckMove.turn;
    _remember(to.tape, to.side);
    return (
      tracks: to.tape.side(to.side),
      label: sideLabel(to.tape, to.side),
      wait: !_seen
          ? null
          : _do(move, to.tape, to.side, playerWaits: true).then((mine) {
              if (mine) motion.value = null;
            }),
    );
  }

  /// The player remembers 500 songs when the app is closed. These are the ones of a longer side after those.
  List<Track>? _leftOut() {
    final s = _player.state.value, on = playing;
    if (on == null || s.shuffle || s.queue.length < 500) return null;
    final songs = on.tape.side(on.side), last = songs.indexOf(s.queue.last);
    return last < 0 ? null : songs.sublist(last + 1);
  }

  /// Something else is going to play.
  void cancel() {
    if (motion.value == null) return;
    _run++;
    _hurry?.call();
    motion.value = null;
    _app.feedback.tape(TapeSound.stop, 0);
  }

  /// Shows and sounds one move. False when something else came in between.
  Future<bool> _do(DeckMove move, Mixtape m, TapeSide side, {bool playerWaits = false}) async {
    final run = ++_run, from = wound, s = _player.state.value;
    _hurry?.call();
    if (!playerWaits && (s.status == PlayerStatus.playing || s.status == PlayerStatus.loading)) _player.toggle().ignore();
    final length = lengthOf(move, from);
    final still = WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;
    _app.feedback.tape(
        switch (move) { DeckMove.load => TapeSound.load, DeckMove.turn => TapeSound.turn, DeckMove.rewind => still ? TapeSound.stop : TapeSound.rewind },
        s.volume);
    motion.value = DeckMotion(move, m, side, length, from);
    if (!still) {
      final over = Completer<void>(), timer = Timer(length, over.complete);
      _hurry = () {
        timer.cancel();
        if (!over.isCompleted) over.complete();
      };
      await over.future;
    }
    if (run != _run) return false;
    if (move == DeckMove.rewind && !still) _app.feedback.tape(TapeSound.stop, s.volume);
    return true;
  }

  Future<void> _start(Mixtape was, TapeSide side, [int? start, bool? shuffle]) async {
    // It may have been changed meanwhile.
    final m = _app.library.mixtape(was.id) ?? was, songs = m.side(side);
    final run = _run;
    await _app.attempt(() async {
      final mixed = shuffle ?? _player.state.value.shuffle;
      if (mixed != _player.state.value.shuffle) _player.setShuffle(mixed).ignore();
      final first = start ?? (mixed && songs.isNotEmpty ? _random.nextInt(songs.length) : 0);
      _remember(m, side);
      final playing = _player.playAll(songs, start: first, label: sideLabel(m, side));
      // The player has the song by now, so the picture goes over without a gap.
      if (run == _run) motion.value = null;
      await playing;
    });
  }

  void dispose() {
    _run++;
    _hurry?.call();
    _life.dispose();
    _player.onward = null;
    _app.library.removeListener(_follow);
    motion.dispose();
  }
}
