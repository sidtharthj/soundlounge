/// What every screen can reach, and the actions they share.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import '../data/tape_rules.dart';
import '../desktop/desktop_window.dart' show desktopHousing;
import '../device/device_nav.dart';
import '../device/dithered_art.dart';
import '../device/feedback.dart';
import '../device/wheel_input.dart';
import '../update/updater.dart';
import '../youtube/stage_layout.dart' show stageShowing;
import '../youtube/youtube_stage.dart';
import 'deck.dart';
import 'home.dart';
import 'now_playing.dart';
import 'search.dart';

/// The parts of the system the screens use, so tests can stand in for them.
abstract interface class SystemPort {
  /// Paths of audio files chosen by the user; empty when they cancel.
  Future<List<String>> pickAudio();

  /// Returns false when the user cancels.
  Future<bool> saveText(String name, String text);
  Future<String?> pickText();
  Future<bool> openLink(Uri link);
  Future<void> copy(String text);
  Future<String?> paste();
  bool get hasHaptics;
}

/// A tape side that songs are being picked for.
class TapeTarget {
  const TapeTarget(this.tapeId, this.side);
  final String tapeId;
  final TapeSide side;
}

String sideName(TapeSide s) => s == TapeSide.a ? 'A' : 'B';
TapeSide otherSide(TapeSide s) => s == TapeSide.a ? TapeSide.b : TapeSide.a;
String sideLabel(Mixtape m, TapeSide s) => '${m.title}, side ${sideName(s)}';

/// The stereo has other controls than the pocket player, so help names the ones in view.
bool get onStereo => desktopHousing?.big.value ?? false;
String get optionsHint => onStereo ? 'Press Options' : 'Hold the centre button';

/// Error details without the name of the user's own folder, as they may end up in a public place.
String withoutUser(String details) =>
    details.replaceAll(RegExp(r'''(?<=[\\/](?:Users|home)[\\/])[^\\/'"]+''', caseSensitive: false), '...');

/// Any error as one plain sentence.
String plain(Object e) => e is AppFailure ? e.message : 'Something went wrong. Try again.';

class App {
  App({
    required this.library,
    required this.music,
    required this.player,
    required this.system,
    required this.art,
    this.youtube,
    this.updates,
    WheelFeedback? feedback,
  }) {
    nav = DeviceNav('Home', (_) => const HomeScreen());
    this.feedback = feedback ??
        DeviceFeedback(
          clickOn: () => library.setting('click', pressSoundsAtFirst),
          stereo: () => onStereo,
          level: soundLevel,
          hapticsOn: () => system.hasHaptics && library.setting('haptics', true),
          tapeOn: () => library.setting('tapeSound', true),
        );
    input = WheelInput(nav: nav, player: player, feedback: this.feedback, openSearch: openSearch, busy: () => deck.motion.value != null);
    deck = TapeDeck(this);
    player.state.addListener(_onPlayer);
  }

  final Library library;
  final MusicSource music;
  final Player player;
  final SystemPort system;
  final ArtStore art;

  /// Null where it is not available, as in most tests.
  final YouTubeStage? youtube;

  /// Null where the app cannot update itself, as in most tests.
  final Updater? updates;
  late final DeviceNav nav;
  late final WheelInput input;
  late final WheelFeedback feedback;
  late final TapeDeck deck;

  /// Whether YouTube's picture is wanted on the pocket player's screen. On Now playing it makes room for the deck
  /// while the tape is being handled, and once the side has ended.
  bool get showsPicture =>
      stageShowing(youtube, player) && !(nav.top.name == 'now' && (deck.motion.value != null || deck.ended));

  /// The skin being tried in settings, before it is chosen.
  final ValueNotifier<int?> trySkin = ValueNotifier(null);

  AppFailure? _shown;

  /// A failure is spelled out on Now playing. Anywhere else, say it in passing.
  void _onPlayer() {
    final f = player.state.value.failure;
    if (f == null || identical(f, _shown)) {
      if (f == null) _shown = null;
      return;
    }
    _shown = f;
    if (nav.top.name != 'now') nav.say(f.message);
  }

  /// Runs something that may fail and reports the outcome in one line.
  Future<bool> attempt(Future<void> Function() act, {String? done}) async {
    try {
      await act();
      if (done != null) nav.say(done);
      return true;
    } catch (e, st) {
      if (e is! AppFailure) debugPrint('$e\n$st');
      nav.say(plain(e));
      return false;
    }
  }

  Future<void> enqueue(Track t, {required bool next}) => attempt(
      () => next ? player.playNext(t) : player.addToQueue(t),
      done: next ? 'Playing next.' : 'Added to the queue.');

  /// Puts the tape in the deck, where it can be seen.
  void playTape(Mixtape m, TapeSide side, [int start = 0]) {
    unawaited(deck.play(m, side, start));
    openNowPlaying();
  }

  /// A phone answers a press by buzzing, and is used among other people.
  bool get pressSoundsAtFirst => !system.hasHaptics;

  int soundLevel(SoundPart part) => library.setting(part.setting, part.normal);

  void toggleShuffle() {
    if (deck.loaded != null) return nav.say('A tape plays its songs in their own order.');
    attempt(() => player.setShuffle(!player.state.value.shuffle));
  }

  void play(List<Track> tracks, int start, {String? label}) {
    deck.cancel();
    unawaited(attempt(() => player.playAll(tracks, start: start, label: label)));
    openNowPlaying();
  }

  void openNowPlaying() {
    nav.hush();
    nav.push<void>('Now playing', (_) => const NowPlayingScreen(), name: 'now');
  }

  void openSearch() => nav.push<void>('Search', (_) => const SearchScreen(), name: 'search');

  Future<void> like(Track t) async {
    final was = library.isLiked(t.id);
    await attempt(() => library.toggleLike(t), done: was ? 'Removed from liked songs.' : 'Added to liked songs.');
  }

  /// Adds to a tape side, or says by how much it does not fit.
  Future<bool> addToTape(TapeTarget to, Track t) async {
    final m = library.mixtape(to.tapeId);
    if (m == null) {
      nav.say('That tape is gone.');
      return false;
    }
    if (tapeProblem(m, to.side, t) case final why?) {
      nav.say(why);
      return false;
    }
    var added = false;
    final ok = await attempt(() async => added = await library.addToMixtape(m.id, to.side, t));
    if (!ok) return false;
    final now = library.mixtape(m.id) ?? m;
    nav.say(added
        ? 'Added to side ${sideName(to.side)}. ${left(now.left(to.side))} left.'
        : tapeProblem(now, to.side, t) ?? 'That song did not go on the tape. Try again.');
    return added;
  }

  void dispose() {
    player.state.removeListener(_onPlayer);
    input.dispose();
    deck.dispose();
    feedback.dispose();
    nav.dispose();
    trySkin.dispose();
  }
}

/// Why a song cannot go on a side, or null when it can. Says by how much it is too long.
String? tapeProblem(Mixtape m, TapeSide side, Track t) {
  final over = t.duration - m.left(side);
  if (!m.side(side).contains(t) && over > Duration.zero) return 'Too long for side ${sideName(side)} by ${left(over)}.';
  return whyNotOnSide(m, side, t);
}

/// 12 min, or 40 sec when there is less than a minute.
String left(Duration d) => d.inSeconds < 60 ? '${d.inSeconds.clamp(0, 59)} sec' : '${d.inMinutes} min';

String count(int n, String one, [String? many]) => '$n ${n == 1 ? one : many ?? '${one}s'}';

/// Reads a small text file without letting a wrong choice fill the memory.
Future<String> readSmallText(Stream<List<int>> bytes, {int max = 50 * 1024 * 1024}) async {
  final out = BytesBuilder(copy: false);
  await for (final b in bytes) {
    out.add(b);
    if (out.length > max) throw const AppFailure(FailureKind.storage, 'That file is too large to be a backup.');
  }
  try {
    return utf8.decode(out.takeBytes());
  } on FormatException {
    throw const AppFailure(FailureKind.storage, 'That file is not a SoundLounge backup.');
  }
}

class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.app, required super.child});
  final App app;
  static App of(BuildContext c) => c.getInheritedWidgetOfExactType<AppScope>()!.app;
  @override
  bool updateShouldNotify(AppScope old) => old.app != app;
}
