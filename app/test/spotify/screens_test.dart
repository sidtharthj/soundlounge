/// The Spotify pages, driven with a stand-in account. Also draws them into build/shots/.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import 'package:soundlounge/audio/engine.dart';
import 'package:soundlounge/core/contracts.dart';
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/device/dithered_art.dart';
import 'package:soundlounge/device/feedback.dart';
import 'package:soundlounge/device/wheel_list.dart';
import 'package:soundlounge/screens/app.dart';
import 'package:soundlounge/spotify/spotify_link.dart';

import '../ui/fakes.dart';
import '../ui/support.dart';
import 'fakes.dart' show clientId;

Track spotifySong(int n, String title, String artist) => Track(
    id: 'spotify:$n', title: title, artist: artist, duration: Duration(seconds: 180 + n * 7), //
    artUrl: 'cover:night.jpg', link: 'https://open.spotify.com/track/$n');

class FakeLink extends SpotifyLink {
  List<Track> songs = [
    spotifySong(1, 'Paper kites', 'Oona Vale'),
    spotifySong(2, 'Last bus home', 'Marlo Finch'),
    spotifySong(3, '夜の電車', '青い窓'),
    spotifySong(4, 'Low tide', 'Sable Coast'),
  ];
  final calls = <String>[];
  AppFailure? failSongs, failSearch;
  Completer<void>? signing;

  void touch() => notifyListeners();

  @override
  AudioEngine get engine => throw UnimplementedError();
  @override
  bool isReady = true, isLinked = true;
  @override
  String? clientId, userName = 'Sam Example';
  @override
  bool get signingIn => signing != null;
  @override
  Future<void> setClientId(String id) async {
    if (id.length != 32) throw const AppFailure(FailureKind.unknown, 'A client id has 32 letters and numbers.');
    clientId = id;
    notifyListeners();
  }

  @override
  Future<void> signIn() {
    signing = Completer();
    notifyListeners();
    return signing!.future.whenComplete(() {
      signing = null;
      notifyListeners();
    });
  }

  @override
  void cancelSignIn() => signing?.complete();
  @override
  Future<void> disconnect() async {
    calls.add('disconnect');
    isLinked = false;
    playlists = [];
    likedCount = recentCount = 0;
    notifyListeners();
  }

  @override
  int likedCount = 1284, recentCount = 50, skipped = 3, version = 0;
  @override
  List<SpotifyPlaylist> playlists = const [
    SpotifyPlaylist(id: 'a', title: 'Kitchen, late', owner: 'Sam Example', shared: true, total: 42, arrived: true),
    SpotifyPlaylist(id: 'b', title: 'Rain on the roof', owner: 'Mina', shared: false),
    SpotifyPlaylist(id: 'c', title: 'Long drive north with everybody', owner: 'Sam Example', shared: true, total: 118, arrived: true),
  ];
  Future<List<Track>> _songs() async => failSongs != null ? throw failSongs! : songs;
  @override
  Future<List<Track>> liked() => _songs();
  @override
  Future<List<Track>> recent() => _songs();
  @override
  Future<List<Track>> playlistSongs(String id) => _songs();
  @override
  DateTime? updatedAt = DateTime.now().subtract(const Duration(hours: 3));
  @override
  SpotifyProgress? progress;
  @override
  AppFailure? trouble;
  @override
  Future<void> update() async => calls.add('update');
  @override
  void stopUpdate() => calls.add('stop');
  @override
  Future<void> refreshIfOld() async => calls.add('refreshIfOld');
  @override
  Future<List<Track>> search(String query) async => failSearch != null ? throw failSearch! : songs;
  @override
  Future<List<SpotifyDevice>> devices() async => const [
        SpotifyDevice(id: 'pc', name: 'STUDY-PC', type: 'Computer', active: true),
        SpotifyDevice(id: 'k', name: 'Kitchen', type: 'Speaker'),
      ];
  @override
  SpotifyDevice? device;
  @override
  Future<void> chooseDevice(SpotifyDevice? d) async => device = d;
  @override
  Future<bool> openInSpotify([Uri? page]) async {
    calls.add('open ${page ?? 'app'}');
    return true;
  }
}

class SpotifyRig extends Rig {
  final link = FakeLink();
  @override
  // ignore: overridden_fields
  late final app = App(
    library: library,
    sources: sources,
    player: player,
    system: system,
    art: ArtStore(load: (url) async => Uint8List.fromList(await File('test/ui/covers/night.jpg').readAsBytes())),
    canDownload: (_, _) async => true,
    feedback: const NoFeedback(),
    spotify: link,
  );
}

void main() {
  setUpAll(loadFonts);

  WheelList list(WidgetTester t) => t.widgetList<WheelList>(find.byType(WheelList)).last;
  List<String> labels(WidgetTester t) => [for (final r in list(t).rows) r.label];
  Future<void> press(WidgetTester t, String label) async {
    list(t).rows.firstWhere((r) => r.label == label).onSelect!();
    await settle(t);
  }

  String title(SpotifyRig r) => r.app.nav.top.title.value;

  Future<SpotifyRig> open(WidgetTester t, [void Function(SpotifyRig r)? prepare, Size size = const Size(420, 800)]) async {
    final r = SpotifyRig()..fill();
    prepare?.call(r);
    await show(t, r, dpr: 2, size: size);
    await press(t, 'Spotify');
    return r;
  }

  testWidgets('from nothing to signed in', (t) async {
    final r = await open(t, (r) => r.link..isLinked = false..likedCount = 0..recentCount = 0..playlists = []);
    for (var i = 1; i <= 4; i++) {
      expect(find.textContaining('Step $i of 4.'), findsOneWidget);
      await shoot(t, 'spotify_setup_$i');
      if (i == 3) {
        await press(t, 'Copy the first');
        expect(r.system.clipboard, 'http://127.0.0.1:8934/callback');
        await press(t, 'Copy the second');
        expect(r.system.clipboard, 'soundlounge://spotify-callback');
      }
      if (i < 4) await press(t, 'Next step');
    }
    r.app.input.menu();
    await settle(t);
    expect(find.textContaining('Step 3 of 4.'), findsOneWidget, reason: 'MENU goes one step back');
    await press(t, 'Next step');
    await press(t, 'Enter the client id');
    await t.enterText(find.byType(EditableText), 'nonsense');
    await press(t, 'Save');
    expect(find.textContaining('32 letters and numbers.'), findsOneWidget);
    await t.enterText(find.byType(EditableText), clientId);
    await press(t, 'Save');
    expect(title(r), 'Spotify');
    expect(labels(t), ['Sign in', 'Show the setup steps']);
    await shoot(t, 'spotify_sign_in');
    await press(t, 'Sign in');
    expect(labels(t), ['Cancel']);
    await shoot(t, 'spotify_signing_in');
    r.link.isLinked = true;
    r.link.signing!.complete();
    await settle(t);
    expect(labels(t), contains('Liked songs'));
  });

  testWidgets('storage that cannot be read is said, not taken for a new start', (t) async {
    final r = await open(t, (r) => r.link
      ..isReady = false
      ..trouble = const AppFailure(FailureKind.storage, 'The secure storage of this device could not be used.'));
    expect(labels(t), ['Try again']);
    final before = r.link.calls.length;
    await press(t, 'Try again');
    expect(r.link.calls.skip(before), ['refreshIfOld']);
  });

  testWidgets('cancelling, and changing the client id later', (t) async {
    final r = await open(t, (r) => r.link..isLinked = false..clientId = clientId..likedCount = 0..recentCount = 0..playlists = []);
    await press(t, 'Sign in');
    await press(t, 'Cancel');
    expect(labels(t), ['Sign in', 'Show the setup steps']);
    await press(t, 'Show the setup steps');
    for (var i = 0; i < 3; i++) {
      await press(t, 'Next step');
    }
    await press(t, 'Enter the client id');
    await press(t, 'Save');
    expect(title(r), 'Spotify');
    expect(labels(t), contains('Sign in'));
  });

  testWidgets('the menu, songs and their options', (t) async {
    final r = await open(t);
    expect(r.link.calls, ['refreshIfOld']);
    await shoot(t, 'spotify_menu');
    await press(t, 'Liked songs');
    expect(find.textContaining('From Spotify'), findsWidgets);
    await shoot(t, 'spotify_liked');
    await press(t, 'Last bus home');
    expect(title(r), 'Now playing');
    expect(r.player.state.value.queue, r.link.songs);
    expect(r.player.state.value.index, 1);
    await shoot(t, 'spotify_now');
    r.app.input.menu();
    await settle(t);
    list(t).rows[2].onMore!();
    await settle(t);
    expect(labels(t), ['Play next', 'Add to queue', 'Credit and link', 'Open in Spotify']);
    await press(t, 'Open in Spotify');
    expect(r.link.calls.last, 'open https://open.spotify.com/track/3');
    expect(t.takeException(), isNull);
  });

  testWidgets('progress, trouble and stopping', (t) async {
    final r = await open(t);
    r.link
      ..progress = const SpotifyProgress('liked songs', done: 1250, total: 5000)
      ..touch();
    await settle(t);
    expect(find.text('Fetching liked songs, 1250 of 5000.'), findsOneWidget);
    await shoot(t, 'spotify_fetching');
    await press(t, 'Stop updating');
    expect(r.link.calls.last, 'stop');
    r.link
      ..progress = null
      ..trouble = const AppFailure(FailureKind.offline, 'Spotify could not be reached, so check your internet connection.')
      ..touch();
    await settle(t);
    await shoot(t, 'spotify_trouble');
    await press(t, 'Carry on updating');
    expect(r.link.calls.last, 'update');
  });

  testWidgets('playlists, also those that are only followed', (t) async {
    final r = await open(t);
    await press(t, 'Playlists');
    await shoot(t, 'spotify_playlists');
    await press(t, 'Rain on the roof');
    expect(find.textContaining('does not share the songs of playlists you only follow'), findsOneWidget);
    await shoot(t, 'spotify_followed');
    await press(t, 'Open in Spotify');
    expect(r.link.calls.last, 'open https://open.spotify.com/playlist/b');
    await press(t, 'Back');
    await press(t, 'Kitchen, late');
    expect(labels(t), hasLength(5));
  });

  testWidgets('a list fills by itself when its songs arrive', (t) async {
    final r = await open(t, (r) => r.link..songs = []..progress = const SpotifyProgress('liked songs'));
    await press(t, 'Liked songs');
    expect(find.text('On their way'), findsOneWidget);
    r.link
      ..songs = [spotifySong(9, 'Arrived', 'Dee Okafor')]
      ..version = 1
      ..touch();
    await settle(t);
    expect(find.text('Arrived'), findsOneWidget);
  });

  testWidgets('search, with and without luck', (t) async {
    final r = await open(t);
    await press(t, 'Search Spotify');
    await t.enterText(find.byType(EditableText), 'tide');
    await press(t, 'Search');
    expect(labels(t), hasLength(5));
    await shoot(t, 'spotify_search');
    await press(t, 'More on Spotify');
    expect(r.link.calls.last, 'open https://open.spotify.com/search/tide');
    r.link.failSearch = const AppFailure(FailureKind.rateLimited, 'Spotify needs a short break. Try again in a minute.');
    await t.enterText(find.byType(EditableText), 'tides');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await settle(t);
    expect(labels(t), ['Try again']);
    r.link
      ..failSearch = null
      ..songs = [];
    await press(t, 'Try again');
    expect(find.text('No songs found'), findsOneWidget);
  });

  testWidgets('choosing a device', (t) async {
    final r = await open(t);
    await press(t, 'Play on');
    await shoot(t, 'spotify_devices');
    await press(t, 'Kitchen');
    expect(r.link.device!.name, 'Kitchen');
    expect(title(r), 'Spotify');
    await press(t, 'Play on');
    await press(t, 'Automatic');
    expect(r.link.device, isNull);
  });

  testWidgets('disconnecting also empties a Spotify queue', (t) async {
    final r = await open(t);
    r.player.put(queue: r.link.songs, index: 1, status: PlayerStatus.playing);
    await press(t, 'Disconnect');
    await shoot(t, 'spotify_disconnect');
    await press(t, 'Keep it');
    expect(r.link.isLinked, isTrue);
    await press(t, 'Disconnect');
    await press(t, 'Disconnect and delete');
    expect(r.link.calls.last, 'disconnect');
    expect(r.player.state.value.queue, isEmpty);
    expect(title(r), 'Spotify');
    expect(t.takeException(), isNull);
  });

  testWidgets('5,000 songs open and scroll without trouble', (t) async {
    final r = await open(t, (r) => r.link.songs = [for (var i = 0; i < 5000; i++) spotifySong(i, 'Song $i', 'Artist')]);
    final w = Stopwatch()..start();
    await press(t, 'Liked songs');
    await spin(t, 12);
    r.player.setVolume(0.3);
    await settle(t);
    debugPrint('5,000 rows: ${w.elapsedMilliseconds} ms');
    expect(list(t).rows, hasLength(5000));
    expect(t.takeException(), isNull);
  });

  for (final (name, size) in const [('360x640', Size(360, 640)), ('915x412', Size(915, 412)), ('small', Size(220, 390))]) {
    testWidgets('fits $name', (t) async {
      await open(t, (r) => r.link..trouble = const AppFailure(FailureKind.rateLimited, 'Spotify needs a break. Try again in 12 minutes.'), size);
      await shoot(t, 'spotify_menu_$name');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }
}
