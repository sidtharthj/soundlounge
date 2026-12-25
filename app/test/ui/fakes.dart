/// In-memory stand-ins for the other layers, with invented songs.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:soundlounge/core/contracts.dart';
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/device/dithered_art.dart';
import 'package:soundlounge/device/feedback.dart';
import 'package:soundlounge/screens/app.dart';
import 'package:soundlounge/youtube/youtube_stage.dart';

Track song(int n, String title, String artist, int seconds, {String source = 'audius', String? art, String? license}) => Track(
      id: '$source:$n',
      title: title,
      artist: artist,
      duration: Duration(seconds: seconds),
      artUrl: art,
      link: source == 'file' ? r'C:\Music\song.mp3' : 'https://example.org/songs/$n',
      license: license,
    );

final songs = [
  song(1, 'Last bus home', 'Marlo Finch', 222, art: 'cover:night.jpg', license: 'CC BY-NC 4.0'),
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

class FakeSource implements MusicSource {
  FakeSource(this.key, this.name, {this.canDownload = true});
  @override
  final String key, name;
  @override
  final bool canDownload;
  Future<List<Track>> Function(String q)? onSearch;
  AppFailure? failure;

  @override
  Future<List<Track>> search(String query, {int limit = 25}) async {
    if (onSearch case final f?) return f(query);
    if (failure case final f?) throw f;
    return songs;
  }

  @override
  Future<({String title, List<Track> tracks})> openLink(String link) async => (title: 'A shared list', tracks: songs);
  @override
  Future<List<Track>> related(Track seed) async => songs.where((t) => t != seed).toList();
  @override
  Future<AudioStreamRef> resolveAudio(String trackId) => throw UnimplementedError();
  @override
  Stream<List<int>> readAudio(AudioStreamRef ref, {int start = 0, int? end}) => throw UnimplementedError();
  @override
  void close() {}
}

class FakeSources implements SourceRegistry {
  final audius = FakeSource('audius', 'Audius'), archive = FakeSource('archive', 'Internet Archive');
  final youtube = FakeSource('youtube', 'YouTube', canDownload: false), file = FakeSource('file', 'My files', canDownload: false);
  @override
  List<MusicSource> get all => [audius, archive, youtube, file];
  @override
  MusicSource of(String id) => all.firstWhere((s) => id.startsWith('${s.key}:'));
  @override
  MusicSource? forLink(String link) => link.contains('youtube.com')
      ? youtube
      : link.contains('audius.co')
          ? audius
          : null;
}

class FakeLibrary extends ChangeNotifier implements Library {
  @override
  List<Track> liked = [], recent = [], files = [], downloaded = [];
  @override
  List<Playlist> playlists = [];
  @override
  Playlist? playlist(String id) => playlists.where((p) => p.id == id).firstOrNull;
  @override
  Future<Playlist> createPlaylist(String title, {List<Track> tracks = const []}) async {
    final p = Playlist(id: 'p${_next++}', title: title, createdAt: DateTime(2026), tracks: {...tracks}.toList());
    playlists = [p, ...playlists];
    notifyListeners();
    return p;
  }

  @override
  Future<void> savePlaylist(Playlist p) async {
    playlists = [for (final x in playlists) x.id == p.id ? p : x];
    notifyListeners();
  }

  @override
  Future<void> deletePlaylist(String id) async {
    playlists = playlists.where((p) => p.id != id).toList();
    notifyListeners();
  }

  @override
  Future<bool> addToPlaylist(String id, Track t) async {
    final p = playlist(id)!;
    if (p.tracks.contains(t)) return false;
    await savePlaylist(p.copyWith(tracks: [...p.tracks, t]));
    return true;
  }

  @override
  List<Mixtape> mixtapes = [];
  final Map<String, Object> settings = {};
  final Map<String, DownloadState> states = {};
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
  Future<Mixtape> createMixtape({required String title, int minutes = 60, int labelColor = 0, String note = ''}) async {
    final m = Mixtape(
        id: 't${_next++}', title: title, minutes: minutes, labelColor: labelColor, note: note, createdAt: DateTime(2026));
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
    if (m.side(side).contains(t) || !m.fits(t, side)) return false;
    await saveMixtape(side == TapeSide.a ? m.copyWith(sideA: [...m.sideA, t]) : m.copyWith(sideB: [...m.sideB, t]));
    return true;
  }

  @override
  String shareCode(Mixtape m) => 'code:${m.title}';
  @override
  Future<Mixtape> importShareCode(String code) async {
    if (!code.startsWith('code:')) throw const AppFailure(FailureKind.badLink, 'That is not a tape code.');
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
  DownloadState download(String id) =>
      states[id] ?? DownloadState(downloaded.any((t) => t.id == id) ? DownloadStatus.done : DownloadStatus.none);
  @override
  String? localPath(String id) => null;
  @override
  Future<void> startDownload(Track t) async {
    states[t.id] = const DownloadState(DownloadStatus.running, 0.4);
    notifyListeners();
  }

  @override
  Future<void> removeDownload(String id) async {
    states.remove(id);
    downloaded = downloaded.where((t) => t.id != id).toList();
    notifyListeners();
  }

  @override
  int get downloadedBytes => downloaded.length * 5400000;
  @override
  T setting<T extends Object>(String key, T fallback) => settings[key] is T ? settings[key]! as T : fallback;
  @override
  Future<void> setSetting(String key, Object value) async {
    settings[key] = value;
    notifyListeners();
  }

  @override
  String exportBackup() => '{}';
  @override
  Future<void> importBackup(String json) async {
    if (json != '{}') throw const AppFailure(FailureKind.storage, 'That file is not a SoundLounge backup.');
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

  void put({List<Track>? queue, int? index, PlayerStatus? status, LoopMode? loop, bool? shuffle, double? volume, String? label, AppFailure? failure}) {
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
    put(index: (state.value.index + 1) % state.value.queue.length);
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
  Rig({this.youtube});
  final YouTubeStage? youtube;
  final library = FakeLibrary(), sources = FakeSources(), player = FakePlayer(), system = FakeSystem();
  late final app = App(
    library: library,
    sources: sources,
    player: player,
    system: system,
    art: ArtStore(load: (url) async => Uint8List.fromList(await File('test/ui/covers/${url.split(':').last}').readAsBytes())),
    canDownload: (_, _) async => true,
    feedback: const NoFeedback(),
    youtube: youtube,
  );

  /// A library that has been in use for a while.
  void fill() {
    library
      ..liked = songs.sublist(0, 7)
      ..recent = songs
      ..downloaded = [songs[0], songs[3], songs[5]]
      ..playlists = [
        Playlist(id: 'x', title: 'Slow Sundays', createdAt: DateTime(2026), tracks: songs.sublist(0, 6)),
        Playlist(id: 'y', title: 'Songs to learn', createdAt: DateTime(2026)),
      ]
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
        Mixtape(id: 'b', title: 'Kitchen, late', labelColor: 3, minutes: 90, createdAt: DateTime(2026), sideA: [songs[5]]),
        Mixtape(id: 'c', title: 'Long drive north', labelColor: 0, createdAt: DateTime(2026), sideA: [songs[1], songs[9]]),
      ];
  }
}
