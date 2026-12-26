/// In-memory stand-ins for the other layers, with invented songs.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:phonl/bring/wanted.dart';
import 'package:phonl/core/contracts.dart';
import 'package:phonl/core/models.dart';
import 'package:phonl/device/dithered_art.dart';
import 'package:phonl/device/feedback.dart';
import 'package:phonl/screens/app.dart';
import 'package:phonl/sync/google_sync.dart';
import 'package:phonl/update/updater.dart';
import 'package:phonl/youtube/youtube_stage.dart';

Track song(int n, String title, String artist, int seconds, {String source = 'youtube', String? art}) => Track(
      id: '$source:$n',
      title: title,
      artist: artist,
      duration: Duration(seconds: seconds),
      artUrl: art,
      link: source == 'file' ? r'C:\Music\song.mp3' : 'https://example.org/songs/$n',
    );

final songs = [
  song(1, 'Last bus home', 'Marlo Finch', 222, art: 'cover:night.jpg'),
  song(2, 'Harbour lights and other things we never got round to saying', 'The Quiet Ferry Orchestra of North Bay', 341, art: 'cover:dawn.jpg'),
  song(3, '夜の電車', '青い窓', 198),
  song(4, 'Paper kites', 'Oona Vale', 175),
  song(5, 'Kaldt vann', 'Ingrid Sør', 263),
  song(6, 'Slow elevator', 'Tomas & the Weathermen', 305),
  song(7, 'Тихий двор', 'Лес и поле', 214),
  song(8, 'Two sugars', 'Dee Okafor', 187),
  song(9, 'Sunday engine', 'Marlo Finch', 244),
  song(10, 'Low tide', 'Sable Coast', 412),
];

class FakeMusic implements MusicSource {
  Future<List<Track>> Function(String q)? onSearch;
  AppFailure? failure;

  @override
  Future<List<Track>> search(String query, {int limit = 25}) async {
    if (onSearch case final f?) return f(query);
    if (failure case final f?) throw f;
    return songs;
  }

  @override
  bool ownsLink(Uri uri) => uri.host.endsWith('youtube.com');
  @override
  Future<({String title, List<Track> tracks})> openLink(String link) async => (title: 'A shared list', tracks: songs);
  @override
  Future<Track> video(String id) async => song(1, 'Video $id', 'Somebody', 0);
  @override
  Future<List<Track>> related(Track seed) async => songs.where((t) => t != seed).toList();
  @override
  void close() {}
}

class FakeLibrary extends ChangeNotifier implements Library {
  @override
  List<Track> liked = [], recent = [], files = [];
  @override
  List<Mixtape> mixtapes = [];
  final Map<String, Object> settings = {};
  int _next = 1;

  void touch() => notifyListeners();

  @override
  bool isLiked(String id) => liked.any((t) => t.id == id);
  @override
  Future<void> toggleLike(Track t) async {
    liked = isLiked(t.id) ? liked.where((x) => x != t).toList() : [t, ...liked];
    notifyListeners();
  }

  @override
  Future<void> addRecent(Track t) async => recent = [t, ...recent.where((x) => x != t)];
  @override
  Mixtape? mixtape(String id) => mixtapes.where((m) => m.id == id).firstOrNull;
  @override
  Future<Mixtape> createMixtape({required String title, int labelColor = 0, String note = '', List<Track> songs = const []}) async {
    final (:a, :b) = Mixtape.halves(songs);
    final m = Mixtape(
        id: 't${_next++}', title: title, labelColor: labelColor, note: note, createdAt: DateTime(2026), sideA: a, sideB: b);
    mixtapes = [m, ...mixtapes];
    notifyListeners();
    return m;
  }

  @override
  Future<void> saveMixtape(Mixtape m) async {
    mixtapes = [for (final x in mixtapes) x.id == m.id ? m : x];
    notifyListeners();
  }

  @override
  Future<void> deleteMixtape(String id) async {
    mixtapes = mixtapes.where((m) => m.id != id).toList();
    notifyListeners();
  }

  @override
  Future<bool> addToMixtape(String id, TapeSide side, Track t) async {
    final m = mixtape(id)!;
    if (m.side(side).contains(t)) return false;
    await saveMixtape(side == TapeSide.a ? m.copyWith(sideA: [...m.sideA, t]) : m.copyWith(sideB: [...m.sideB, t]));
    return true;
  }

  @override
  String shareCode(Mixtape m) => 'code:${m.title}';
  @override
  Future<Mixtape> importShareCode(String code) async {
    if (!code.startsWith('code:')) throw const AppFailure(FailureKind.badLink, 'That is not a mixtape code.');
    return createMixtape(title: code.substring(5));
  }

  @override
  Future<int> addFiles(List<String> paths) async {
    files = [for (final p in paths) song(100 + p.hashCode % 100, p.split('/').last, 'Unknown artist', 200, source: 'file'), ...files];
    notifyListeners();
    return paths.length;
  }

  @override
  Future<void> removeFile(String id) async {
    files = files.where((t) => t.id != id).toList();
    notifyListeners();
  }

  @override
  String? localPath(String id) => null;
  @override
  T setting<T extends Object>(String key, T fallback) => settings[key] is T ? settings[key]! as T : fallback;
  @override
  Future<void> setSetting(String key, Object value) async {
    settings[key] = value;
    notifyListeners();
  }

  @override
  Map<String, Object?>? bringing;
  @override
  Future<void> keepBringing(Map<String, Object?>? list) async => bringing = list;

  @override
  String exportBackup() => '{}';
  @override
  Future<int> importBackup(String json) async {
    if (json != '{}') throw const AppFailure(FailureKind.storage, 'That file is not a PhonL backup.');
    return 0;
  }
}

class FakePlayer implements Player {
  @override
  final ValueNotifier<PlayerSnapshot> state = ValueNotifier(const PlayerSnapshot(volume: 0.5));
  @override
  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);
  @override
  final ValueNotifier<Duration> duration = ValueNotifier(Duration.zero);
  @override
  final ValueNotifier<Duration?> sleepRemaining = ValueNotifier(null);
  final List<String> calls = [];

  void put({List<Track>? queue, int? index, PlayerStatus? status, LoopMode? loop, bool? shuffle, double? volume, String? label, AppFailure? failure, bool ended = false}) {
    final s = state.value;
    state.value = PlayerSnapshot(
      queue: queue ?? s.queue,
      index: index ?? s.index,
      status: status ?? s.status,
      loop: loop ?? s.loop,
      shuffle: shuffle ?? s.shuffle,
      volume: volume ?? s.volume,
      sourceLabel: label ?? s.sourceLabel,
      failure: failure,
      ended: ended,
    );
    duration.value = state.value.current?.duration ?? Duration.zero;
  }

  @override
  Future<void> playAll(List<Track> tracks, {int start = 0, String? label}) async =>
      put(queue: tracks, index: start, status: PlayerStatus.playing, label: label);
  @override
  Future<void> addToQueue(Track t) async => put(queue: [...state.value.queue, t], index: state.value.index < 0 ? 0 : null);
  @override
  Future<void> playNext(Track t) async => put(queue: [...state.value.queue]..insert(state.value.index + 1, t));
  @override
  Future<void> removeAt(int i) async => put(queue: [...state.value.queue]..removeAt(i));
  @override
  Future<void> jumpTo(int i) async => put(index: i, status: PlayerStatus.playing);
  @override
  Future<void> toggle() async {
    calls.add('toggle');
    put(status: state.value.status == PlayerStatus.playing ? PlayerStatus.paused : PlayerStatus.playing);
  }

  @override
  Future<void> next() async {
    calls.add('next');
    await _go(around: true);
  }

  /// The current song has played to its end.
  Future<void> finish() => _go(around: state.value.loop == LoopMode.all);

  Future<void> _go({required bool around}) async {
    final s = state.value;
    if (s.index + 1 < s.queue.length) return put(index: s.index + 1);
    final on = onward?.call(around: around);
    if (on == null) return around ? put(index: 0) : put(status: PlayerStatus.paused, ended: true);
    await on.wait;
    await playAll(on.tracks, label: on.label);
  }

  @override
  Future<void> previous() async => calls.add('previous');
  @override
  Future<void> seek(Duration to) async => position.value = to;
  @override
  Future<void> setVolume(double v) async => put(volume: v);
  @override
  Future<void> setLoop(LoopMode m) async => put(loop: m);
  @override
  Future<void> setShuffle(bool on) async => put(shuffle: on);
  @override
  Onward? Function({required bool around})? onward;
  @override
  void setSleepTimer(Duration? d) => sleepRemaining.value = d;
  @override
  Future<void> retry() async => put(status: PlayerStatus.playing);
  @override
  Future<void> dispose() async {}
}

class FakeSystem implements SystemPort {
  String? clipboard;
  List<String> audio = [];
  final List<Uri> opened = [];
  String? file;
  @override
  bool hasHaptics = true;
  @override
  Future<List<String>> pickAudio() async => audio;
  @override
  Future<bool> saveText(String name, String text) async => true;
  @override
  Future<String?> pickText() async => file;
  List<WantedList>? lists;
  AppFailure? listFailure;
  @override
  Future<List<WantedList>?> pickLists() async => listFailure == null ? lists : throw listFailure!;
  @override
  Future<bool> openSignIn(Uri page) async {
    opened.add(page);
    return true;
  }
  @override
  Future<bool> openLink(Uri link) async {
    opened.add(link);
    return true;
  }
  @override
  Future<void> copy(String text) async => clipboard = text;
  @override
  Future<String?> paste() async => clipboard;
}

class Rig {
  Rig({this.youtube, this.feedback, this.updates, this.accounts = const [], this.sync});
  final Sync? sync;
  final List<ListAccount> accounts;
  final Updater? updates;
  final WheelFeedback? feedback;
  final YouTubeStage? youtube;
  final library = FakeLibrary(), music = FakeMusic(), player = FakePlayer(), system = FakeSystem();
  late final app = App(
    library: library,
    music: music,
    player: player,
    system: system,
    art: ArtStore(load: (url) async => Uint8List.fromList(await File('test/ui/covers/${url.split(':').last}').readAsBytes())),
    feedback: feedback ?? NoFeedback(),
    youtube: youtube,
    updates: updates,
    accounts: accounts,
    sync: sync,
  );

  /// A library that has been in use for a while.
  void fill() {
    library
      ..liked = songs.sublist(0, 7)
      ..recent = songs
      ..files = [song(90, 'Garden recording, May', 'Unknown artist', 754, source: 'file')]
      ..mixtapes = [
        Mixtape(
            id: 'a',
            title: 'Rainy bus rides',
            note: 'For Mina. Start at the second stop.',
            labelColor: 1,
            createdAt: DateTime(2026),
            sideA: [songs[0], songs[3], songs[4], songs[8]],
            sideB: [songs[9], songs[7]]),
        Mixtape(id: 'b', title: 'Kitchen, late', labelColor: 3, createdAt: DateTime(2026), sideA: [songs[5]]),
        Mixtape(id: 'c', title: 'Long drive north', labelColor: 0, createdAt: DateTime(2026), sideA: [songs[1], songs[9]]),
      ];
  }
}
