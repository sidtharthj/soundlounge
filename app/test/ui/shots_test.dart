/// Draws every main screen with the real fonts into build/shots/, to be looked at.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phonl/core/contracts.dart';
import 'package:phonl/core/models.dart';
import 'package:phonl/screens/account.dart';
import 'package:phonl/screens/app.dart';
import 'package:phonl/screens/device_app.dart';
import 'package:phonl/screens/files.dart';
import 'package:phonl/screens/home.dart';
import 'package:phonl/screens/mixtapes.dart';
import 'package:phonl/screens/now_playing.dart';
import 'package:phonl/screens/queue.dart';
import 'package:phonl/screens/settings.dart';
import 'package:phonl/screens/tracks.dart';

import '../youtube/fake_stage.dart';
import 'fakes.dart';
import 'support.dart';

final youTubeSongs = [
  song(21, 'Paper lanterns (Official Video)', 'Marlo Finch', 251, source: 'youtube'),
  song(22, 'Harbour lights and other things we never got round to saying', 'The Quiet Ferry Orchestra', 200, source: 'youtube'),
  song(23, 'Low tide', 'Sable Coast', 330, source: 'youtube'),
];

typedef Go = Future<void> Function(WidgetTester t, Rig r);

void playing(Rig r, {int index = 0, String? label, Duration at = const Duration(seconds: 83)}) {
  r.player.put(queue: songs, index: index, status: PlayerStatus.playing, label: label ?? 'Search: harbour');
  r.player.position.value = at;
}

Go open(String title, Widget page) => (t, r) async => unawaited(r.app.nav.push<void>(title, (_) => page));

final Map<String, Go> screens = {
  'home': (t, r) async => playing(r),
  'now': (t, r) async {
    playing(r);
    r.app.openNowPlaying();
  },
  'now_long': (t, r) async {
    playing(r, index: 1, at: const Duration(seconds: 200));
    r.player.put(loop: LoopMode.one, shuffle: true);
    r.app.openNowPlaying();
    await settle(t);
    r.app.input.select();
  },
  'now_drawn': (t, r) async {
    playing(r, index: 2);
    r.app.openNowPlaying();
  },
  'now_tape': (t, r) async {
    final m = r.library.mixtapes.first;
    r.player.put(queue: m.sideA, index: 2, status: PlayerStatus.playing, label: sideTitle(m));
    r.player.position.value = const Duration(seconds: 120);
    r.app.openNowPlaying();
  },
  'now_error': (t, r) async {
    playing(r);
    r.app.openNowPlaying();
    r.player.put(
        status: PlayerStatus.failed,
        failure: const AppFailure(FailureKind.offline, 'YouTube could not be reached, so check your internet connection.'));
  },
  'now_youtube_error': (t, r) async {
    r.player.put(
        queue: youTubeSongs,
        index: 0,
        status: PlayerStatus.failed,
        failure: const AppFailure(FailureKind.unavailable, 'The owner lets this song play only on YouTube itself.'));
    r.app.openNowPlaying();
  },
  'options': (t, r) async {
    playing(r);
    await open('Options', PlayingOptions(track: r.player.state.value.current!))(t, r);
  },
  'queue': (t, r) async {
    playing(r, index: 3, label: 'Liked songs');
    await open('Queue', const QueueScreen())(t, r);
  },
  'search': (t, r) async {
    r.app.openSearch();
  },
  'search_results': (t, r) async {
    r.app.openSearch();
    await settle(t);
    await t.enterText(find.byType(EditableText), 'harbour');
    await t.testTextInput.receiveAction(TextInputAction.search);
  },
  'search_offline': (t, r) async {
    r.music.failure =
        const AppFailure(FailureKind.offline, 'YouTube could not be reached, so check your internet connection.');
    r.app.openSearch();
    await settle(t);
    await t.enterText(find.byType(EditableText), 'harbour');
    await t.testTextInput.receiveAction(TextInputAction.search);
  },
  'liked': (t, r) async {
    playing(r, index: 2);
    await open('Liked songs', const LikedScreen())(t, r);
  },
  'mixtapes': open('Mixtapes', const MixtapesScreen()),
  'tape': (t, r) async {
    openTape(r.app, 'a');
  },
  'tape_playing': (t, r) async {
    final m = r.library.mixtapes.first;
    r.player.put(queue: m.sideA, index: 2, status: PlayerStatus.playing, label: sideTitle(m));
    r.player.position.value = const Duration(seconds: 120);
    openTape(r.app, 'a');
  },
  'tape_songs': (t, r) async {
    openTape(r.app, 'a');
    await settle(t);
    r.app.input.step(7);
  },
  'tape_empty': (t, r) async {
    r.library.mixtapes = [Mixtape(id: 'e', title: 'Kites', labelColor: 2, createdAt: DateTime(2026)), ...r.library.mixtapes];
    openTape(r.app, 'e');
  },
  'tape_new': (t, r) async => unawaited(newMixtape(r.app)),
  'tape_save': (t, r) async => unawaited(saveAsMixtape(r.app, songs, 'Search: harbour')),
  'tape_edit': open('Edit mixtape', const TapeEditor(id: 'a')),
  'tape_add': open('Add songs', const AddSongs(target: TapeTarget('b', TapeSide.a))),
  'tape_add_liked': open('Liked songs', const LikedScreen(target: TapeTarget('b', TapeSide.a))),
  'tape_pick': open('Add to a mixtape', PickTape(track: songs[3])),
  'tape_side': open('Which side?', PickSide(track: songs[3], tapeId: 'a')),
  'from_link': open('From link', LoadedTracks(load: () async => (title: 'A shared list', tracks: songs), waiting: '', empty: '')),
  'controls': open('Controls', const ControlsScreen()),
  'backup': open('Backup', const BackupScreen()),
  'files': open('My files', const FilesScreen()),
  'settings': open('Settings', const SettingsScreen()),
  'sound_volume': open('Sound volume', const SoundScreen()),
  'account': open('YouTube account', const AccountScreen()),
};

String sideTitle(Mixtape m) => '${m.title}, side A';

void main() {
  setUpAll(loadFonts);
  const limit = Timeout(Duration(seconds: 40));

  for (final e in screens.entries) {
    testWidgets('picture of ${e.key}', (t) async {
      final r = Rig()..fill();
      await show(t, r, dpr: 2);
      await e.value(t, r);
      await settle(t);
      await shoot(t, e.key);
      expect(t.takeException(), isNull);
    }, timeout: limit);
  }

  for (final (name, size, dpr) in const [
    ('360x640', Size(360, 640), 2.0),
    ('412x915', Size(412, 915), 2.0),
    ('915x412', Size(915, 412), 2.0),
    ('1280x800', Size(1280, 800), 1.0),
    ('1600x1000', Size(1600, 1000), 1.0),
  ]) {
    for (final s in const ['home', 'now', 'now_tape', 'tape', 'tape_playing', 'tape_songs', 'tape_empty', 'tape_pick', 'mixtapes']) {
      testWidgets('picture of $s at $name', (t) async {
        final r = Rig()..fill();
        await show(t, r, size: size, dpr: dpr);
        await screens[s]!(t, r);
        await settle(t);
        await shoot(t, '${s}_$name');
        expect(t.takeException(), isNull);
      });
    }
  }

  for (final (name, size, dpr) in const [
    ('', Size(420, 800), 2.0),
    ('_330x620', Size(330, 620), 2.0),
    ('_360x640', Size(360, 640), 2.0),
    ('_915x412', Size(915, 412), 2.0),
    ('_1280x800', Size(1280, 800), 1.0),
  ]) {
    for (final s in const ['now', 'liked']) {
      testWidgets('picture of YouTube on $s$name', (t) async {
        final r = Rig(youtube: FakeStage())..fill();
        r.player.put(queue: youTubeSongs, index: 1, status: PlayerStatus.playing, label: 'Search: hits');
        r.player.position.value = const Duration(seconds: 83);
        await show(t, r, size: size, dpr: dpr);
        s == 'now' ? r.app.openNowPlaying() : await open('Liked songs', const LikedScreen())(t, r);
        await settle(t);
        await shoot(t, 'yt_$s$name');
        expect(t.takeException(), isNull);
      });
    }
  }

  for (var i = 1; i < 6; i++) {
    testWidgets('picture of skin $i', (t) async {
      final r = Rig()..fill();
      r.library.settings['skin'] = i;
      await show(t, r, dpr: 2);
      await screens[i == 2 ? 'now_tape' : 'now']!(t, r);
      await settle(t);
      await shoot(t, 'skin_$i');
    });
  }

  for (final (name, page) in [
    ('empty_now', const NowPlayingScreen()),
    ('empty_mixtapes', const MixtapesScreen()),
    ('empty_files', const FilesScreen()),
    ('empty_pick', PickTape(track: songs[3])),
    ('empty_home', const HomeScreen()),
  ]) {
    testWidgets('picture of $name', (t) async {
      final r = Rig();
      await show(t, r, dpr: 2);
      await open('PhonL', page)(t, r);
      await settle(t);
      await shoot(t, name);
    });
  }

  testWidgets('picture of a failed start', (t) async {
    t.view.physicalSize = const Size(840, 1600);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(RepaintBoundary(key: shotKey, child: StartScreen(error: 'x', retry: () {})));
    await settle(t);
    await shoot(t, 'start_error');
  });
}
