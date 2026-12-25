/// What every screen can reach, and the actions they share.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import '../data/tape_rules.dart';
import '../device/device_nav.dart';
import '../device/dithered_art.dart';
import '../device/feedback.dart';
import '../device/wheel_input.dart';
import '../spotify/spotify_link.dart';
import '../youtube/youtube_stage.dart';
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

/// Any error as one plain sentence.
String plain(Object e) => e is AppFailure ? e.message : 'Something went wrong. Try again.';

class App {
  App({
    required this.library,
    required this.sources,
    required this.player,
    required this.system,
    required this.art,
    required this.canDownload,
    this.spotify,
    this.youtube,
    WheelFeedback? feedback,
  }) {
    nav = DeviceNav('Home', (_) => const HomeScreen());
    this.feedback = feedback ??
        DeviceFeedback(
          clickOn: () => library.setting('click', false),
          hapticsOn: () => system.hasHaptics && library.setting('haptics', true),
        );
    input = WheelInput(nav: nav, player: player, feedback: this.feedback, openSearch: openSearch);
    player.state.addListener(_onPlayer);
  }

  final Library library;
  final SourceRegistry sources;
  final Player player;
  final SystemPort system;
  final ArtStore art;
  final Future<bool> Function(MusicSource source, String trackId) canDownload;

  /// Null where they are not available, as in most tests.
  final SpotifyLink? spotify;
  final YouTubeStage? youtube;
  late final DeviceNav nav;
  late final WheelInput input;
  late final WheelFeedback feedback;

  /// The skin being tried in settings, before it is chosen.
  final ValueNotifier<int?> trySkin = ValueNotifier(null);

  /// Downloads begun since the app opened, newest first; the library does not list unfinished ones.
  final ValueNotifier<List<Track>> started = ValueNotifier(const []);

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

  bool get youtubeOn => library.setting('youtube', true);
  bool allowed(Track t) => t.source != 'youtube' || youtubeOn;

  /// Sources that can be searched.
  List<MusicSource> get searchable => [
        for (final s in sources.all)
          if (s.key != 'file' && (s.key != 'youtube' || youtubeOn)) s,
      ];

  String sourceName(Track t) {
    for (final s in sources.all) {
      if (s.key == t.source) return s.name;
    }
    return t.source;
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

  /// Adds to the queue, or says why the song cannot join it.
  Future<void> enqueue(Track t, {required bool next}) async {
    final now = player.state.value.current;
    if (!allowed(t)) return nav.say('YouTube is switched off. Turn it on in settings to play this.');
    if (now != null && !mayShareList(now, t)) {
      return nav.say('Spotify songs can only be queued with other Spotify songs.');
    }
    await attempt(() => next ? player.playNext(t) : player.addToQueue(t),
        done: next ? 'Playing next.' : 'Added to the queue.');
  }

  void play(List<Track> tracks, int start, {String? label}) {
    final chosen = tracks[start];
    if (!allowed(chosen)) {
      nav.say('YouTube is switched off. Turn it on in settings to play this.');
      return;
    }
    final list = tracks.where((t) => allowed(t) && mayShareList(t, chosen)).toList();
    unawaited(attempt(() => player.playAll(list, start: list.indexOf(chosen), label: label)));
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

  Future<void> download(Track t) async {
    await attempt(() async {
      nav.say('Checking whether this song may be saved.');
      if (!await canDownload(sources.of(t.id), t.id)) {
        throw const AppFailure(FailureKind.unavailable, 'The artist does not allow a copy of this song.');
      }
      started.value = [t, ...started.value.where((x) => x != t)];
      nav.say('Downloading. You can follow it in downloads.');
      await library.startDownload(t);
    });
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
    feedback.dispose();
    nav.dispose();
    trySkin.dispose();
    started.dispose();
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

String megabytes(int bytes) {
  if (bytes <= 0) return '0 MB';
  final mb = bytes / (1024 * 1024);
  if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(1)} GB';
  return mb < 1 ? 'under 1 MB' : '${mb.round()} MB';
}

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
