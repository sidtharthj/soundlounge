import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundlounge/core/contracts.dart';
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/device/wheel_list.dart';
import 'package:soundlounge/screens/playlists.dart';
import 'package:soundlounge/screens/queue.dart';
import 'package:soundlounge/screens/tracks.dart';

import 'fakes.dart';
import 'support.dart';

void main() {
  setUpAll(loadFonts);

  String title(Rig r) => r.app.nav.top.title.value;
  WheelListState list(WidgetTester t) => t.stateList<WheelListState>(find.byType(WheelList)).last;
  List<String> labels(WidgetTester t) => [for (final r in list(t).widget.rows) r.label];

  /// Chooses a row with the wheel and the centre button, wherever it is on the page.
  Future<void> choose(WidgetTester t, Rig r, String label, {bool hold = false}) async {
    final at = labels(t).indexOf(label);
    expect(at, isNot(-1), reason: '$label in ${labels(t)}');
    r.app.input.step(at - list(t).selected);
    await t.pump();
    expect(list(t).selected, at);
    hold ? r.app.input.hold() : r.app.input.select();
    await settle(t);
  }

  Future<void> open(WidgetTester t, Rig r, String title, Widget page) async {
    unawaited(r.app.nav.push<void>(title, (_) => page));
    await settle(t);
  }

  Future<void> type(WidgetTester t, String text) async {
    await t.enterText(find.byType(EditableText).last, text);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    await settle(t);
  }

  testWidgets('make one from home, find it empty, rename it and delete it', (t) async {
    final r = Rig();
    await show(t, r);
    expect(labels(t).indexOf('Playlists'), labels(t).indexOf('Search') + 1);
    await choose(t, r, 'Playlists');
    expect(find.text('No playlists yet'), findsOneWidget);
    await choose(t, r, 'New playlist');
    await type(t, 'Road trip');
    expect(title(r), 'Road trip');
    expect(find.text('No songs in it yet'), findsOneWidget);
    expect(labels(t), ['Search for music', 'Rename', 'Delete playlist']);
    await choose(t, r, 'Rename');
    await type(t, 'Long road trip');
    expect((title(r), r.library.playlists.single.title), ('Long road trip', 'Long road trip'));
    await choose(t, r, 'Delete playlist');
    expect(find.text('Delete Long road trip?'), findsOneWidget);
    await choose(t, r, 'Keep the playlist');
    expect(r.library.playlists, hasLength(1));
    await choose(t, r, 'Delete playlist');
    await choose(t, r, 'Delete the playlist');
    expect(r.library.playlists, isEmpty);
    expect(title(r), 'Playlists');
    r.app.input.menu();
    await settle(t);
    expect(title(r), 'Home');
  });

  testWidgets('home shows how many there are', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    expect(list(t).widget.rows[2].detail, '2');
  });

  testWidgets('a song goes into a playlist once, or into a new one', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    await open(t, r, 'Liked songs', const LikedScreen());
    await choose(t, r, songs[3].title, hold: true);
    await choose(t, r, 'Add to a playlist');
    await choose(t, r, 'Slow Sundays');
    expect(r.app.nav.notice.value, 'It is already in Slow Sundays.');
    expect(title(r), 'Add to a playlist');
    await choose(t, r, 'Songs to learn');
    expect(r.library.playlist('y')!.tracks, [songs[3]]);
    expect((title(r), r.app.nav.notice.value), ('Song options', 'Added to Songs to learn.'));
    await choose(t, r, 'Add to a playlist');
    await choose(t, r, 'New playlist');
    await type(t, 'Kites');
    expect(r.library.playlists.first.title, 'Kites');
    expect(r.library.playlists.first.tracks, [songs[3]]);
    expect(title(r), 'Song options');
  });

  testWidgets('play all, shuffle play and a single song', (t) async {
    final r = Rig()..fill();
    r.library.playlists = [Playlist(id: 'x', title: 'Mine', createdAt: DateTime(2026), tracks: songs.sublist(0, 6))];
    await show(t, r);
    openPlaylist(r.app, 'x');
    await settle(t);
    await choose(t, r, 'Shuffle play');
    var s = r.player.state.value;
    expect((s.shuffle, s.queue.length, s.sourceLabel, title(r)), (true, 6, 'Mine', 'Now playing'));
    r.app.input.menu();
    await settle(t);
    await choose(t, r, 'Play all');
    s = r.player.state.value;
    expect((s.shuffle, s.index), (false, 0));
    r.app.input.menu();
    await settle(t);
    await choose(t, r, songs[4].title);
    expect(r.player.state.value.current, songs[4]);
  });

  testWidgets('play all still plays when the first song is from a source that is switched off', (t) async {
    final r = Rig();
    r.library.settings['youtube'] = false;
    final tube = song(1, 'Tube', 'x', 60, source: 'youtube');
    r.library.playlists = [Playlist(id: 'x', title: 'Mine', createdAt: DateTime(2026), tracks: [tube, songs[2]])];
    await show(t, r);
    openPlaylist(r.app, 'x');
    await settle(t);
    for (final how in ['Play all', 'Shuffle play']) {
      await choose(t, r, how);
      expect(r.player.state.value.current, songs[2], reason: how);
      r.app.input.menu();
      await settle(t);
    }
  });

  testWidgets('songs move up and down and come out', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    openPlaylist(r.app, 'x');
    await settle(t);
    List<Track> now() => r.library.playlist('x')!.tracks;
    await choose(t, r, songs[1].title, hold: true);
    await choose(t, r, 'Move down');
    await choose(t, r, 'Move down');
    expect(now().indexOf(songs[1]), 3);
    expect(r.app.nav.notice.value, 'Now number 4 of 6.');
    for (var i = 0; i < 4; i++) {
      await choose(t, r, 'Move up');
    }
    expect(now().first, songs[1]);
    expect(r.app.nav.notice.value, 'This is already the first song.');
    await choose(t, r, 'Remove from this playlist');
    expect(now(), hasLength(5));
    expect(now(), isNot(contains(songs[1])));
    expect(title(r), 'Slow Sundays');
    expect(labels(t), isNot(contains(songs[1].title)));
  });

  testWidgets('the queue can be kept as a playlist', (t) async {
    final r = Rig()..fill();
    r.player.put(queue: [songs[2], songs[0], songs[2]], index: 1, status: PlayerStatus.playing, label: 'Liked songs');
    await show(t, r);
    await open(t, r, 'Queue', const QueueScreen());
    expect(list(t).widget.rows[list(t).selected].label, songs[0].title, reason: 'starts at the song that plays');
    await choose(t, r, 'Save as playlist');
    expect(t.widget<EditableText>(find.byType(EditableText).last).controller.text, 'Liked songs');
    await type(t, 'Tonight');
    expect(r.library.playlists.first.title, 'Tonight');
    expect(r.library.playlists.first.tracks, [songs[2], songs[0]]);
    expect(title(r), 'Queue');
  });

  testWidgets('a Spotify song offers only what applies to it', (t) async {
    final r = Rig()..fill();
    final s = song(1, 'Theirs', 'Someone', 200, source: 'spotify');
    r.player.put(queue: [s], index: 0, status: PlayerStatus.playing);
    await show(t, r);
    await open(t, r, 'Queue', const QueueScreen());
    expect(labels(t), ['Theirs']);
    await choose(t, r, 'Theirs', hold: true);
    expect(labels(t), ['Play next', 'Add to queue', 'Credit and link', 'Remove from queue']);
    await choose(t, r, 'Credit and link');
    expect(find.text('Spotify'), findsOneWidget);
    expect(find.textContaining('Not stated'), findsNothing);
  });

  final pages = <String, Widget>{
    'playlists': const PlaylistsScreen(),
    'playlist': const PlaylistScreen(id: 'x'),
    'playlist_empty': const PlaylistScreen(id: 'y'),
    'playlist_gone': const PlaylistScreen(id: 'z'),
    'playlist_pick': PickPlaylist(track: songs[1]),
  };
  for (final size in const [Size(360, 640), Size(915, 412), Size(1600, 1000)]) {
    testWidgets('nothing overflows at ${size.width.round()}x${size.height.round()}', (t) async {
      for (final e in pages.entries) {
        final r = Rig()..fill();
        await show(t, r, size: size, text: 1.3);
        await open(t, r, 'Playlists', e.value);
        expect(t.takeException(), isNull, reason: e.key);
        await t.pumpWidget(const SizedBox());
      }
    });
  }
  for (final e in {...pages, 'queue_save': const QueueScreen()}.entries) {
    testWidgets('picture of ${e.key}', (t) async {
      final r = Rig()..fill();
      r.player.put(queue: songs, index: 2, status: PlayerStatus.playing, label: 'Liked songs');
      await show(t, r, dpr: 2);
      await open(t, r, e.key.startsWith('queue') ? 'Queue' : 'Playlists', e.value);
      await shoot(t, e.key);
    }, timeout: const Timeout(Duration(seconds: 40)));
  }
}
